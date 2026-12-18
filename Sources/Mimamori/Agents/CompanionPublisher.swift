import Foundation
import MimamoriCore
import Network

/// Advertises Mimamori over Bonjour and streams the agents to paired iPhones on the network, as
/// lines of JSON (`CompanionMessage`), over TLS keyed by each pairing's secret: a phone without a
/// paired key can't connect, and nobody else on the network can read what is sent.
///
/// It sends the snapshot the desktop widgets get, on their rules: at once when who needs you
/// changes, or a permission request comes or goes, otherwise at most every 10 s, and only when
/// something shown changed. A phone that connects, or asks, gets what's current, which starts no
/// polling.
@MainActor
final class CompanionPublisher {
    private static let minimumInterval: TimeInterval = 10

    /// A phone said who it is, once it proved that pairing: which pairing, and its name.
    var onHello: ((CompanionMessage.Hello) -> Void)?
    /// A phone answered a permission request, with the pairing it proved it is, if it has: what
    /// became of it goes back to that phone.
    var onAnswer: ((CompanionMessage.Answer, _ pairingID: String?) -> CompanionMessage.AnswerResult)?
    /// The secret paired under a pairing id, to check a phone's proof with; nil for an id that
    /// isn't paired.
    var secret: ((String) -> Data?)?
    /// A phone that had said hello went away, with its pairing's id.
    var onGoodbye: ((String) -> Void)?
    /// The listener's state, in a sentence for Settings; nil while all is well.
    var onProblem: ((String?) -> Void)?
    /// An agent's list of actions, by worktree, for a phone showing it.
    var actionsFor: ((String) -> AgentActions?)?
    /// The port listened on, once listening.
    var onPort: ((UInt16) -> Void)?
    /// Where a phone can reach the Mac away from its network, told to each phone that proves its
    /// pairing; nil when the Mac has no tailnet address.
    var reach: (() -> CompanionReach?)?
    /// A phone said where to push its Live Activity, with the pairing it proved it is.
    var onLiveActivity: ((CompanionMessage.LiveActivity, _ pairingID: String) -> Void)?
    /// Whether the Mac pushes phones' Live Activities, told to each phone that proves its pairing.
    var pushesLiveActivity: (() -> Bool)?

    private var listener: NWListener?
    /// What the listener was last started with, to start it again on another port.
    private var started: (macID: String, keys: [CompanionKey], port: UInt16?)?
    private var phones: [ObjectIdentifier: Phone] = [:]
    private var latest: [AgentWidgetSnapshot.Agent] = []
    private var sent: [AgentWidgetSnapshot.Agent]?
    private var needingYou: Set<String> = []
    private var lastSentAt = Date.distantPast
    private var pending: Task<Void, Never>?

    private struct Phone {
        let connection: NWConnection
        var reader = CompanionLineReader()
        /// The pairing it proved and said hello as: what the paired phones' list and goodbye go by.
        var pairingID: String?
        /// The pairing it proved it is, against this connection's own nonce: what answers go by.
        var identity = CompanionConnectionIdentity()
        /// The worktree whose agent's actions it shows.
        var watching: String?
    }

    var isRunning: Bool { listener != nil }

