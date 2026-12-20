import Foundation
import Testing
@testable import MimamoriCore

@Suite("Status board: requests")
struct StatusBoardRequestTests {
    private func read(_ text: String, limit: Int = StatusBoardRequestReader.defaultLimit) -> StatusBoardRequestReader.Outcome {
        var reader = StatusBoardRequestReader(limit: limit)
        return reader.read(adding: Data(text.utf8))
    }

    @Test func readsAGetFromSafari() {
        let outcome = read("GET /b/key/agents.json?t=1 HTTP/1.1\r\nHost: mac.local:8737\r\nAccept: */*\r\nUser-Agent: Mozilla/5.0\r\n\r\n")
        let expected = StatusBoardRequest(method: "GET", path: "/b/key/agents.json",
                                          headers: ["host": "mac.local:8737", "accept": "*/*", "user-agent": "Mozilla/5.0"])
        #expect(outcome == .request(expected))
    }

    @Test func waitsForTheBlankLineAcrossReads() {
        var reader = StatusBoardRequestReader()
        let bytes = Array("GET / HTTP/1.1\r\nHost: x\r\n\r\n".utf8)
        for byte in bytes.dropLast() {
            #expect(reader.read(adding: Data([byte])) == .needMore)
        }
        #expect(reader.read(adding: Data([bytes.last!])) == .request(StatusBoardRequest(method: "GET", path: "/", headers: ["host": "x"])))
    }

    @Test func takesLinesEndedByLFAlone() {
        #expect(read("HEAD /b/k/ HTTP/1.0\nHost: x\n\n") == .request(StatusBoardRequest(method: "HEAD", path: "/b/k/", headers: ["host": "x"])))
    }

    @Test func ignoresWhatComesAfterTheHead() {
        #expect(read("GET /a HTTP/1.1\r\n\r\nGET /b HTTP/1.1\r\n\r\n") == .request(StatusBoardRequest(method: "GET", path: "/a")))
    }

    @Test func dropsTheFragmentAndKeepsEscapesAsSent() {
        #expect(read("GET /b/k/%2e%2e#top HTTP/1.1\r\n\r\n") == .request(StatusBoardRequest(method: "GET", path: "/b/k/%2e%2e")))
    }

    @Test func keepsTheLastOfARepeatedHeader() {
        #expect(read("GET / HTTP/1.1\r\nX-A: 1\r\nx-a:  2 \r\n\r\n") == .request(StatusBoardRequest(method: "GET", path: "/", headers: ["x-a": "2"])))
    }

    @Test(arguments: [
        "GET /\r\n\r\n",                            // no version
        "GET  / HTTP/1.1\r\n\r\n",                  // two spaces
        "GET / HTTP/2\r\n\r\n",                     // not HTTP/1
        "GET / HTTP/1.9\r\n\r\n",
        "get / HTTP/1.1\r\n\r\n",                   // lowercase method
        "GET http://mac.local/ HTTP/1.1\r\n\r\n",   // proxy form
        "GET / HTTP/1.1\r\nNoColon\r\n\r\n",
        "GET / HTTP/1.1\r\nBad Name: x\r\n\r\n",
        "\r\n",
    ])
    func refusesWhatIsNotARequest(_ text: String) {
        #expect(read(text) == .invalid(.badRequest))
    }

    @Test func refusesAHeadLongerThanTheLimit() {
        let long = "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 200) + "\r\n\r\n"
        #expect(read(long, limit: 100) == .invalid(.headersTooLarge))
        // Without its blank line yet, past the limit already.
        #expect(read(String(repeating: "a", count: 101), limit: 100) == .invalid(.headersTooLarge))
        #expect(read(String(repeating: "a", count: 100), limit: 100) == .needMore)
    }

    @Test func refusesBytesThatAreNotUTF8() {
        var reader = StatusBoardRequestReader()
        var data = Data("GET /".utf8)
        data.append(contentsOf: [0xFF, 0xFE])
        data.append(Data(" HTTP/1.1\r\n\r\n".utf8))
        #expect(reader.read(adding: data) == .invalid(.badRequest))
    }
}

