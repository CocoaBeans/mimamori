#if canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import Testing
@testable import MimamoriCore

/// board-core.js, run in JavaScriptCore: what the status board says, worked out without a page.
@Suite("Status board: the page's logic")
struct StatusBoardScriptTests {
    private func source(_ file: StatusBoardFile) throws -> String {
        String(decoding: try #require(StatusBoardPage.data(for: file)), as: UTF8.self)
    }

    /// A context with board-core.js loaded, as the page loads it before board.js.
    private func board() throws -> JSContext {
        let context = try #require(JSContext())
        context.evaluateScript(try source(.core))
        #expect(context.exception == nil, "board-core.js failed: \(String(describing: context.exception))")
        return context
    }

    /// The value of `expression`, failing the test if it throws.
    private func value(_ expression: String, in context: JSContext) throws -> JSValue {
        let result = context.evaluateScript(expression)
        if let exception = context.exception {
            context.exception = nil
            Issue.record("\(expression) threw \(exception)")
        }
        return try #require(result)
    }

    private func text(_ expression: String, in context: JSContext) throws -> String? {
        let result = try value(expression, in: context)
        return result.isNull || result.isUndefined ? nil : result.toString()
    }

    /// Seconds, and how the page says them. Typed, so an older compiler needn't work it out.
    static let durations: [(Double, String)] = [
        (0, "0s"), (59.9, "59s"), (60, "1m"), (3_599, "59m"), (3_600, "1h"), (3_660, "1h 1m"),
        (86_399, "23h 59m"), (86_400, "1d"), (200_000, "2d"), (-5, "0s"),
    ]

    @Test(arguments: durations)
    func saysHowLong(_ seconds: Double, _ expected: String) throws {
        let context = try board()
        #expect(try text("MimamoriBoard.duration(\(seconds))", in: context) == expected)
    }

    @Test func countsAgentsInTheSummary() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.summaryText('needsYou', 1)", in: context) == "1 needs you")
        #expect(try text("MimamoriBoard.summaryText('needsYou', 2)", in: context) == "2 need you")
        #expect(try text("MimamoriBoard.summaryText('working', 3)", in: context) == "3 working")
        #expect(try text("MimamoriBoard.summaryText('ended', 1)", in: context) == "1 ended")
        let counts = "JSON.stringify(MimamoriBoard.counts([{state: 'working'}, {state: 'needsYou'}, {state: 'working'}]))"
        #expect(try text(counts, in: context) == #"{"working":2,"needsYou":1}"#)
    }

    /// Every state the Mac sends has a label, and one from a newer Mac reads as running.
    @Test func knowsEveryState() throws {
        let context = try board()
        let states: [AgentWidgetSnapshot.State] = [.needsYou, .working, .ready, .running, .ended]
        for state in states {
            #expect(try text("MimamoriBoard.stateOf({state: '\(state.rawValue)'})", in: context) == state.rawValue)
            #expect(try text("MimamoriBoard.LABELS['\(state.rawValue)']", in: context) != nil)
            #expect(try value("MimamoriBoard.ORDER.indexOf('\(state.rawValue)') >= 0", in: context).toBool())
        }
        #expect(try text("MimamoriBoard.stateOf({state: 'pondering'})", in: context) == "running")
    }

    @Test func wordsTheRest() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.othersText(1)", in: context) == "+1 more agent in this worktree")
        #expect(try text("MimamoriBoard.othersText(2)", in: context) == "+2 more agents in this worktree")
        #expect(try text("MimamoriBoard.title(0)", in: context) == "Mimamori · Agents")
        #expect(try text("MimamoriBoard.title(2)", in: context) == "(2) Mimamori · Agents")
        #expect(try text("MimamoriBoard.capitalized('waiting')", in: context) == "Waiting")
        #expect(try text("MimamoriBoard.repoColor('teal')", in: context) == "var(--teal)")
        #expect(try text("MimamoriBoard.repoColor('chartreuse')", in: context) == nil)
    }

    /// When the states on screen may be out of date, the banner says why; the snapshot goes stale
    /// when the widgets' does.
    @Test func doubtsStatesThatMayBeOld() throws {
        let context = try board()
        let stale = Int(AgentWidgetSnapshot.staleAfter)
        func doubt(_ data: String, failures: Int = 0) throws -> String? {
            try text("JSON.stringify(MimamoriBoard.doubt(\(data), \(failures)))", in: context)
        }
        #expect(try doubt("null") == "null")
        #expect(try doubt("null", failures: 1) == "null")
        #expect(try doubt("null", failures: 2) == #"{"text":"Can’t reach the Mac. Trying again…","alert":true}"#)
        #expect(try doubt("{mimamoriRunning: false}", failures: 2)
            == #"{"text":"Mimamori isn’t running on the Mac. These are the last states it saw."}"#)
        #expect(try doubt("{mimamoriRunning: true, problem: 'Port taken'}") == #"{"text":"Port taken","alert":true}"#)
        #expect(try doubt("{mimamoriRunning: true, serverNow: 100000, writtenAt: \(100_000 - stale)}") == "null")
        #expect(try doubt("{mimamoriRunning: true, serverNow: 100000, writtenAt: \(100_000 - stale - 60)}")
            == #"{"text":"No word from Mimamori for 46m. These states may be out of date."}"#)
    }

    /// board.js needs a page to run, but it must at least compile, and it draws with board-core.js.
    @Test func boardScriptCompiles() throws {
        let context = try board()
        let function = try value("Function", in: context)
        function.construct(withArguments: [try source(.script)])
        #expect(context.exception == nil, "board.js doesn't compile: \(String(describing: context.exception))")
        #expect(try source(.script).contains("window.MimamoriBoard"))
    }
}