    /// Listens on `port`, or on one the system picks when it's nil or taken, advertised under the
    /// Mac's name with `macID` in its record, accepting phones that hold one of `keys`. Starting
    /// again with other keys drops the phones connected so far, so a removed phone is cut off; the
    /// others reconnect at once.
    func start(macID: String, keys: [CompanionKey], port: UInt16? = nil) {
        stop()
        started = (macID, keys, port)
        let listener: NWListener
        do {
            let on = port.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any
            listener = try NWListener(using: CompanionTLS.parameters(keys: keys), on: on)
        } catch {
            Log.companion.error("Could not listen for the companion: \(error.localizedDescription, privacy: .public)")
            onProblem?("Mimamori couldn't listen for your iPhone: \(error.localizedDescription)")
            return
        }
        listener.service = NWListener.Service(type: CompanionMessage.serviceType,
                                              txtRecord: NWTXTRecord([CompanionBonjour.macIDKey: macID]))
        // Handlers run on the main queue, where this object lives.
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.listenerChanged(state) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// Stops listening and advertising, and drops every phone.
    func stop() {
        listener?.cancel()
        listener = nil
        let gone = phones.values.compactMap(\.pairingID)
        for phone in phones.values { phone.connection.cancel() }
        phones.removeAll()
        for id in gone { onGoodbye?(id) }
    }

    private func listenerChanged(_ state: NWListener.State) {
        Log.companion.notice("Companion listener: \(String(describing: state), privacy: .public)")
        switch state {
        case .ready:
            onProblem?(nil)
            if let port = listener?.port?.rawValue { onPort?(port) }
        case .failed(.posix(.EADDRINUSE)) where started?.port != nil:
            // Something else took the port since: listen on another, which phones learn when they
            // next connect at home.
            guard let started else { return }
            Log.companion.notice("Companion port \(started.port ?? 0, privacy: .public) is taken; listening on another")
            start(macID: started.macID, keys: started.keys, port: nil)
        case .waiting(let error), .failed(let error):
            // Most often local network access turned off for Mimamori in System Settings.
            onProblem?("Your iPhone can't reach Mimamori (\(error.localizedDescription)). "
                       + "Check System Settings › Privacy & Security › Local Network.")
        default:
            break
        }
    }

    /// The agents as they are now, the most pressing first.
    func update(_ agents: [AgentWidgetSnapshot.Agent]) {
        latest = agents
        guard agents != sent else { return }
        let waiting = CompanionMessage.urgentKeys(agents)
        if waiting != needingYou || sent == nil {
            sendToAll()
            return
        }
        guard pending == nil else { return }
        let wait = max(0, Self.minimumInterval - Date().timeIntervalSince(lastSentAt))
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.sendToAll()
        }
    }

    private func sendToAll() {
        pending?.cancel()
        pending = nil
        sent = latest
        needingYou = CompanionMessage.urgentKeys(latest)
        lastSentAt = Date()
        guard !phones.isEmpty, let line = currentLine() else { return }
        for phone in phones.values {
            send(line, to: phone.connection)
            // The actions it shows change with the agent: they go out on the snapshot's rules.
            if let worktree = phone.watching, let actions = actionsLine(for: worktree) { send(actions, to: phone.connection) }
        }
    }

    private func actionsLine(for worktree: String) -> Data? {
        guard let actions = actionsFor?(worktree) else { return nil }
        return try? CompanionMessage(actions: actions).line()
    }

    private func currentLine() -> Data? {
        let snapshot = AgentWidgetSnapshot(writtenAt: Date(), agents: latest)
        do {
            return try CompanionMessage(snapshot: snapshot).line()
        } catch {
            Log.companion.error("Could not encode the companion snapshot: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        phones[id] = Phone(connection: connection)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    // TLS has checked the phone's key by now, but not which pairing's: the
                    // challenge asks it to prove that.
                    Log.companion.notice("Companion connected: \(String(describing: connection.endpoint), privacy: .public)")
                    if let nonce = self?.phones[id]?.identity.nonce,
                       let challenge = try? CompanionMessage(challenge: .init(nonce: nonce)).line() {
                        self?.send(challenge, to: connection)
                    }
                    if let line = self?.currentLine() { self?.send(line, to: connection) }
                case .failed, .cancelled:
                    self?.drop(connection)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data, !data.isEmpty { self.read(data, from: connection) }
                if isComplete || error != nil {
                    connection.cancel()
                } else {
                    self.receive(on: connection)
                }
            }
        }
    }