@Suite("Status board: routes and key")
struct StatusBoardRouteTests {
    private let key = "AbCdEfGhIjKlMnOp"

    private func route(_ path: String, _ method: String = "GET") -> StatusBoardRoute {
        StatusBoardRoute(method: method, path: path, key: key)
    }

    @Test func servesThePageAndItsFilesUnderTheKey() {
        #expect(route("/b/\(key)/") == .file(.page))
        #expect(route("/b/\(key)/index.html") == .file(.page))
        #expect(route("/b/\(key)/board.css") == .file(.style))
        #expect(route("/b/\(key)/board.js") == .file(.script))
        #expect(route("/b/\(key)/board-core.js") == .file(.core))
        #expect(route("/b/\(key)/icon-180.png") == .file(.icon))
        #expect(route("/b/\(key)/agents.json") == .agents)
        #expect(route("/b/\(key)/events") == .events)
        #expect(route("/b/\(key)/agents.json", "HEAD") == .agents)
    }

    @Test func servesAnAgentsActionsByItsID() {
        let id = StatusBoardAgentID.make(for: "/Users/me/repos/web", key: key)
        #expect(route("/b/\(key)/actions/\(id)") == .actions(id: id))
        #expect(route("/b/\(key)/actions/\(id)", "HEAD") == .actions(id: id))
        #expect(route("/b/\(key)/actions/\(id)", "POST") == .methodNotAllowed(allow: "GET, HEAD"))
        #expect(route("/b/AbCdEfGhIjKlMnOq/actions/\(id)") == .notFound)
        // Only what an id looks like is looked up.
        for bad in ["", "0123", id.uppercased(), id + "0", String(id.dropLast()) + "g", "../../../etc/passw"] {
            #expect(route("/b/\(key)/actions/\(bad)") == .notFound, "actions/\(bad)")
        }
        #expect(route("/b/\(key)/actions") == .notFound)
        #expect(route("/b/\(key)/actions/\(id)/more") == .notFound)
        #expect(route("/b/\(key)/other/\(id)") == .notFound)
    }

    /// An agent's id names no folder, stays the same while the link does, and changes with it.
    @Test func namesAgentsWithoutTheirPaths() {
        let path = "/Users/me/repos/web"
        let id = StatusBoardAgentID.make(for: path, key: key)
        #expect(StatusBoardAgentID.isValid(id))
        #expect(id.count == StatusBoardAgentID.length)
        #expect(id == StatusBoardAgentID.make(for: path, key: key))
        #expect(id != StatusBoardAgentID.make(for: path, key: "QrStUvWxYzAbCdEf"))
        #expect(id != StatusBoardAgentID.make(for: path + "/other", key: key))
        #expect(!id.contains("web"))
        #expect(!StatusBoardAgentID.isValid("０１２３４５６７８９ａｂｃｄｅｆ"))
    }

    @Test func addsTheSlashThePageNeeds() {
        #expect(route("/b/\(key)") == .redirect(to: "/b/\(key)/"))
        #expect(StatusBoardRoute.path(forKey: key) == "/b/\(key)/")
    }

    @Test func aWrongKeyLooksLikeAnyMissingPage() {
        #expect(route("/") == .notFound)
        #expect(route("/b/") == .notFound)
        #expect(route("/b//") == .notFound)
        #expect(route("/b/AbCdEfGhIjKlMnOq/") == .notFound)
        #expect(route("/b/AbCdEfGhIjKlMnO/") == .notFound)
        #expect(route("/b/\(key)x/agents.json") == .notFound)
        #expect(route("/c/\(key)/") == .notFound)
        // Even a method the board refuses: a guess can't tell a key that is right.
        #expect(route("/b/wrong/", "POST") == .notFound)
        #expect(StatusBoardRoute(method: "GET", path: "/b//", key: "") == .notFound)
    }

    @Test func refusesMethodsOtherThanGetAndHead() {
        #expect(route("/b/\(key)/agents.json", "POST") == .methodNotAllowed(allow: "GET, HEAD"))
        #expect(route("/b/\(key)/", "DELETE") == .methodNotAllowed(allow: "GET, HEAD"))
        #expect(route("/b/\(key)", "POST") == .methodNotAllowed(allow: "GET, HEAD"))
        // A method on a path that isn't there says nothing of which methods the board takes.
        #expect(route("/b/\(key)/server.py", "POST") == .notFound)
    }

