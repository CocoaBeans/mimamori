import AppKit
import Foundation
import MimamoriCore
import Network

/// Serves the status board: a page that shows the agents in a browser on the local network, for an
/// iPad too old for the companion. Plain HTTP, one request per connection, everything under the
/// key in the board's link (`StatusBoardRoute`); the page itself is `StatusBoardPage`.
///
/// A page that opens `events` gets the agents at once, then again as they change: at once when
/// who needs you changes or a request comes or goes, otherwise at most once a second, and a
/// heartbeat every 25 s so a dropped connection is noticed on both ends.
///
/// While a page is open, the app hands it the agents with their cards, as the iPhone gets them
/// (`hasPages`); with none open, the cheaper widgets' agents, which only decide when to send.
@MainActor
final class StatusBoardServer {
    private static let minimumInterval: TimeInterval = 1
    /// A connection that hasn't sent a whole request by then is dropped.
    private static let requestTimeout: TimeInterval = 10
    /// Far more than the few browsers a board has; past it, new connections are turned away.
    private static let maxConnections = 32
    /// A page without `EventSource` asks every 3 s; this long after its last ask, it's gone.
    private static let pollingPageLifetime: TimeInterval = 10

    /// The listener's state, in a sentence for Settings; nil while all is well.
    var onProblem: ((String?) -> Void)?
    /// The port listened on, once listening: the one asked for, or another when it was taken.
    var onPort: ((UInt16) -> Void)?
    /// The agents with their cards, asked for when a page opens while none was open, so that its
    /// first event has them.
    var agentsWithCards: (() -> [AgentWidgetSnapshot.Agent])?
    /// An agent's list of actions, by worktree, for a page showing it.
    var actionsFor: ((String) -> AgentActions?)?
    /// What to answer a post to `challenge` or `answer`, given whether it came over loopback.
    var onPost: ((_ route: StatusBoardRoute, _ request: StatusBoardRequest, _ fromLoopback: Bool) -> StatusBoardResponse)?

    private var listener: NWListener?
    private var started: (key: String, port: UInt16)?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var latest: [AgentWidgetSnapshot.Agent] = []
    private var running = true
    private var sent: [AgentWidgetSnapshot.Agent]?
    private var needingYou: Set<String> = []
    private var lastSentAt = Date.distantPast
    /// When a page without `EventSource` last asked for the agents.
    private var lastPolledAt = Date.distantPast
    private var pending: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private lazy var icon: Data? = Self.iconPNG()

    private struct Client {
        let connection: NWConnection
        var reader = StatusBoardRequestReader()
        var answered = false
        /// It opened `events`, and stays open for them.
        var streaming = false
    }