    private func read(_ data: Data, from connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard var reader = phones[id]?.reader else { return }
        let lines = reader.lines(adding: data)
        phones[id]?.reader = reader
        // In order, so a proof counts for an answer that follows it in the same piece.
        for line in lines {
            guard phones[id] != nil, let message = try? CompanionMessage(line: line) else { continue }
            if let hello = message.hello, var identity = phones[id]?.identity {
                let believed = identity.receive(hello)
                phones[id]?.identity = identity
                if let believed {
                    greet(believed, from: id)
                } else if identity.verifiedPairingID != nil {
                    Log.companion.error("Ignored a companion's hello for pairing \(hello.pairingID, privacy: .public), which it hasn't proved")
                }
            }
            if let proof = message.proof { check(proof, from: id) }
            if message.wantsSnapshot == true, let reply = currentLine() { send(reply, to: connection) }
            if let worktree = message.watchActions {
                phones[id]?.watching = worktree.isEmpty ? nil : worktree
                if !worktree.isEmpty, let actions = actionsLine(for: worktree) { send(actions, to: connection) }
            }
            // Only a phone connected with a paired key gets this far; the pairing it proved it is,
            // not the one it claims, decides whether the answer counts.
            // Only from a phone that proved its pairing, so no other can take its Live Activity's pushes.
            if let liveActivity = message.liveActivity, let pairing = phones[id]?.identity.verifiedPairingID {
                onLiveActivity?(liveActivity, pairing)
            }
            if let answer = message.answer, let result = onAnswer?(answer, phones[id]?.identity.verifiedPairingID),
               let reply = try? CompanionMessage(answerResult: result).line() {
                send(reply, to: connection)
            }
        }
    }

    /// A proof that doesn't hold is logged and leaves the connection unverified, but open: it
    /// still gets snapshots, and the answer check turns down its answers.
    private func check(_ proof: CompanionMessage.Proof, from id: ObjectIdentifier) {
        guard var identity = phones[id]?.identity else { return }
        let outcome = identity.check(proof, secret: secret?(proof.pairingID))
        phones[id]?.identity = identity
        switch outcome {
        case .verified(let pairing):
            Log.companion.notice("A companion proved it is pairing \(pairing, privacy: .public)")
            // The hello it sent before the challenge counts now, if it named this pairing.
            if let held = phones[id]?.identity.releaseHeldHello() {
                greet(held, from: id)
            } else if let held = identity.heldHello, held.pairingID != pairing {
                Log.companion.error("Ignored a companion's hello for pairing \(held.pairingID, privacy: .public), which it hasn't proved")
            }
        case .alreadyVerified:
            break
        case .conflicting, .unknownPairing, .mismatch:
            Log.companion.error("Turned down a companion's proof for pairing \(proof.pairingID, privacy: .public): \(String(describing: outcome), privacy: .public)")
        }
    }

    private func greet(_ hello: CompanionMessage.Hello, from id: ObjectIdentifier) {
        phones[id]?.pairingID = hello.pairingID
        onHello?(hello)
        // Only to a phone that proved its pairing: where to find this Mac away from home.
        if let connection = phones[id]?.connection, let reach = reach?(),
           let line = try? CompanionMessage(reach: reach).line() {
            send(line, to: connection)
        }
        if let connection = phones[id]?.connection, let pushes = pushesLiveActivity?(),
           let line = try? CompanionMessage(pushesLiveActivity: pushes).line() {
            send(line, to: connection)
        }
    }

    /// Tells the phones that said hello whether the Mac pushes their Live Activities now.
    func tellPushesLiveActivity(_ pushes: Bool) {
        guard let line = try? CompanionMessage(pushesLiveActivity: pushes).line() else { return }
        for phone in phones.values where phone.pairingID != nil { send(line, to: phone.connection) }
    }

    private func send(_ line: Data, to connection: NWConnection) {
        connection.send(content: line, completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
        })
    }

    private func drop(_ connection: NWConnection) {
        guard let phone = phones.removeValue(forKey: ObjectIdentifier(connection)) else { return }
        if let id = phone.pairingID { onGoodbye?(id) }
        Log.companion.notice("Companion disconnected: \(String(describing: connection.endpoint), privacy: .public)")
    }
}

// MARK: Cards