    @Test func servesNothingElse() {
        #expect(route("/b/\(key)/server.py") == .notFound)
        #expect(route("/b/\(key)/../\(key)/") == .notFound)
        #expect(route("/b/\(key)/%2e%2e") == .notFound)
        #expect(route("/b/\(key)/web/board.js") == .notFound)
        #expect(route("/b/\(key)/board.js/") == .notFound)
    }

    @Test func makesLongURLSafeKeys() {
        let keys = (0..<50).map { _ in StatusBoardKey.make() }
        #expect(Set(keys).count == keys.count)
        for made in keys {
            #expect(made.count == StatusBoardKey.length)
            #expect(StatusBoardKey.isValid(made))
            #expect(made.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) == made)
        }
    }

    @Test func checksAStoredKey() {
        #expect(StatusBoardKey.isValid(key))
        #expect(!StatusBoardKey.isValid(""))
        #expect(!StatusBoardKey.isValid("short"))
        #expect(!StatusBoardKey.isValid("AbCdEfGhIjKlMnO/"))
        #expect(!StatusBoardKey.isValid("AbCdEfGhIjKlMnO\n"))
    }

    @Test func matchesOnlyTheWholeKey() {
        #expect(StatusBoardKey.matches(key, key))
        #expect(!StatusBoardKey.matches(String(key.dropLast()), key))
        #expect(!StatusBoardKey.matches(key + "x", key))
        #expect(!StatusBoardKey.matches("", ""))
    }
}

@Suite("Status board: responses")
struct StatusBoardResponseTests {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func sendsContentWithItsLengthAndClosesTheConnection() {
        let response = StatusBoardResponse.content(Data("{}".utf8), type: "application/json")
        let sent = text(response.data())
        #expect(sent.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(sent.contains("\r\nContent-Type: application/json\r\n"))
        #expect(sent.contains("\r\nContent-Length: 2\r\n"))
        #expect(sent.contains("\r\nConnection: close\r\n"))
        #expect(sent.hasSuffix("\r\n\r\n{}"))
    }

    @Test func keepsTheKeyFromLeavingThePage() {
        let sent = text(StatusBoardResponse.plain(.notFound).data())
        #expect(sent.contains("\r\nReferrer-Policy: no-referrer\r\n"))
        #expect(sent.contains("\r\nCache-Control: no-store\r\n"))
        #expect(sent.contains("\r\nX-Content-Type-Options: nosniff\r\n"))
        #expect(sent.contains("default-src 'self'"))
        #expect(sent.contains("frame-ancestors 'none'"))
    }

    @Test func answersHeadWithoutTheBody() {
        let sent = text(StatusBoardResponse.content(Data("hello".utf8), type: "text/plain").data(includingBody: false))
        #expect(sent.contains("\r\nContent-Length: 5\r\n"))
        #expect(sent.hasSuffix("\r\n\r\n"))
    }

    @Test func redirectsAndRefusesInPlainText() {
        let redirect = text(StatusBoardResponse.redirect(to: "/b/k/").data())
        #expect(redirect.hasPrefix("HTTP/1.1 301 Moved Permanently\r\n"))
        #expect(redirect.contains("\r\nLocation: /b/k/\r\n"))
        let refused = text(StatusBoardResponse.plain(.methodNotAllowed).data())
        #expect(refused.hasPrefix("HTTP/1.1 405 Method Not Allowed\r\n"))
        #expect(refused.contains("\r\nAllow: GET, HEAD\r\n"))
        #expect(refused.hasSuffix("\r\n\r\nMethod Not Allowed\n"))
        let readOnly = text(StatusBoardResponse.methodNotAllowed(allow: "POST").data())
        #expect(readOnly.contains("\r\nAllow: POST\r\n"))
        #expect(!readOnly.contains("GET, HEAD"))
    }