    /// Listens on `port`, or on one the system picks when it's taken, serving the board under `key`.
    /// Starting again drops every connection, so a page with an old key is cut off.
    func start(key: String, port: UInt16) {
        stop()
        started = (key, port)
        let listener: NWListener
        do {
            listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port) ?? .any)
        } catch {
            Log.statusBoard.error("Could not listen for the status board: \(error.localizedDescription, privacy: .public)")
            onProblem?("Mimamori couldn't serve the status board: \(error.localizedDescription)")
            return
        }
        // Handlers run on the main queue, where this object lives.
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.listenerChanged(state) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(StatusBoardEventStream.heartbeatInterval))
                guard let self, !Task.isCancelled else { return }
                self.sendToStreams(StatusBoardEventStream.heartbeat)
            }
        }
    }

    /// Stops listening, and drops every connection.
    func stop() {
        listener?.cancel()
        listener = nil
        heartbeat?.cancel()
        heartbeat = nil
        pending?.cancel()
        pending = nil
        for client in clients.values { client.connection.cancel() }
        clients.removeAll()
    }

    private func listenerChanged(_ state: NWListener.State) {
        Log.statusBoard.notice("Status board listener: \(String(describing: state), privacy: .public)")
        switch state {
        case .ready:
            onProblem?(nil)
            if let port = listener?.port?.rawValue { onPort?(port) }
        case .failed(.posix(.EADDRINUSE)) where started?.port != 0:
            // Something else has the port, such as another copy of Mimamori: listen on another,
            // which the link in Settings then shows.
            guard let started else { return }
            Log.statusBoard.notice("Status board port \(started.port, privacy: .public) is taken; listening on another")
            start(key: started.key, port: 0)
        case .waiting(let error), .failed(let error):
            onProblem?("The status board can't be reached (\(error.localizedDescription)). "
                       + "Check System Settings › Privacy & Security › Local Network.")
        default:
            break
        }
    }

    // MARK: Agents

    /// A page is open: one listening to `events`, or one that asked for `agents.json` lately.
    var hasPages: Bool {
        clients.values.contains(where: \.streaming) || Date().timeIntervalSince(lastPolledAt) < Self.pollingPageLifetime
    }

    /// The agents as they are now, the most pressing first: with their cards while `hasPages`.
    func update(_ agents: [AgentWidgetSnapshot.Agent]) {
        latest = agents
        guard agents != sent else { return }
        if Self.waiting(agents) != needingYou || sent == nil {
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

    /// Mimamori is quitting: open pages say so, rather than showing states nobody keeps current.
    func appQuitting() {
        running = false
        sendToAll()
    }

    /// What makes a change worth sending at once, as for the iPhone: an agent that needs you or
    /// collides, and each request as it comes and goes, with its countdown.
    private static func waiting(_ agents: [AgentWidgetSnapshot.Agent]) -> Set<String> {
        CompanionMessage.urgentKeys(agents)
    }

    private func sendToAll() {
        pending?.cancel()
        pending = nil
        sent = latest
        needingYou = Self.waiting(latest)
        lastSentAt = Date()
        guard clients.values.contains(where: \.streaming), let payload = currentPayload() else { return }
        sendToStreams(StatusBoardEventStream.event(payload))
    }

    /// A page is opening: if none was open, the agents so far lack their cards, so ask for them.
    private func pageOpening() {
        guard !hasPages, let agents = agentsWithCards?() else { return }
        latest = agents
        sent = agents
        needingYou = Self.waiting(agents)
    }

    private func sendToStreams(_ data: Data) {
        for client in clients.values where client.streaming {
            send(data, to: client.connection)
        }
    }

    /// The agents for the page. Written now: Mimamori is here to keep them current.
    private func currentPayload() -> Data? {
        let snapshot = AgentWidgetSnapshot(writtenAt: Date(), mimamoriRunning: running, agents: latest)
        do {
            return try StatusBoardPayload(snapshot: snapshot, key: started?.key ?? "").encoded()
        } catch {
            Log.statusBoard.error("Could not encode the status board's agents: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard clients.count < Self.maxConnections else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        clients[id] = Client(connection: connection)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.clients.removeValue(forKey: id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive(on: connection)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.requestTimeout))
            guard let self, let client = self.clients[id], !client.answered else { return }
            client.connection.cancel()
        }
    }

    /// Reads until the request is whole. A stream goes on reading, only to notice when the page
    /// closes it.
    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let id = ObjectIdentifier(connection)
                if let data, !data.isEmpty { self.read(data, from: connection) }
                if isComplete || error != nil {
                    connection.cancel()
                } else if let client = self.clients[id], !client.answered || client.streaming {
                    self.receive(on: connection)
                }
            }
        }
    }

    private func read(_ data: Data, from connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard var client = clients[id], !client.answered else { return }
        let outcome = client.reader.read(adding: data)
        clients[id]?.reader = client.reader
        switch outcome {
        case .needMore:
            return
        case .invalid(let status):
            clients[id]?.answered = true
            finish(StatusBoardResponse.plain(status).data(), on: connection)
        case .request(let request):
            clients[id]?.answered = true
            answer(request, on: connection)
        }
    }

    private func answer(_ request: StatusBoardRequest, on connection: NWConnection) {
        let body = request.method != "HEAD"
        let route = StatusBoardRoute(method: request.method, path: request.path, key: started?.key ?? "")
        switch route {
        case .file(let file):
            guard let content = file == .icon ? icon : StatusBoardPage.data(for: file) else {
                finish(StatusBoardResponse.plain(.notFound).data(includingBody: body), on: connection)
                return
            }
            finish(StatusBoardResponse.content(content, type: file.contentType).data(includingBody: body), on: connection)
        case .agents:
            pageOpening()
            lastPolledAt = Date()
            let payload = currentPayload() ?? Data("{}".utf8)
            finish(StatusBoardResponse.content(payload, type: "application/json").data(includingBody: body), on: connection)
        case .actions(let id):
            guard let actions = actions(forAgent: id),
                  let data = try? StatusBoardActions(actions, key: started?.key ?? "").encoded() else {
                finish(StatusBoardResponse.plain(.notFound).data(includingBody: body), on: connection)
                return
            }
            finish(StatusBoardResponse.content(data, type: "application/json").data(includingBody: body), on: connection)
        case .events:
            guard body else {
                finish(StatusBoardEventStream.opening(), on: connection)
                return
            }
            pageOpening()
            clients[ObjectIdentifier(connection)]?.streaming = true
            var opening = StatusBoardEventStream.opening()
            if let payload = currentPayload() { opening.append(StatusBoardEventStream.event(payload)) }
            send(opening, to: connection)
        case .redirect(let location):
            finish(StatusBoardResponse.redirect(to: location).data(includingBody: body), on: connection)
        case .notFound:
            finish(StatusBoardResponse.plain(.notFound).data(includingBody: body), on: connection)
        case .challenge, .answer:
            // Only a connection from the Mac itself may answer: `tailscale serve`'s, which brings
            // HTTPS, or a browser's on the Mac.
            let fromLoopback = StatusBoardTailscale.isLoopback(connection.endpoint)
            let response = onPost?(route, request, fromLoopback) ?? .plain(.notFound)
            finish(response.data(), on: connection)
        case .methodNotAllowed(let allow):
            finish(StatusBoardResponse.methodNotAllowed(allow: allow).data(includingBody: body), on: connection)
        }
    }

    /// The list of actions of the agent the page names by `id`, if it's still here.
    private func actions(forAgent id: String) -> AgentActions? {
        guard let key = started?.key,
              let agent = latest.first(where: { StatusBoardAgentID.make(for: $0.worktreePath, key: key) == id }) else { return nil }
        return actionsFor?(agent.worktreePath)
    }

    private func send(_ data: Data, to connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
        })
    }

    /// Sends a whole response, then closes the connection.
    private func finish(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: Icon

    /// Mimamori's icon for an iPad's Home Screen: 180 points square, filling the square, since the
    /// iPad rounds its corners itself. The Mac's icon leaves a margin around its shape, so it is
    /// drawn larger, over the board's own background.
    private static func iconPNG() -> Data? {
        let side = 180
        guard let image = NSApp?.applicationIconImage,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        // macOS icons draw their shape in 824 of 1024 points.
        let scale = 1024.0 / 824.0
        let drawn = Double(side) * scale
        let inset = (drawn - Double(side)) / 2
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(srgbRed: 0.047, green: 0.047, blue: 0.059, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        image.draw(in: NSRect(x: -inset, y: -inset, width: drawn, height: drawn))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