extension AppModel {
    /// Lets paired phones answer permission requests through `AgentHub.answerPermission`, and
    /// sends them each request as it comes and goes.
    func connectCompanionToPermissions() {
        companion.permissionRequests = { [weak self] in
            guard let self else { return (false, [], [:]) }
            let pending = self.agentHub.pendingPermissions.values
            let questions = pending.reduce(into: [String: Set<String>]()) { result, request in
                if let asked = request.questions { result[request.id] = Set(asked.map(\.question)) }
            }
            return (self.settings.answerPermissionsInMimamori, Set(pending.map(\.id)), questions)
        }
        companion.onAnswer = { [weak self] id, allow, phone in
            self?.agentHub.answerPermission(id, allow: allow, phone: phone)
        }
        companion.onAnswerQuestions = { [weak self] id, answers, phone in
            self?.agentHub.answerQuestions(id, answers: answers, phone: phone)
        }
        agentHub.onPermissionsChange = { [weak self] in
            guard let self else { return }
            self.companion.updateSoon { [weak self] in self?.companionAgents() ?? [] }
            // An open status board shows the request too, as it comes and goes.
            if self.statusBoard.hasPages { self.statusBoard.update(self.companionAgents()) }
        }
    }

    /// The agents as the widgets draw them, each with its Agents window card.
    func companionAgents() -> [AgentWidgetSnapshot.Agent] {
        let details = settings.showTasksInWidgets
        return agentRows.map { row in
            var agent = widgetAgent(for: row, details: details)
            agent.card = companionCard(for: row, details: details)
            agent.permissionRequest = companionPermissionRequest(for: row)
            return agent
        }
    }

    /// The request the phone can answer for `row`, while Mimamori answers requests. Its detail goes
    /// whatever "Show tasks and steps in widgets" says: the status line carries it anyway, and
    /// nobody should allow a command they can't see.
    private func companionPermissionRequest(for row: AgentRow) -> AgentWidgetSnapshot.PermissionRequest? {
        guard settings.answerPermissionsInMimamori, let id = row.presence.permissionRequestID,
              let pending = agentHub.pendingPermissions.values.first(where: { $0.id == id }) else { return nil }
        let detail = CompanionAnswerCheck.clipped(pending.command ?? pending.detail)
        let autoAnswer = pending.autoAnswer.map { AgentWidgetSnapshot.PermissionRequest.AutoAnswer(allow: $0.allow, at: $0.at) }
        return AgentWidgetSnapshot.PermissionRequest(id: pending.id, tool: pending.tool, detail: detail, since: pending.since,
                                                     autoAnswer: autoAnswer, questions: pending.questions)
    }

    /// Questions to read, kept short enough for a phone and an iCloud record.
    private static func clipped(_ questions: [AgentQuestion]) -> [AgentQuestion] {
        questions.prefix(8).map { question in
            var copy = question
            copy.question = String(question.question.prefix(500))
            copy.options = question.options.prefix(12).map { option in
                AgentQuestion.Option(label: String(option.label.prefix(200)),
                                     description: option.description.map { String($0.prefix(300)) })
            }
            return copy
        }
    }

    /// What the Agents window's card shows for `row`. Without `details`, the steps keep their kind
    /// and times but lose their targets, and the files stay off, as tasks and steps do.
    private func companionCard(for row: AgentRow, details: Bool) -> AgentWidgetSnapshot.Card {
        let presence = row.presence
        let worktree = row.session.id
        func call(_ call: AgentToolCall) -> AgentToolCall {
            var copy = call
            copy.summary = details ? call.summary.map { AgentText.shortenPaths($0, in: worktree) } : nil
            copy.filePath = nil
            return copy
        }
        let hooks = presence.source == .hooks
        let changes = row.session.changes
        return AgentWidgetSnapshot.Card(
            reportsSteps: hooks, turnUnderway: presence.turnUnderway, turnStartedAt: presence.turnStartedAt,
            turnEndedAt: hooks ? presence.turnEndedAt : nil, sessionStartedAt: hooks ? presence.sessionStartedAt : nil,
            calls: hooks ? presence.turnSteps.map(call) : [], callsThisTurn: presence.toolCallsThisTurn,
            waitingCallID: presence.awaitingCallID, lastCall: hooks ? presence.lastToolCall.map(call) : nil,
            files: details ? row.files.map { file in
                AgentWidgetSnapshot.Card.File(path: file.path, additions: file.isBinary ? nil : file.additions,
                                              deletions: file.isBinary ? nil : file.deletions, flagged: file.isFlagged)
            } : [],
            changes: .init(files: changes.count, toReview: row.session.unreviewedCount, flagged: changes.flaggedCount,
                           additions: changes.totalAdditions, deletions: changes.totalDeletions),
            others: presence.others.map { other in
                .init(agent: other.kind.displayName, symbol: other.kind.symbolName, state: other.widgetState,
                      status: AgentText.shortenPaths(other.statusText, in: worktree), since: other.since)
            },
            subagents: companionSubagents(presence, details: details, worktree: worktree),
            commands: companionCommands(presence, details: details),
            waitsOnBackground: presence.waitsOnBackground,
            // Like the status line, which names the first, whatever the details setting says.
            questions: presence.questionsToRead.map(Self.clipped))
    }