    @Test func opensAnEventStreamThatStaysOpen() {
        let opening = text(StatusBoardEventStream.opening())
        #expect(opening.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(opening.contains("\r\nContent-Type: text/event-stream; charset=utf-8\r\n"))
        #expect(!opening.contains("Content-Length"))
        #expect(!opening.contains("Connection: close"))
        #expect(opening.hasSuffix("\r\n\r\nretry: 3000\n\n"))
    }

    @Test func framesEachLineOfAnEvent() {
        #expect(text(StatusBoardEventStream.event(Data("{\"a\":1}".utf8))) == "data: {\"a\":1}\n\n")
        #expect(text(StatusBoardEventStream.event(Data("one\ntwo".utf8))) == "data: one\ndata: two\n\n")
        #expect(text(StatusBoardEventStream.heartbeat) == ":\n\n")
    }
}

@Suite("Status board: payload")
struct StatusBoardPayloadTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let key = "AbCdEfGhIjKlMnOp"

    private var snapshot: AgentWidgetSnapshot {
        let steps = (1...6).map { AgentWidgetSnapshot.Step(tool: "Edit", target: "File\($0).swift", running: $0 == 1) }
        let card = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true,
                                            files: [.init(path: "Sources/Plan.swift", additions: 4, deletions: 1)])
        let request = AgentWidgetSnapshot.PermissionRequest(id: "r1", tool: "Bash", detail: "rm -rf dist", since: now)
        return AgentWidgetSnapshot(writtenAt: now.addingTimeInterval(-5), agents: [
            .init(worktreePath: "/Users/me/repos/backend/plan", repository: "backend", repositoryColor: .orange,
                  worktree: "agent/plan", agent: "Codex", symbol: "terminal", state: .needsYou,
                  status: "needs permission · Bash", since: now.addingTimeInterval(-90), task: "Plan the release",
                  steps: steps, others: 1, collision: "Codex and Cursor Agent both edited PLAN.md",
                  card: card, permissionRequest: request),
            .init(worktreePath: "/Users/me/repos/web", repository: "web", worktree: "main", agent: "Claude Code",
                  state: .ready, status: "ready for your next prompt", since: now.addingTimeInterval(-600)),
        ])
    }

    @Test func keepsWhatThePageDrawsAndTheMacsClock() {
        let payload = StatusBoardPayload(snapshot: snapshot, key: key, now: now)
        #expect(payload.serverNow == now)
        #expect(payload.writtenAt == now.addingTimeInterval(-5))
        #expect(payload.mimamoriRunning)
        #expect(payload.agents.map(\.agent) == ["Codex", "Claude Code"])
        let first = payload.agents[0]
        #expect(first.state == .needsYou)
        #expect(first.repositoryColor == .orange)
        #expect(first.task == "Plan the release")
        #expect(first.others == 1)
        #expect(first.collision == "Codex and Cursor Agent both edited PLAN.md")
    }

    @Test func listsOnlyTheLatestSteps() {
        let steps = StatusBoardPayload(snapshot: snapshot, key: key, now: now).agents[0].steps
        #expect(steps.count == StatusBoardPayload.maxSteps)
        #expect(steps.map(\.target) == ["File1.swift", "File2.swift", "File3.swift", "File4.swift"])
        #expect(steps[0].running)
    }

    /// The card and the waiting request go as the iPhone gets them; the worktree path, which names
    /// the home folder, stays on the Mac, and so does the SF Symbol, which a browser can't draw.
    @Test func sendsCardsAndRequestsButNoPaths() throws {
        let payload = StatusBoardPayload(snapshot: snapshot, key: key, now: now)
        #expect(payload.agents[0].card == snapshot.agents[0].card)
        #expect(payload.agents[0].permissionRequest?.detail == "rm -rf dist")
        #expect(payload.agents[1].card == nil && payload.agents[1].permissionRequest == nil)
        let json = String(decoding: try payload.encoded(), as: UTF8.self)
        #expect(json.contains("Sources/Plan.swift"))
        #expect(!json.contains("/Users/me"))
        #expect(!json.contains("worktreePath"))
        #expect(!json.contains("symbol"))
    }

    @Test func namesEachAgentByItsID() {
        let payload = StatusBoardPayload(snapshot: snapshot, key: key, now: now)
        #expect(payload.agents.map(\.id) == snapshot.agents.map { StatusBoardAgentID.make(for: $0.worktreePath, key: key) })
        #expect(Set(payload.agents.map(\.id)).count == 2)
    }

    /// The list of actions names its agent as the payload does, and leaves the path out too.
    @Test func sendsAnAgentsActionsByItsID() throws {
        let call = AgentToolCall(id: "c1", toolName: "Bash", summary: "swift test", filePath: nil, startedAt: now.addingTimeInterval(-30))
        let actions = AgentActions(worktreePath: "/Users/me/repos/backend/plan", agent: "Codex",
                                   turns: [.init(prompt: "Plan the release", startedAt: now.addingTimeInterval(-60), calls: [call])],
                                   waitingCallID: "c1", subagentTitles: ["a1": "Explore"])
        let board = StatusBoardActions(actions, key: key)
        #expect(board.id == StatusBoardPayload(snapshot: snapshot, key: key, now: now).agents[0].id)
        #expect(board.turns == actions.turns)
        #expect(board.waitingCallID == "c1")
        #expect(board.subagentTitles == ["a1": "Explore"])
        let data = try board.encoded()
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("/Users/me") && !json.contains("worktreePath"))
        #expect(!data.contains(0x0A))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["id", "agent", "turns", "waitingCallID", "subagentTitles"])
        let turn = try #require((object["turns"] as? [[String: Any]])?.first)
        #expect(abs(try #require(turn["startedAt"] as? Double) - (1_800_000_000 - 60)) < 0.001)
        #expect(try StatusBoardActions.decode(data) == board)
    }

    /// The page (board.js) reads these names: renaming one breaks it.
    @Test func encodesTheNamesThePageReads() throws {
        let data = try StatusBoardPayload(snapshot: snapshot, key: key, now: now).encoded()
        #expect(!data.contains(0x0A))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["serverNow", "writtenAt", "mimamoriRunning", "agents"])
        #expect(object["serverNow"] as? Double == 1_800_000_000)
        let agents = try #require(object["agents"] as? [[String: Any]])
        #expect(Set(agents[0].keys) == ["id", "repository", "repositoryColor", "worktree", "agent", "state", "status",
                                        "since", "task", "steps", "others", "collision", "card", "permissionRequest"])
        #expect(agents[0]["state"] as? String == "needsYou")
        // Seconds since 1970, give or take the rounding of a Date.
        let since = try #require(agents[0]["since"] as? Double)
        #expect(abs(since - (1_800_000_000 - 90)) < 0.001)
        let step = try #require((agents[0]["steps"] as? [[String: Any]])?.first)
        #expect(Set(step.keys) == ["tool", "target", "running"])
        // What an agent doesn't have stays out, rather than going as null.
        #expect(Set(agents[1].keys) == ["id", "repository", "worktree", "agent", "state", "status", "since", "steps", "others"])
    }

    @Test func survivesTheTripToThePage() throws {
        let payload = StatusBoardPayload(snapshot: snapshot, key: key, now: now)
        #expect(try StatusBoardPayload.decode(payload.encoded()) == payload)
    }

    @Test func showsNoTasksWhenTheyAreKeptOnTheMac() throws {
        var kept = snapshot
        kept.agents = kept.agents.map { agent in
            var agent = agent
            agent.task = nil
            agent.steps = []
            return agent
        }
        let payload = StatusBoardPayload(snapshot: kept, key: key, now: now)
        #expect(payload.agents.allSatisfy { $0.task == nil && $0.steps.isEmpty })
    }

    @Test func saysWhenMimamoriHasQuit() {
        let payload = StatusBoardPayload(snapshot: AgentWidgetSnapshot(writtenAt: now, mimamoriRunning: false), key: key, now: now)
        #expect(!payload.mimamoriRunning)
        #expect(payload.agents.isEmpty)
    }
}