/// The Agents view: board-core.js against the Swift the iPhone's card is drawn from, on the payload
/// the page gets.
extension StatusBoardScriptTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ offset: TimeInterval) -> Date { Self.now.addingTimeInterval(offset) }

    private func agent(_ state: AgentWidgetSnapshot.State, since: TimeInterval = -60, card: AgentWidgetSnapshot.Card?,
                       collision: String? = nil, permissionRequest: AgentWidgetSnapshot.PermissionRequest? = nil,
                       path: String = "/repos/app/main") -> AgentWidgetSnapshot.Agent {
        AgentWidgetSnapshot.Agent(worktreePath: path, repository: "app", worktree: "main", agent: "Claude", state: state,
                                  status: "Editing App.swift", since: at(since), collision: collision, card: card,
                                  permissionRequest: permissionRequest)
    }

    private func call(_ id: String, _ tool: String, from start: TimeInterval, to end: TimeInterval? = nil,
                      failed: Bool = false) -> AgentToolCall {
        AgentToolCall(id: id, toolName: tool, summary: "App.swift", filePath: nil, startedAt: at(start),
                      finishedAt: end.map(at), failed: failed)
    }

    /// board-core.js with `agents` as the page gets them, in `data.agents`, and `now` in seconds.
    private func page(_ agents: [AgentWidgetSnapshot.Agent]) throws -> JSContext {
        let context = try board()
        let snapshot = AgentWidgetSnapshot(writtenAt: Self.now, agents: agents)
        let payload = try StatusBoardPayload(snapshot: snapshot, key: "AbCdEfGhIjKlMnOp", now: Self.now).encoded()
        context.evaluateScript("var data = \(String(decoding: payload, as: UTF8.self)); var now = data.serverNow;")
        #expect(context.exception == nil)
        return context
    }

    /// What `expression` returns, through JSON: dictionaries, arrays, numbers, NSNull.
    private func object(_ expression: String, in context: JSContext) throws -> Any {
        let json = try #require(try text("JSON.stringify(\(expression))", in: context))
        return try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
    }

    private func literal(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed), as: UTF8.self)
    }

    /// Every tool name AgentToolCategory knows, and some it doesn't.
    static let toolNames: [String] = [
        "Edit", "Write", "MultiEdit", "NotebookEdit", "Delete", "write_file", "patch", "apply_patch", "edit_file",
        "delete_file", "replace", "Bash", "BashOutput", "KillShell", "Shell", "terminal", "execute_code", "process",
        "run_shell_command", "Read", "NotebookRead", "read_file", "view_file", "read_many_files", "Grep", "Glob", "LS",
        "search_files", "list_files", "find_files", "glob", "search_file_content", "list_directory", "WebFetch",
        "WebSearch", "web_search", "web_extract", "web_fetch", "google_web_search", "Task", "Agent", "delegate_task",
        "AskUserQuestion", "clarify", "browser_navigate", "browser", "mcp__github__create_issue", "TodoWrite", "edit",
        "bash", "",
    ]

    @Test func sortsToolsAsTheMacDoes() throws {
        let context = try board()
        for name in Self.toolNames {
            let category = try text("MimamoriBoard.toolCategory(\(try literal(name)))", in: context)
            #expect(category == AgentToolCategory(toolName: name).rawValue, "\(name)")
        }
    }

    @Test func countsStepsByKindAsTheMacDoes() throws {
        let context = try board()
        let all = AgentToolCategory.allCases
        let cases: [[AgentToolCategory: Int]] = [
            [:], [.edit: 4, .command: 2, .read: 1], [.other: 1, .web: 3, .question: 0],
            Dictionary(uniqueKeysWithValues: all.map { ($0, 1) }), Dictionary(uniqueKeysWithValues: all.map { ($0, 2) }),
        ]
        for counts in cases {
            let named = Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) })
            let words = try text("MimamoriBoard.describeCounts(\(try literal(named)))", in: context)
            #expect(words == AgentToolCategory.describe(counts))
        }
    }

    @Test func lightsDiffBlocksAsTheMacDoes() throws {
        let context = try board()
        let lines = [-4, 0, 1, 2, 3, 5, 9, 10, 31, 99, 100, 150, 300, 301, 999, 1000, 5000]
        for additions in lines {
            for deletions in lines {
                let blocks = try object("MimamoriBoard.diffBlocks(\(additions), \(deletions))", in: context) as? [String: Int]
                let expected = DiffBlocks(additions: additions, deletions: deletions)
                #expect(blocks == ["added": expected.added, "removed": expected.removed], "+\(additions) −\(deletions)")
            }
        }
    }

    /// Seconds, as the iPhone's cards say them (Format.duration), and as its timers count.
    static let spans: [(Double, String, String)] = [
        (-3, "0s", "0:00"), (0, "0s", "0:00"), (5.9, "5s", "0:05"), (59, "59s", "0:59"), (65, "1m", "1:05"),
        (3_599, "59m", "59:59"), (3_600, "1h", "1:00:00"), (3_725, "1h 2m", "1:02:05"), (86_399, "23h 59m", "23:59:59"),
        (86_400, "1d", "24:00:00"), (90_000, "1d 1h", "25:00:00"),
    ]

    @Test(arguments: spans)
    func saysSpansAndTimers(_ seconds: Double, _ span: String, _ timer: String) throws {
        let context = try board()
        #expect(try text("MimamoriBoard.span(\(seconds))", in: context) == span)
        #expect(try text("MimamoriBoard.timer(\(seconds))", in: context) == timer)
    }

    @Test func saysWhenAndHowLongLeft() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.relative(1000, 1059)", in: context) == "just now")
        #expect(try text("MimamoriBoard.relative(1000, 1240)", in: context) == "4m ago")
        #expect(try text("MimamoriBoard.relative(1000, 1000 + 7300)", in: context) == "2h ago")
        #expect(try text("MimamoriBoard.relative(1000, 1000 + 172800)", in: context) == "2d ago")
        #expect(try text("MimamoriBoard.relative(2000, 1000)", in: context) == "just now")
        #expect(try text("MimamoriBoard.countdown(12)", in: context) == "12 s")
        #expect(try text("MimamoriBoard.countdown(60)", in: context) == "1 min")
        #expect(try text("MimamoriBoard.countdown(65)", in: context) == "1 min 5 s")
        #expect(try text("MimamoriBoard.autoAnswerText({allow: true, at: 1011.5}, 1000)", in: context)
            == "Allowing in 12 s unless you answer")
        #expect(try text("MimamoriBoard.autoAnswerText({allow: false, at: 1000}, 1001)", in: context) == "Denying now…")
        #expect(try text("MimamoriBoard.fileName('Sources/App/App.swift')", in: context) == "App.swift")
        #expect(try text("MimamoriBoard.fileName('README.md')", in: context) == "README.md")
        #expect(try text("MimamoriBoard.changesText({files: 0, toReview: 0})", in: context) == "clean")
        #expect(try text("MimamoriBoard.changesText({files: 9, toReview: 4})", in: context) == "9 changed · 4 to review")
        #expect(try text("MimamoriBoard.changesText({files: 3, toReview: 3})", in: context) == "3 changed")
    }

    @Test func opensOnTheViewForTheScreen() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.defaultView(390)", in: context) == "agents")
        #expect(try text("MimamoriBoard.defaultView(699)", in: context) == "agents")
        #expect(try text("MimamoriBoard.defaultView(700)", in: context) == "board")
        #expect(try text("MimamoriBoard.defaultView(1024)", in: context) == "board")
    }

    /// The iPhone's groups and order (AgentGroup): Waiting on tasks takes an agent waiting on what
    /// it started, unless it collides; empty groups are left out.
    @Test func groupsAgentsAsTheIPhoneDoes() throws {
        let waits = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: false, waitsOnBackground: true)
        let context = try page([
            agent(.ended, card: nil, path: "/a"), agent(.working, card: waits, path: "/b"),
            agent(.working, card: waits, collision: "Both edited App.swift", path: "/c"), agent(.running, card: nil, path: "/d"),
            agent(.needsYou, card: nil, path: "/e"), agent(.ready, card: waits, path: "/f"), agent(.ready, card: nil, path: "/g"),
        ])
        let groups = try object("data.agents.map(MimamoriBoard.groupOf)", in: context) as? [String]
        #expect(groups == ["ended", "waitingOnTasks", "working", "working", "needsYou", "waitingOnTasks", "ready"])
        let order = "MimamoriBoard.groups(data.agents).map(function (e) { return e.group.id + ' ' + e.agents.length; })"
        #expect(try object(order, in: context) as? [String]
            == ["needsYou 1", "working 2", "waitingOnTasks 2", "ready 1", "ended 1"])
        // Folded groups are stored by these numbers, the iPhone's, so each keeps its own.
        let numbers = "MimamoriBoard.GROUPS.map(function (g) { return g.id + ' ' + g.n; })"
        #expect(try object(numbers, in: context) as? [String]
            == ["needsYou 0", "working 1", "waitingOnTasks 4", "ready 2", "ended 3"])
    }

    /// The timeline as AgentCardView builds it: from the turn's start, or its first step, to now
    /// while it runs or to when it ended.
    private func expectedTimeline(_ agent: AgentWidgetSnapshot.Agent) -> TurnTimeline? {
        guard let card = agent.card, card.reportsSteps else { return nil }
        let shown = card.turnStartedAt != nil ? card.turnUnderway || !card.calls.isEmpty : !card.calls.isEmpty
        guard shown else { return nil }
        return TurnTimeline(calls: card.calls, turnStartedAt: card.turnStartedAt, end: card.turnUnderway ? Self.now : agent.since,
                            totalCalls: card.turnUnderway ? card.callsThisTurn : nil, waitingCallID: card.waitingCallID)
    }

    private var timelineAgents: [AgentWidgetSnapshot.Agent] {
        let underway = AgentWidgetSnapshot.Card(
            reportsSteps: true, turnUnderway: true, turnStartedAt: at(-120),
            calls: [call("1", "Edit", from: -100, to: -90), call("2", "Bash", from: -30)], callsThisTurn: 2)
        let missed = AgentWidgetSnapshot.Card(
            reportsSteps: true, turnUnderway: true, turnStartedAt: at(-900),
            calls: [call("4", "Read", from: -400, to: -380), call("5", "Grep", from: -300, to: -290, failed: true)],
            callsThisTurn: 5)
        let ended = AgentWidgetSnapshot.Card(
            reportsSteps: true, turnUnderway: false, turnStartedAt: at(-600), turnEndedAt: at(-10),
            calls: [call("6", "WebFetch", from: -500, to: -450), call("7", "Task", from: -400, to: -20),
                    call("8", "browser_click", from: -15, to: -12)], callsThisTurn: 3)
        let noStart = AgentWidgetSnapshot.Card(
            reportsSteps: true, turnUnderway: true, calls: [call("9", "mcp__x", from: -50, to: -40)], callsThisTurn: 1)
        let waiting = AgentWidgetSnapshot.Card(
            reportsSteps: true, turnUnderway: true, turnStartedAt: at(-60),
            calls: [call("10", "Write", from: -20)], callsThisTurn: 1, waitingCallID: "10")
        let justStarted = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true, turnStartedAt: at(-5))
        let nothing = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: false)
        let noSteps = AgentWidgetSnapshot.Card(reportsSteps: false, turnUnderway: true, turnStartedAt: at(-60),
                                               calls: [call("11", "Edit", from: -30, to: -20)])
        return [
            agent(.working, card: underway, path: "/a"), agent(.working, card: missed, path: "/b"),
            agent(.ready, since: -10, card: ended, path: "/c"), agent(.working, card: noStart, path: "/d"),
            agent(.needsYou, card: waiting, path: "/e"), agent(.working, card: justStarted, path: "/f"),
            agent(.ready, card: nothing, path: "/g"), agent(.working, card: noSteps, path: "/h"),
            agent(.working, card: nil, path: "/i"),
        ]
    }

    @Test func laysOutTheTurnAsTheIPhoneDoes() throws {
        let agents = timelineAgents
        let context = try page(agents)
        for (index, agent) in agents.enumerated() {
            let line = try object("MimamoriBoard.timeline(data.agents[\(index)], now)", in: context)
            guard let expected = expectedTimeline(agent) else {
                #expect(line is NSNull, "\(agent.worktreePath) has no timeline")
                continue
            }
            let drawn = try #require(line as? [String: Any], "\(agent.worktreePath)")
            #expect(abs((drawn["duration"] as? Double ?? -1) - expected.duration) < 0.001, "\(agent.worktreePath)")
            #expect(drawn["missedCalls"] as? Int == expected.missedCalls, "\(agent.worktreePath)")
            if let quiet = expected.quietFor {
                #expect(abs((drawn["quietFor"] as? Double ?? -1) - quiet) < 0.001, "\(agent.worktreePath)")
            } else {
                #expect(drawn["quietFor"] is NSNull, "\(agent.worktreePath)")
            }
            let counts = Dictionary(uniqueKeysWithValues: expected.counts.map { ($0.key.rawValue, $0.value) })
            #expect(drawn["counts"] as? [String: Int] == counts, "\(agent.worktreePath)")
            let marks = try #require(drawn["marks"] as? [[String: Any]])
            #expect(marks.count == expected.marks.count, "\(agent.worktreePath)")
            for (mark, wanted) in zip(marks, expected.marks) {
                #expect(mark["category"] as? String == wanted.category.rawValue, "\(wanted.id)")
                #expect(abs((mark["start"] as? Double ?? -1) - wanted.start) < 0.000_1, "\(wanted.id)")
                #expect(abs((mark["length"] as? Double ?? -1) - wanted.length) < 0.000_1, "\(wanted.id)")
                #expect(mark["running"] as? Bool == wanted.running, "\(wanted.id)")
                #expect(mark["waiting"] as? Bool == wanted.waiting, "\(wanted.id)")
                #expect(mark["failed"] as? Bool == wanted.failed, "\(wanted.id)")
            }
        }
    }

    @Test func describesTheTurn() throws {
        let context = try page(timelineAgents)
        func words(_ index: Int) throws -> String? {
            try text("MimamoriBoard.timelineText(MimamoriBoard.timeline(data.agents[\(index)], now))", in: context)
        }
        #expect(try words(0) == "2 steps over 2m: 1 edit, 1 command.")
        #expect(try words(1) == "The last 2 of 5 steps, over 6m: 1 read, 1 search. Quiet for 4m.")
        #expect(try words(2) == "3 steps over 9m: 2 web lookups, 1 subagent.")
        #expect(try words(5) == "0 steps over 5s.")
        // Quiet shows on the card once a working agent has gone three minutes without a step.
        #expect(try text("MimamoriBoard.quietText(data.agents[1], MimamoriBoard.timeline(data.agents[1], now))", in: context)
            == "quiet 4m")
        #expect(try text("MimamoriBoard.quietText(data.agents[3], MimamoriBoard.timeline(data.agents[3], now))", in: context)
            == nil)
    }

    @Test func showsTheTurnAndSessionClocks() throws {
        let underway = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true, turnStartedAt: at(-240),
                                                sessionStartedAt: at(-4_320))
        let between = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: false, turnStartedAt: at(-600),
                                               turnEndedAt: at(-300), sessionStartedAt: at(-7_200))
        let oldMac = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: false, turnStartedAt: at(-600))
        let silent = AgentWidgetSnapshot.Card(reportsSteps: false, turnUnderway: true, turnStartedAt: at(-60),
                                              sessionStartedAt: at(-60))
        let context = try page([
            agent(.working, card: underway, path: "/a"), agent(.ready, card: between, path: "/b"),
            agent(.ended, since: -3_600, card: between, path: "/c"), agent(.ready, card: oldMac, path: "/d"),
            agent(.working, card: silent, path: "/e"),
        ])
        func clocks(_ index: Int) throws -> [String]? {
            try object("MimamoriBoard.clockParts(data.agents[\(index)], now)", in: context) as? [String]
        }
        #expect(try clocks(0) == ["turn 4m", "session 1h 12m"])
        #expect(try clocks(1) == ["last turn 5m", "session 2h"])
        // An ended session's clock stops when it ended.
        #expect(try clocks(2) == ["last turn 5m", "session 1h"])
        #expect(try clocks(3) == [])
        #expect(try clocks(4) == [])
    }

    /// The card's words for what an agent does, as AgentCardView has them.
    @Test func wordsTheCardAsTheIPhoneDoes() throws {
        let busy = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true, turnStartedAt: at(-60),
                                            calls: [call("1", "Bash", from: -10)], callsThisTurn: 26)
        let one = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true, turnStartedAt: at(-60), callsThisTurn: 1)
        let resting = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: false,
                                               lastCall: call("2", "Edit", from: -400, to: -300))
        let question = AgentQuestion(question: "Which branch?", options: [.init(label: "main"), .init(label: "dev")])
        let asking = AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true, questions: [question, question])
        let request = AgentWidgetSnapshot.PermissionRequest(id: "r", tool: "Bash", detail: "rm -rf build", since: at(-5))
        let context = try page([
            agent(.working, card: busy, path: "/a"), agent(.working, card: one, path: "/b"),
            agent(.ready, card: resting, path: "/c"), agent(.needsYou, card: asking, path: "/d"),
            agent(.needsYou, card: asking, permissionRequest: request, path: "/e"),
            agent(.needsYou, card: AgentWidgetSnapshot.Card(reportsSteps: true, turnUnderway: true, questions: [question]),
                  path: "/f"),
        ])
        func say(_ call: String) throws -> String? { try text("MimamoriBoard.\(call)", in: context) }
        #expect(try say("statusText(data.agents[0], true)") == "working")
        #expect(try say("statusText(data.agents[0], false)") == "Editing App.swift")
        #expect(try say("statusText(data.agents[1], true)") == "Editing App.swift")
        #expect(try say("statusText(data.agents[3], true)") == "has 2 questions for you")
        #expect(try say("statusText(data.agents[4], true)") == "Editing App.swift")
        #expect(try say("statusText(data.agents[5], false)") == "has a question for you")
        #expect(try say("stepsText(data.agents[0], true)") == "26 steps")
        #expect(try say("stepsText(data.agents[1], true)") == "1 step")
        #expect(try say("stepsText(data.agents[0], false)") == nil)
        #expect(try say("callsText(data.agents[0])") == "26 tool calls this turn")
        #expect(try say("callsText(data.agents[1])") == "1 tool call this turn")
        #expect(try say("callsText(data.agents[2])") == nil)
        #expect(try say("lastCallText(data.agents[2], now)") == "last: Edit App.swift, 5m ago")
        #expect(try say("lastCallText(data.agents[0], now)") == nil)
        // A request the iPhone could answer carries its own questions; the card's are for its dialog.
        #expect(try object("MimamoriBoard.questionsToRead(data.agents[4])", in: context) is NSNull)
        let asked = try object("MimamoriBoard.questionsToRead(data.agents[3])", in: context) as? [[String: Any]]
        #expect(asked?.first?["question"] as? String == "Which branch?")
        #expect((asked?.first?["options"] as? [[String: Any]])?.map { $0["label"] as? String } == ["main", "dev"])
    }

    /// An agent's list of actions as the Mac sends it to the page, in `actions`, beside `data`.
    private func actionsPage(_ agents: [AgentWidgetSnapshot.Agent], _ actions: AgentActions) throws -> JSContext {
        let context = try page(agents)
        let json = try StatusBoardActions(actions, key: "AbCdEfGhIjKlMnOp").encoded()
        context.evaluateScript("""
            var actions = \(String(decoding: json, as: UTF8.self));
            var step = {};
            actions.turns.forEach(function (turn) { turn.calls.forEach(function (call) { step[call.id] = call; }); });
            """)
        #expect(context.exception == nil)
        return context
    }

    /// The words of AgentActionsView's headings and rows, worked out by the page.
    @Test func wordsTheActionsAsTheIPhoneDoes() throws {
        var explore = call("5", "Grep", from: -30, to: -29)
        explore.agentID = "s1"
        var unnamed = call("6", "Read", from: -20, to: -19)
        unnamed.agentID = "s2"
        let calls = [
            call("1", "Edit", from: -100, to: -88), call("2", "Bash", from: -80, to: -77, failed: true),
            call("3", "Bash", from: -40), call("4", "Read", from: -35), explore, unnamed,
            call("7", "Glob", from: -200, to: -199), call("8", "Bash", from: -5_000, to: -1_200),
        ]
        let starts = [AgentActions.TurnStart(at: at(-300), prompt: "Fix it"), AgentActions.TurnStart(at: at(-120), prompt: "Test it")]
        let actions = AgentActions(worktreePath: "/repos/app/main", agent: "Claude",
                                   turns: AgentActions.turns(calls: calls, starts: starts), waitingCallID: "3",
                                   subagentTitles: ["s1": "Explore"])
        let context = try actionsPage([agent(.working, card: nil, path: "/a"), agent(.ready, card: nil, path: "/b")], actions)
        func say(_ call: String) throws -> String? { try text("MimamoriBoard.\(call)", in: context) }

        #expect(try say("turnLabel(actions.turns[0], 0, data.agents[0])") == "This turn")
        #expect(try say("turnLabel(actions.turns[0], 0, data.agents[1])") == "Earlier")
        #expect(try say("turnLabel(actions.turns[0], 0, null)") == "Earlier")
        #expect(try say("turnLabel(actions.turns[1], 1, data.agents[0])") == "Earlier")
        #expect(try say("turnLabel(actions.turns[2], 2, data.agents[0])") == "Before")
        #expect(try say("stepCount(actions.turns[0].calls.length)") == "6 steps")
        #expect(try say("stepCount(actions.turns[1].calls.length)") == "1 step")

        func state(_ id: String) throws -> [String]? {
            let said = try object("MimamoriBoard.actionState(step['\(id)'], actions.waitingCallID, now)", in: context)
            guard let said = said as? [String: String], let text = said["text"], let tone = said["tone"] else { return nil }
            return [text, tone]
        }
        #expect(try state("1") == ["12s", "done"])
        #expect(try state("2") == ["failed after 3s", "failed"])
        #expect(try state("3") == ["needs you", "waiting"])
        #expect(try state("4") == ["running 35s", "running"])
        #expect(try state("8") == ["1h 3m", "done"])

        #expect(try say("subagentOf(step['5'], actions.subagentTitles)") == "Explore")
        #expect(try say("subagentOf(step['6'], actions.subagentTitles)") == "Subagent")
        #expect(try say("subagentOf(step['1'], actions.subagentTitles)") == nil)
        #expect(try say("actionsTitle(data.agents[0])") == "app \u{203A} main")
        #expect(try say("actionsTitle(null)") == "Actions")
    }

    /// cards.js needs a page to run, but it must at least compile, and it draws with board-core.js.
    @Test func cardsScriptCompiles() throws {
        let context = try board()
        let function = try value("Function", in: context)
        function.construct(withArguments: [try source(.cards)])
        #expect(context.exception == nil, "cards.js doesn't compile: \(String(describing: context.exception))")
        #expect(try source(.cards).contains("window.MimamoriBoard"))
    }

    // Answering from a paired browser

    /// What's chosen and written, for a question with three options, by whether it takes several.
    static let choices: [(multiSelect: Bool, chosen: [String], other: String)] = [
        (false, [], ""), (false, ["B"], ""), (false, [], "  my own  "), (false, ["B"], "mine"), (false, ["A", "C"], ""),
        (true, [], ""), (true, ["C", "A"], ""), (true, ["B"], " also this "), (true, [], "only mine"),
        (false, ["Not an option"], ""), (true, ["A", "Not an option"], ""),
    ]

    @Test(arguments: choices)
    func answersAQuestionAsTheIPhoneDoes(_ choice: (multiSelect: Bool, chosen: [String], other: String)) throws {
        let question = AgentQuestion(question: "Which?", multiSelect: choice.multiSelect,
                                     options: [.init(label: "A"), .init(label: "B", description: "The second"), .init(label: "C")])
        let context = try board()
        let asked = String(decoding: try JSONEncoder().encode(question), as: UTF8.self)
        let expression = "MimamoriBoard.questionAnswer(\(asked), \(try literal(choice.chosen)), \(try literal(choice.other)))"
        #expect(try text(expression, in: context) == question.answer(choosing: Set(choice.chosen), other: choice.other))
    }

    @Test func answersEveryQuestionOrNone() throws {
        let context = try board()
        let asked = #"[{"question": "Branch?", "multiSelect": false, "options": [{"label": "main"}, {"label": "dev"}]},"#
            + #" {"question": "Checks?", "multiSelect": true, "options": [{"label": "Unit"}, {"label": "Lint"}]}]"#
        let all = "JSON.stringify(MimamoriBoard.questionAnswers(\(asked), [['dev'], ['Lint', 'Unit']], ['', 'Smoke']))"
        #expect(try text(all, in: context) == #"{"Branch?":"dev","Checks?":"Unit, Lint, Smoke"}"#)
        #expect(try text("MimamoriBoard.questionAnswers(\(asked), [['dev']], [])", in: context) == nil)
        #expect(try text("MimamoriBoard.questionAnswers(\(asked), [['dev', 'main'], ['Unit']], [])", in: context) == nil)
    }

    @Test func readsThePairingInTheMacsLink() throws {
        let context = try board()
        let code = StatusBoardPairingCode(id: "AbCdEfGhIjKlMnOp", secret: Data((0..<32).map { UInt8($0 * 7 % 256) }))
        let link = try #require(code.link(host: "mac.tail1234.ts.net", key: "QrStUvWxYz012345"))
        let expected = [code.id, Base64URL.encode(code.secret)]
        for text in ["#" + code.fragment, link.absoluteString, "  \(link.absoluteString)\n"] {
            let found = try object("(function (p) { return p && [p.id, p.secret]; })(MimamoriBoard.pairingFrom(\(try literal(text))))",
                                   in: context)
            #expect(found as? [String] == expected)
        }
        let bytes = try object("Array.prototype.slice.call(MimamoriBoard.fromBase64URL('\(expected[1])'))", in: context)
        #expect((bytes as? [Int])?.map(UInt8.init) == Array(code.secret))
        for wrong in ["", "pair=", "#pair=short.AAAA", "#pair=AbCdEfGhIjKlMnOp", "https://mac/b/k/", "#key=AbCdEfGhIjKlMnOp.\(expected[1])",
                      "#pair=AbCdEfGhIjKlMnOp.\(expected[1])extra", "#pair=AbCd/fGhIjKlMnOp.\(expected[1])"] {
            #expect(try text("MimamoriBoard.pairingFrom(\(try literal(wrong)))", in: context) == nil, "\(wrong)")
        }
    }

    /// The page signs with Web Crypto, which JavaScriptCore lacks; the HMAC's bytes come from Swift,
    /// and the rest is the page's: the message it writes and the Base64 it sends them in.
    @Test func writesAnAnswerTheMacTakes() throws {
        let context = try board()
        let secret = Data(repeating: 7, count: 32)
        let pairing = "AbCdEfGhIjKlMnOp"
        var nonces = StatusBoardNonces()
        let nonce = nonces.issue(now: Date(timeIntervalSince1970: 1_800_000_000))
        let answers = try literal(["Which branch \u{203A} for the release?": "main, \u{201C}hotfix\u{201D} \u{1F680}"])
        let message = try #require(try text("MimamoriBoard.answerMessage('\(pairing)', '\(nonce)', 'r2', true, \(answers))", in: context))
        let label = try #require(try text("MimamoriBoard.ANSWER_LABEL", in: context))
        #expect(label == StatusBoardAnswer.label)
        let code = StatusBoardAnswer.code(for: message, secret: secret)
        let mac = try #require(try text("MimamoriBoard.toBase64URL(\(try literal(Array(code).map(Int.init))))", in: context))
        #expect(mac == Base64URL.encode(code))

        let body = try JSONEncoder().encode(StatusBoardAnswer(pairing: pairing, message: message, mac: mac))
        let request = StatusBoardRequest(method: "POST", path: "/b/k/answer",
                                         headers: ["origin": "http://localhost:8737", "content-type": "application/json"], body: body)
        let verdict = StatusBoardAnswerCheck.verdict(
            for: request, fromLoopback: true, origins: ["http://localhost:8737"], browsers: [pairing: "Kitchen iPad"],
            secret: { $0 == pairing ? secret : nil }, nonces: &nonces, now: Date(timeIntervalSince1970: 1_800_000_010),
            answering: true, pending: ["r2"], questions: ["r2": ["Which branch \u{203A} for the release?"]])
        let expected = StatusBoardAnswerCheck.Verdict.answers(
            requestID: "r2", answers: ["Which branch \u{203A} for the release?": "main, \u{201C}hotfix\u{201D} \u{1F680}"],
            browser: "Kitchen iPad", pairing: pairing)
        #expect(verdict == expected)
    }

    @Test func writesBase64AsTheMacDoes() throws {
        let context = try board()
        for count in 0...7 {
            let bytes = (0..<count).map { UInt8(255 - $0 * 37 % 256) }
            let written = try text("MimamoriBoard.toBase64URL(\(try literal(bytes.map(Int.init))))", in: context)
            #expect(written == Base64URL.encode(Data(bytes)))
            let read = try object("Array.prototype.slice.call(MimamoriBoard.fromBase64URL('\(Base64URL.encode(Data(bytes)))'))", in: context)
            #expect((read as? [Int])?.map(UInt8.init) == bytes)
        }
        #expect(try text("MimamoriBoard.fromBase64URL('a+b/')", in: context) == nil)
        #expect(try text("MimamoriBoard.fromBase64URL('A')", in: context) == nil)
    }

    @Test func saysWhyAnAnswerWasTurnedDown() throws {
        let context = try board()
        #expect(try text("MimamoriBoard.answerTrouble(409, {accepted: false, reason: 'No longer waits.'})", in: context)
                == "No longer waits.")
        #expect(try text("MimamoriBoard.answerTrouble(404, {})", in: context)
                == "This Mimamori can\u{2019}t take answers from a browser. Update it, then try again.")
        #expect(try text("MimamoriBoard.answerTrouble(502, null)", in: context)
                == "The Mac didn\u{2019}t take that answer (502). Try again.")
    }

    /// answers.js needs a browser to run, but it must at least compile.
    @Test func answersScriptCompiles() throws {
        let context = try board()
        let function = try value("Function", in: context)
        function.construct(withArguments: [try source(.answers)])
        #expect(context.exception == nil, "answers.js doesn't compile: \(String(describing: context.exception))")
        #expect(try source(.page).contains(#"<script src="answers.js"></script>"#))
    }
}
#endif