    /// The card's subagents, as the Mac's card lists them; without `details`, their kind, steps and
    /// times only.
    private func companionSubagents(_ presence: AgentPresence, details: Bool, worktree: String) -> [AgentWidgetSnapshot.Card.Subagent] {
        presence.shownSubagents(at: Date()).map { subagent in
            let step = subagent.lastStep.map { step in
                [step.toolName, step.summary.map { AgentText.shortenPaths($0, in: worktree) }].compactMap { $0 }.joined(separator: " ")
            }
            return AgentWidgetSnapshot.Card.Subagent(
                id: subagent.id, title: subagent.title, description: details ? subagent.description : nil,
                background: subagent.background, steps: subagent.steps, startedAt: subagent.startedAt,
                finishedAt: subagent.finishedAt, lastStep: details ? step : nil,
                worktree: subagent.worktreePath.map { ($0 as NSString).lastPathComponent })
        }
    }

    private func companionCommands(_ presence: AgentPresence, details: Bool) -> [AgentWidgetSnapshot.Card.Command] {
        presence.shownCommands(at: Date()).map { command in
            AgentWidgetSnapshot.Card.Command(
                id: command.id, description: details ? command.description : nil, command: details ? command.command : nil,
                startedAt: command.startedAt, finishedAt: command.finishedAt, outcome: command.outcome,
                failed: command.status == "failed" || (command.exitCode ?? 0) != 0)
        }
    }
}

// MARK: Actions

extension AppModel {
    /// The list of actions of the agent leading in `worktree`, for a phone showing it: its last
    /// calls (up to 200, every tool) under the turns they belong to, whose prompts come from the
    /// activity feed. Without "Show tasks and steps in widgets", steps keep their kind and times
    /// but not their targets, and turns lose their prompts.
    func companionActions(for worktree: String) -> AgentActions? {
        guard let status = agentHub.statuses[worktree]?.first else { return nil }
        let details = settings.showTasksInWidgets
        let agent = status.agent.displayName
        var starts = activity.compactMap { entry -> AgentActions.TurnStart? in
            guard entry.worktreePath == worktree, entry.kind == .agentTurn, entry.agent == agent,
                  entry.title.hasSuffix("started a turn") else { return nil }
            return AgentActions.TurnStart(at: entry.date, prompt: details ? entry.detail : nil)
        }
        // The turn under way, as the agent's status knows it, if the feed has no start near it.
        if let start = status.turnStartedAt ?? status.lastTurnStartedAt,
           !starts.contains(where: { abs($0.at.timeIntervalSince(start)) < 5 }) {
            starts.append(AgentActions.TurnStart(at: start, prompt: details ? status.task : nil))
        }
        let calls = status.recentToolCalls.map { call in
            var copy = call
            copy.summary = details ? call.summary.map { AgentText.shortenPaths($0, in: worktree) } : nil
            copy.filePath = nil
            return copy
        }
        return AgentActions(worktreePath: worktree, agent: agent, turns: AgentActions.turns(calls: calls, starts: starts),
                            waitingCallID: agentHub.presence(for: worktree)?.awaitingCallID,
                            subagentTitles: Dictionary(status.subagents.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }))
    }
}