@Suite("Status board: page, link and settings")
struct StatusBoardPageTests {
    private func text(_ file: StatusBoardFile) throws -> String {
        String(decoding: try #require(StatusBoardPage.data(for: file)), as: UTF8.self)
    }

    /// The page's scripts, as one text.
    private func scripts() throws -> String {
        try [text(.core), text(.cards), text(.script)].joined(separator: "\n")
    }

    @Test func servesEveryFileButTheIcon() throws {
        for file in StatusBoardFile.allCases where file != .icon {
            #expect(try !text(file).isEmpty)
        }
        #expect(StatusBoardPage.data(for: .icon) == nil)
    }

    /// The page's links are relative, so they stay under the key; each must be one the board serves.
    @Test func linksOnlyToWhatTheBoardServes() throws {
        let page = try text(.page)
        for file in StatusBoardFile.allCases where file != .page {
            #expect(page.contains("\"\(file.rawValue)\""))
            #expect(StatusBoardRoute(method: "GET", path: "/b/k/\(file.rawValue)", key: "k") == .file(file))
        }
        let script = try scripts()
        #expect(script.contains("new EventSource('events')"))
        #expect(script.contains("fetch('agents.json'"))
        #expect(StatusBoardRoute(method: "GET", path: "/b/k/events", key: "k") == .events)
        // Nothing from elsewhere: the page loads only its own files. The SVG namespace is a name, not a link.
        let code = script.replacingOccurrences(of: "'http://www.w3.org/2000/svg'", with: "")
        #expect(!page.contains("http://") && !page.contains("https://"))
        #expect(!code.contains("http://") && !code.contains("https://"))
    }

    /// Safari 15 is the board's oldest browser: these would leave it blank or broken there.
    @Test func keepsToWhatSafari15Runs() throws {
        // Comments name what is left out, so only the code is checked.
        let style = try text(.style).replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        let script = try scripts().split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        for newer in ["color-mix(", ":has(", "dvh", "@container"] {
            #expect(!style.contains(newer), "board.css uses \(newer)")
        }
        for newer in [".at(", "structuredClone", "Object.hasOwn", "import ", "export "] {
            #expect(!script.contains(newer), "The page's scripts use \(newer)")
        }
    }

    /// The page draws from these names; StatusBoardPayloadTests checks the payload sends them.
    @Test func readsThePayloadsNames() throws {
        let script = try scripts()
        for name in ["serverNow", "writtenAt", "mimamoriRunning", "agents", "repositoryColor", "worktree",
                     "state", "status", "since", "task", "steps", "others", "collision", "running", "target", "tool"] {
            #expect(script.contains(".\(name)"), "The page doesn't read \(name)")
        }
    }

    /// The Agents view reads these names on a card and a request, and the Mac sends each of them:
    /// renaming one on either side breaks the view.
    @Test func readsTheCardsNames() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let call = AgentToolCall(id: "1", toolName: "Edit", summary: "App.swift", filePath: nil, startedAt: now,
                                 finishedAt: now, failed: true)
        let question = AgentQuestion(question: "Which?", header: "Branch", multiSelect: true,
                                     options: [.init(label: "main", description: "The default")])
        let card = AgentWidgetSnapshot.Card(
            reportsSteps: true, turnUnderway: true, turnStartedAt: now, turnEndedAt: now, sessionStartedAt: now,
            calls: [call], callsThisTurn: 1, waitingCallID: "1", lastCall: call,
            files: [.init(path: "App.swift", additions: 1, deletions: 2, flagged: true)],
            changes: .init(files: 1, toReview: 1, flagged: 1, additions: 1, deletions: 2),
            others: [.init(agent: "Codex", state: .working, status: "Reading", since: now)],
            subagents: [.init(id: "s", title: "Explore", description: "Look around", steps: 2, startedAt: now,
                              finishedAt: now, lastStep: "Read App.swift", worktree: "agent-1")],
            commands: [.init(id: "c", description: "Tests", command: "swift test", startedAt: now, finishedAt: now,
                             outcome: "completed (exit 0)")],
            waitsOnBackground: true, questions: [question])
        let request = AgentWidgetSnapshot.PermissionRequest(
            id: "r", tool: "Bash", detail: "make", since: now, autoAnswer: .init(allow: true, at: now), questions: [question])
        let agent = AgentWidgetSnapshot.Agent(worktreePath: "/repos/app", repository: "app", worktree: "main", agent: "Claude",
                                              state: .needsYou, status: "Waiting", since: now, card: card,
                                              permissionRequest: request)
        let snapshot = AgentWidgetSnapshot(writtenAt: now, agents: [agent])
        let data = try StatusBoardPayload(snapshot: snapshot, key: "k", now: now).encoded()
        var sent = Set<String>()
        func collect(_ value: Any) {
            if let object = value as? [String: Any] {
                sent.formUnion(object.keys)
                object.values.forEach(collect)
            } else if let array = value as? [Any] {
                array.forEach(collect)
            }
        }
        collect(try JSONSerialization.jsonObject(with: data))
        let script = try scripts()
        for name in ["card", "permissionRequest", "reportsSteps", "turnUnderway", "turnStartedAt", "turnEndedAt",
                     "sessionStartedAt", "calls", "callsThisTurn", "waitingCallID", "lastCall", "files", "changes",
                     "others", "subagents", "commands", "waitsOnBackground", "questions", "toolName", "summary",
                     "startedAt", "finishedAt", "failed", "path", "additions", "deletions", "flagged", "toReview",
                     "title", "description", "lastStep", "worktree", "command", "outcome", "tool", "detail",
                     "autoAnswer", "allow", "at", "question", "header", "multiSelect", "options", "label"] {
            #expect(sent.contains(name), "The Mac doesn't send \(name)")
            #expect(script.contains(".\(name)"), "The page doesn't read \(name)")
        }
    }

    @Test func readsTheActionsNames() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let call = AgentToolCall(id: "1", toolName: "Grep", summary: "TODO", filePath: nil, startedAt: now,
                                 finishedAt: now, failed: true, agentID: "s")
        let actions = AgentActions(worktreePath: "/repos/app", agent: "Claude",
                                   turns: [.init(prompt: "Fix it", startedAt: now, calls: [call])],
                                   waitingCallID: "1", subagentTitles: ["s": "Explore"])
        let data = try StatusBoardActions(actions, key: "k").encoded()
        let sent = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let turn = try #require((sent["turns"] as? [[String: Any]])?.first)
        let step = try #require((turn["calls"] as? [[String: Any]])?.first)
        let names = Set(sent.keys).union(turn.keys).union(step.keys)
        let script = try scripts()
        for name in ["turns", "waitingCallID", "subagentTitles", "prompt", "startedAt", "calls", "id", "toolName",
                     "summary", "finishedAt", "failed", "agentID"] {
            #expect(names.contains(name), "The Mac doesn't send \(name)")
            #expect(script.contains(".\(name)"), "The page doesn't read \(name)")
        }
    }

    @Test func makesALinkWithTheMacsName() throws {
        let link = try #require(StatusBoardRoute.link(host: "studio.local", port: 8737, key: "AbCdEfGhIjKlMnOp"))
        #expect(link.absoluteString == "http://studio.local:8737/b/AbCdEfGhIjKlMnOp/")
    }

    @Test func isOffUntilTurnedOnAndKeepsItsLink() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"companionEnabled": true}"#.utf8))
        #expect(!fresh.statusBoardEnabled)
        #expect(fresh.statusBoardKey.isEmpty)
        #expect(fresh.statusBoardPort == AppSettings.defaultStatusBoardPort)
        #expect(fresh.statusBoardTailnetName.isEmpty)

        var settings = AppSettings()
        settings.statusBoardEnabled = true
        settings.statusBoardKey = "AbCdEfGhIjKlMnOp"
        settings.statusBoardPort = 50123
        settings.statusBoardTailnetName = "studio.tail1234.ts.net"
        let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(loaded.statusBoardEnabled)
        #expect(loaded.statusBoardKey == "AbCdEfGhIjKlMnOp")
        #expect(loaded.statusBoardPort == 50123)
        #expect(loaded.statusBoardTailnetName == "studio.tail1234.ts.net")
    }
}
