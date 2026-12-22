import AppKit
import Foundation
import Testing
@testable import MimamoriCore

@Suite("Other agents' events")
struct AgentEventTranslatorTests {
    private func translate(_ json: String, agent: AgentKind? = nil, caller: HookCaller? = nil, eventName: String? = nil) -> HookEvent? {
        AgentEventTranslator.translate(Data(json.utf8), agent: agent, caller: caller, eventName: eventName)
    }

    @Test func codexUsesClaudeCodesNames() throws {
        let pre = try #require(translate(#"{"hook_event_name":"PreToolUse","session_id":"thr_1","turn_id":"t9","cwd":"/repo","tool_name":"apply_patch","tool_use_id":"c1","tool_input":{"command":"*** Begin Patch\n*** Update File: Sources/App.swift\n@@\n-old\n+new\n*** End Patch"}}"#))
        #expect(pre.agent == .codex)
        #expect(pre.name == .preToolUse)
        #expect(pre.filePath == "/repo/Sources/App.swift")
        #expect(pre.isMutatingTool)
        let interrupt = try #require(translate(#"{"hook_event_name":"Interrupt","session_id":"thr_1","turn_id":"t9","cwd":"/repo"}"#))
        #expect(interrupt.name == .stop)
        #expect(interrupt.rawName == "Interrupt")
    }

    /// What Codex 0.166 sends for a command that runs past its first wait: one PreToolUse from
    /// exec_command, nothing while write_stdin polls it, then one PostToolUse with exec_command's id
    /// once a poll sees it exit (Codex's own test: post_tool_use_blocks_when_exec_session_completes_via_write_stdin).
    @Test func codexLongCommandStaysRunningUntilItsOnePostToolUse() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func codex(_ json: String, at seconds: TimeInterval) throws -> HookEvent {
            try #require(AgentEventTranslator.translate(Data(json.utf8), agent: .codex, receivedAt: start.addingTimeInterval(seconds)))
        }
        let session = #""session_id":"thr_1","turn_id":"t1","cwd":"/repo""#
        var machine = AgentStatusMachine()
        _ = machine.apply(try codex(#"{"hook_event_name":"UserPromptSubmit",\#(session),"prompt":"Build it"}"#, at: 0))
        _ = machine.apply(try codex(#"{"hook_event_name":"PreToolUse",\#(session),"tool_name":"Bash","tool_use_id":"exec-1","tool_input":{"command":"swift build"}}"#, at: 1))

        // Ten minutes of polls send nothing: still working on the build, its step open, not quiet.
        var status = try #require(machine.status)
        #expect(status.activity == .working(tool: "Bash", detail: "swift build"))
        #expect(status.turnToolCalls.map(\.finishedAt) == [nil])
        let underway = TurnTimeline(calls: status.turnToolCalls, turnStartedAt: status.turnStartedAt, end: start.addingTimeInterval(601))
        #expect(underway.quietFor == nil)

        _ = machine.apply(try codex(#"{"hook_event_name":"PostToolUse",\#(session),"tool_name":"Bash","tool_use_id":"exec-1","tool_input":{"command":"swift build"},"tool_response":"Build complete!"}"#, at: 601))
        status = try #require(machine.status)
        #expect(status.turnToolCalls.count == 1)
        #expect(status.turnToolCalls.first?.finishedAt == start.addingTimeInterval(601))
        #expect(status.turnToolCalls.first?.failed == false)
        #expect(status.activity == .working(tool: nil, detail: nil))
    }

    /// A command still running when Codex's turn ends finishes in a later turn, when a poll there
    /// sees it exit: the turn's end closes the step, and the late PostToolUse changes nothing.
    @Test func codexCommandOutlivingItsTurnFinishesQuietly() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func codex(_ json: String, at seconds: TimeInterval) throws -> HookEvent {
            try #require(AgentEventTranslator.translate(Data(json.utf8), agent: .codex, receivedAt: start.addingTimeInterval(seconds)))
        }
        var machine = AgentStatusMachine()
        _ = machine.apply(try codex(#"{"hook_event_name":"UserPromptSubmit","session_id":"thr_1","turn_id":"t1","cwd":"/repo","prompt":"Start the server"}"#, at: 0))
        _ = machine.apply(try codex(#"{"hook_event_name":"PreToolUse","session_id":"thr_1","turn_id":"t1","cwd":"/repo","tool_name":"Bash","tool_use_id":"exec-1","tool_input":{"command":"npm run dev"}}"#, at: 1))
        _ = machine.apply(try codex(#"{"hook_event_name":"Stop","session_id":"thr_1","turn_id":"t1","cwd":"/repo"}"#, at: 20))
        #expect(machine.status?.activity == .ready)
        #expect(machine.status?.recentToolCalls.first?.finishedAt == start.addingTimeInterval(20))

        _ = machine.apply(try codex(#"{"hook_event_name":"UserPromptSubmit","session_id":"thr_1","turn_id":"t2","cwd":"/repo","prompt":"Stop the server"}"#, at: 300))
        _ = machine.apply(try codex(#"{"hook_event_name":"PostToolUse","session_id":"thr_1","turn_id":"t2","cwd":"/repo","tool_name":"Bash","tool_use_id":"exec-1","tool_input":{"command":"npm run dev"},"tool_response":"stopped"}"#, at: 310))
        let status = try #require(machine.status)
        #expect(status.activity == .working(tool: nil, detail: nil))
        #expect(status.recentToolCalls.count == 1)
        #expect(status.recentToolCalls.first?.finishedAt == start.addingTimeInterval(20))
        #expect(status.turnToolCalls.isEmpty)
    }

    @Test func geminiEventsMapOntoTheSameMoments() throws {
        let prompt = try #require(translate(#"{"hook_event_name":"BeforeAgent","session_id":"g1","cwd":"/repo","prompt":"add a login page\nwith tests"}"#))
        #expect(prompt.agent == .gemini)
        #expect(prompt.name == .userPromptSubmit)
        #expect(prompt.message == "add a login page")

        let before = try #require(translate(#"{"hook_event_name":"BeforeTool","session_id":"g1","cwd":"/repo","tool_name":"replace","tool_input":{"file_path":"/repo/a.swift"}}"#))
        #expect(before.name == .preToolUse)
        #expect(before.filePath == "/repo/a.swift")
        #expect(before.isMutatingTool)

        let failed = try #require(translate(#"{"hook_event_name":"AfterTool","session_id":"g1","cwd":"/repo","tool_name":"run_shell_command","tool_input":{"command":"make"},"tool_response":{"llmContent":"","error":"exit status 2"}}"#))
        #expect(failed.name == .postToolUseFailure)
        #expect(failed.message == "exit status 2")
        let succeeded = try #require(translate(#"{"hook_event_name":"AfterTool","session_id":"g1","cwd":"/repo","tool_name":"read_file","tool_input":{},"tool_response":{"llmContent":"ok"}}"#))
        #expect(succeeded.name == .postToolUse)

        let done = try #require(translate(#"{"hook_event_name":"AfterAgent","session_id":"g1","cwd":"/repo","prompt":"x","prompt_response":"done"}"#))
        #expect(done.name == .stop)
    }

    @Test func geminiPermissionAlertsNeedYou() throws {
        let before = try #require(translate(#"{"hook_event_name":"BeforeTool","session_id":"g1","cwd":"/repo","tool_name":"run_shell_command","tool_input":{"command":"rm -rf build"}}"#))
        let alert = try #require(translate(#"{"hook_event_name":"Notification","session_id":"g1","cwd":"/repo","notification_type":"ToolPermission","message":"Allow shell command?","details":{"tool_name":"run_shell_command","command":"rm -rf build"}}"#, agent: .gemini))
        let after = try #require(translate(#"{"hook_event_name":"AfterTool","session_id":"g1","cwd":"/repo","tool_name":"run_shell_command","tool_input":{"command":"rm -rf build"},"tool_response":{"llmContent":"ok"}}"#))
        var machine = AgentStatusMachine()
        _ = machine.apply(before)
        _ = machine.apply(alert)
        #expect(machine.status?.activity == .needsPermission(tool: "run_shell_command", detail: "rm -rf build"))
        #expect(machine.status?.agent == .gemini)
        // The step that waits is the one that asked.
        #expect(machine.status?.pendingPermission?.callID == machine.status?.recentToolCalls.last?.id)
        _ = machine.apply(after)
        #expect(machine.status?.activity == .working(tool: nil, detail: nil))
    }

    @Test func cursorEventsAreTranslated() throws {
        let common = #""conversation_id":"conv-1","generation_id":"gen-1","cursor_version":"2.4.0","workspace_roots":["/repo"]"#
        let pre = try #require(translate(#"{"hook_event_name":"preToolUse",\#(common),"tool_name":"Shell","tool_use_id":"u1","cwd":"/repo/sub","tool_input":{"command":"npm test"}}"#))
        #expect(pre.agent == .cursor)
        #expect(pre.name == .preToolUse)
        #expect(pre.sessionID == "conv-1")
        #expect(pre.cwd == "/repo/sub")
        #expect(pre.summary == "npm test")
        #expect(pre.isMutatingTool)

        let shell = try #require(translate(#"{"hook_event_name":"beforeShellExecution",\#(common),"command":"git status","cwd":"/repo","sandbox":false}"#))
        #expect(shell.name == .preToolUse)
        #expect(shell.toolName == "Shell")
        #expect(shell.summary == "git status")

        let mcp = try #require(translate(#"{"hook_event_name":"beforeMCPExecution",\#(common),"tool_name":"search","tool_input":"{\"query\":\"login bug\"}","mcp_server_name":"linear"}"#))
        #expect(mcp.summary == "login bug")

        let failedTurn = try #require(translate(#"{"hook_event_name":"stop",\#(common),"status":"error","loop_count":0}"#))
        #expect(failedTurn.name == .stopFailure)
        #expect(failedTurn.cwd == "/repo")
        let finished = try #require(translate(#"{"hook_event_name":"stop",\#(common),"status":"completed","loop_count":0}"#))
        #expect(finished.name == .stop)

        let edit = try #require(translate(#"{"hook_event_name":"afterFileEdit",\#(common),"file_path":"/repo/a.ts","edits":[]}"#))
        #expect(edit.name == .other)
    }

    @Test func plainNamesWorkForAnyAgent() throws {
        let named = try #require(AgentKind.named("My Agent"))
        let start = try #require(translate(#"{"event":"turn_start","session_id":"m1","cwd":"/repo","prompt":"tidy up"}"#, agent: named))
        #expect(start.agent.id == "my-agent")
        #expect(start.agent.displayName == "My Agent")
        #expect(start.name == .userPromptSubmit)
        #expect(start.message == "tidy up")

        let tool = try #require(translate(#"{"event":"tool_start","session_id":"m1","cwd":"/repo","tool":"edit","file_path":"src/a.py"}"#, agent: named))
        #expect(tool.name == .preToolUse)
        #expect(tool.toolName == "edit")
        #expect(tool.filePath == "/repo/src/a.py")

        let question = try #require(translate(#"{"event":"question","session_id":"m1","cwd":"/repo","message":"Which branch?"}"#, agent: named))
        var machine = AgentStatusMachine()
        _ = machine.apply(question)
        #expect(machine.status?.activity == .askedQuestion(detail: "Which branch?"))

        let unnamed = try #require(translate(#"{"event":"turn_end","cwd":"/repo"}"#))
        #expect(unnamed.agent == .unnamed)
        #expect(unnamed.name == .stop)
    }

    @Test func anotherSessionTakingOverStartsClean() throws {
        var machine = AgentStatusMachine()
        let codex = #""session_id":"codex-1","turn_id":"t1","cwd":"/repo""#
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"UserPromptSubmit",\#(codex),"prompt":"Tighten the README"}"#, agent: .codex)))
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"PreToolUse",\#(codex),"tool_name":"Bash","tool_use_id":"c1","tool_input":{"command":"make"}}"#, agent: .codex)))
        #expect(machine.status?.task == "Tighten the README")

        let cursor = #""conversation_id":"cur-1","cursor_version":"2.4.0","workspace_roots":["/repo"]"#
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"preToolUse",\#(cursor),"tool_name":"Shell","tool_use_id":"u1","tool_input":{"command":"npm test"}}"#)))
        let status = try #require(machine.status)
        #expect(status.agent == .cursor)
        #expect(status.task == nil)
        #expect(status.turnToolCalls.map(\.toolName) == ["Shell"])
        #expect(status.recentToolCalls.first?.finishedAt != nil)  // Codex's step, kept for attribution
        #expect(status.activity == .working(tool: "Shell", detail: "npm test"))

        // A different agent counts as another session even when it names none.
        _ = machine.apply(try #require(translate(#"{"event":"turn_end","cwd":"/repo"}"#, agent: AgentKind.named("my-agent"))))
        #expect(machine.status?.agent.id == "my-agent")
        #expect(machine.status?.sessionID == nil)
        #expect(machine.status?.turnToolCalls.isEmpty == true)
    }

    @Test func anEventWithoutJSONTakesItsNameAndFolderFromTheCall() throws {
        let caller = HookCaller(pid: 4242, directory: "/repo")
        let event = try #require(AgentEventTranslator.translate(Data(), agent: AgentKind.named("aider"), caller: caller, eventName: "turn_end"))
        #expect(event.name == .stop)
        #expect(event.cwd == "/repo")
        #expect(event.agent == .aider)
        #expect(AgentEventTranslator.translate(Data(), caller: caller) == nil)
        #expect(AgentEventTranslator.translate(Data("not json".utf8), eventName: "turn_end") == nil)
    }

    @Test func decidesWhichAgentSentAnEvent() throws {
        let claudeShaped = #"{"hook_event_name":"PreToolUse","session_id":"s","cwd":"/repo","tool_name":"Bash","tool_input":{"command":"ls"}}"#
        #expect(translate(claudeShaped)?.agent == .claudeCode)
        // The agent process that ran the hook beats a guess from the names…
        let gemini = HookCaller(pid: 10, agent: .gemini, agentPID: 9)
        #expect(translate(claudeShaped, caller: gemini)?.agent == .gemini)
        // …but only an agent that uses these names: Claude Code never sends BeforeTool, so a
        // Gemini-named event run from inside a Claude Code terminal is not Claude Code's.
        let geminiShaped = #"{"hook_event_name":"BeforeTool","session_id":"g","cwd":"/repo","tool_name":"read_file","tool_input":{}}"#
        #expect(translate(geminiShaped, caller: HookCaller(pid: 10, agent: .claudeCode))?.agent == .gemini)
        #expect(translate(#"{"event":"turn_end","cwd":"/repo"}"#, caller: HookCaller(pid: 10, agent: .claudeCode))?.agent == .unnamed)
        #expect(translate(#"{"event":"turn_end","cwd":"/repo"}"#, caller: HookCaller(pid: 10, agent: AgentKind(id: "foo", displayName: "foo")))?.agent.id == "foo")
        // …and the name the hook gives beats both.
        #expect(translate(claudeShaped, agent: .codex, caller: gemini)?.agent == .codex)
        // A payload that proves its agent beats the caller.
        let cursor = #"{"hook_event_name":"stop","conversation_id":"c","cursor_version":"2.4.0","workspace_roots":["/repo"],"status":"completed"}"#
        #expect(translate(cursor, caller: HookCaller(pid: 10, agent: .claudeCode))?.agent == .cursor)
        // The event name in the address beats the payload's.
        #expect(translate(claudeShaped, eventName: "turn_end")?.name == .stop)
    }

    @Test func hermesEventsStillTranslate() throws {
        let event = try #require(translate(#"{"hook_event_name":"pre_tool_call","session_id":"h1","cwd":"/Users/me/.hermes","tool_name":"write_file","tool_input":{"path":"/repo/a.md"},"extra":{"tool_call_id":"call_1"}}"#))
        #expect(event.agent == .hermes)
        #expect(event.name == .preToolUse)
        #expect(event.toolUseID == "call_1")
        #expect(event.rawName == "pre_tool_call")
    }

    @Test func namesResolveToKnownAgents() {
        #expect(AgentKind.named("codex") == .codex)
        #expect(AgentKind.named("Claude Code") == .claudeCode)
        #expect(AgentKind.named("claude-code") == .claudeCode)
        #expect(AgentKind.named("gemini-cli") == .gemini)
        #expect(AgentKind.named("Cursor") == .cursor)
        #expect(AgentKind.named("  ") == nil)
        #expect(AgentKind.named("ampersand")?.id == "ampersand")
    }
}

@Suite("Hook callers")
struct HookCallerTests {
    @Test func findsTheNearestAgentAmongAncestors() {
        // curl (40) ← sh (30) ← agent (20) ← launchd (1)
        let parents: [Int32: Int32] = [40: 30, 30: 20, 20: 1]
        let agents: [Int32: String] = [20: "agent", 1: "launchd"]
        let found = ProcessInspector.nearest(from: 40, parent: { parents[$0] }, match: { agents[$0] })
        #expect(found?.pid == 20)
        #expect(found?.kind == "agent")
        #expect(ProcessInspector.nearest(from: 40, limit: 1, parent: { parents[$0] }, match: { agents[$0] }) == nil)
        #expect(ProcessInspector.nearest(from: 40, parent: { parents[$0] }, match: { _ -> String? in nil }) == nil)
    }

    @Test func identifiesItsOwnProcessAsAnAgent() throws {
        let name = try #require(ProcessInspector.executablePath(of: getpid())).split(separator: "/").last.map(String.init) ?? ""
        let caller = HookCaller.identify(pid: getpid(), classifier: AgentClassifier(customNames: [name]))
        #expect(caller.agentPID == getpid())
        #expect(caller.agent?.id == name.lowercased())
        #expect(caller.directory == ProcessInspector.currentDirectory(of: getpid()))
    }
}

@Suite("Hook socket server, other agents", .serialized)
struct OtherAgentServerTests {
    private final class Received: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [HookEvent] = []
        func append(_ event: HookEvent) { lock.lock(); events.append(event); lock.unlock() }
        var all: [HookEvent] { lock.lock(); defer { lock.unlock() }; return events }
    }

    private func post(_ body: String, to url: String, socket: String) async throws -> String {
        let result = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/curl"),
            arguments: ["-s", "-m", "2", "-o", "/dev/null", "-w", "%{http_code}", "-H", "Expect:", "-H", "Content-Type: application/json",
                        "--unix-socket", socket, "--data-binary", "@-", url],
            stdin: Data(body.utf8))
        return result.stdoutText
    }

    @Test func writesEveryRequestAsItCameWhenAskedTo() async throws {
        let path = NSTemporaryDirectory() + "mimamori-test-\(UUID().uuidString.prefix(8)).sock"
        let log = URL(fileURLWithPath: NSTemporaryDirectory() + "mimamori-raw-\(UUID().uuidString.prefix(8)).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let received = Received()
        let server = HookSocketServer(path: path) { received.append($0) }
        try server.start()
        defer { server.stop() }

        // Off, as normally: nothing is written.
        let subagentStart = #"{"hook_event_name":"SubagentStart","session_id":"s1","cwd":"/repo","agent_id":"a1","agent_type":"Explore"}"#
        #expect(try await post(subagentStart, to: "http://mimamori/event", socket: path) == "204")
        #expect(!FileManager.default.fileExists(atPath: log.path))

        server.rawLog = log
        #expect(try await post(subagentStart, to: "http://mimamori/event", socket: path) == "204")
        #expect(try await post("not json", to: "http://mimamori/event?agent=aider", socket: path) == "400")
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        let first = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(first["target"] as? String == "/event")
        let body = try #require(first["body"] as? [String: Any])
        // Every field as sent, including ones Mimamori doesn't read yet.
        #expect(body["agent_type"] as? String == "Explore")
        #expect(body["agent_id"] as? String == "a1")
        // A body that isn't JSON is kept as text.
        let second = try #require(try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any])
        #expect(second["body"] as? String == "not json")

        // Requests arriving together still leave one whole line each.
        try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<12 {
                group.addTask { try await self.post(#"{"hook_event_name":"PreToolUse","session_id":"s\#(index)","cwd":"/repo","tool_name":"Read"}"#,
                                                     to: "http://mimamori/event", socket: path) }
            }
            for try await _ in group {}
        }
        let all = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        #expect(all.count == 14)
        #expect(all.allSatisfy { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) != nil })
    }

    @Test func namesTheAgentThatCalled() async throws {
        let path = NSTemporaryDirectory() + "mimamori-test-\(UUID().uuidString.prefix(8)).sock"
        let received = Received()
        let server = HookSocketServer(path: path) { received.append($0) }
        // curl runs as this test's child, so this test process stands in for the agent.
        let name = try #require(ProcessInspector.executablePath(of: getpid())).split(separator: "/").last.map(String.init) ?? ""
        server.classifier = AgentClassifier(customNames: [name])
        try server.start()
        defer { server.stop() }
        #expect(server.isListening)
        var info = stat()
        #expect(stat(path, &info) == 0 && info.st_mode & 0o777 == 0o600)

        let claudeShaped = #"{"hook_event_name":"PreToolUse","session_id":"s1","cwd":"/repo","tool_name":"Edit","tool_input":{"file_path":"a.swift"}}"#
        #expect(try await post(claudeShaped, to: "http://mimamori/event", socket: path) == "204")
        #expect(try await post(claudeShaped, to: "http://mimamori/event?agent=codex", socket: path) == "204")
        #expect(try await post("", to: "http://mimamori/event?agent=aider&event=turn_end", socket: path) == "204")
        #expect(try await post("", to: "http://mimamori/event?agent=aider", socket: path) == "400")
        #expect(try await post("{}", to: "http://mimamori/nowhere", socket: path) == "404")
        for _ in 0..<50 where received.all.count < 3 { try await Task.sleep(for: .milliseconds(20)) }

        let events = received.all
        #expect(events.count == 3)
        #expect(events.first?.agent.id == name.lowercased())
        #expect(events.first?.filePath == "/repo/a.swift")
        #expect(events.dropFirst().first?.agent == .codex)
        let last = try #require(events.last)
        #expect(last.agent == .aider)
        #expect(last.name == .stop)
        #expect(last.cwd == ProcessInspector.currentDirectory(of: getpid()))
        #expect(server.receivedEvents == 3)
    }
}

@Suite("Hook setups for other agents")
struct AgentHookRecipeTests {
    private let socket = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/Mimamori/mimamori.sock"

    @Test func everySetupIsValidAndCoversItsEvents() throws {
        for recipe in AgentHookRecipe.allCases where recipe != .other && recipe.extensionHost == nil {
            let text = recipe.setup(socketPath: socket)
            let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let hooks = try #require(object["hooks"] as? [String: Any])
            #expect(Set(hooks.keys) == Set(recipe.events))
            #expect(text.contains("?agent=\(recipe.agentName)"))
            // Every event name the setup subscribes to is one Mimamori understands.
            for event in recipe.events {
                let translated = AgentEventTranslator.translate(["hook_event_name": event, "cwd": "/repo"], agent: AgentKind.named(recipe.agentName))
                #expect(translated?.name != .other, "\(recipe.title) \(event)")
            }
        }
        #expect(AgentHookRecipe.cursor.setup(socketPath: socket).contains("\"version\" : 1"))
    }

    @Test func theCommandIsPortableQuotedAndNeverFails() {
        let command = AgentHookRecipe.command(socketPath: socket, agent: "Weird Name!")
        #expect(command.contains("\"$HOME/Library/Application Support/Mimamori/mimamori.sock\""))
        #expect(command.contains("'http://mimamori/event?agent=weird-name'"))
        #expect(command.hasSuffix("|| true"))
        #expect(AgentHookRecipe.other.setup(socketPath: socket, agent: "") .contains("?agent=agent'"))
    }
}

@Suite("Prompts that have an agent set itself up")
struct AgentSetupPromptTests {
    private let home = "/Users/someone"
    private var socket: String { home + "/Library/Application Support/Mimamori/mimamori.sock" }

    @Test func everyPromptCarriesItsSetupAndHowToCheckIt() {
        for recipe in AgentHookRecipe.allCases {
            let prompt = AgentSetupPrompt.text(for: recipe, socketPath: socket, home: home)
            #expect(prompt.contains(socket), "\(recipe.title)")
            #expect(prompt.contains("http://mimamori/event?agent=\(recipe.agentName)"), "\(recipe.title)")
            #expect(prompt.contains(#"--unix-socket "$HOME/Library/Application Support/Mimamori/mimamori.sock" http://mimamori/health"#))
            #expect(prompt.contains("never file contents"))
            if let file = recipe.file { #expect(prompt.contains(file), "\(recipe.title)") }
            // The setup itself, as the pane shows it.
            let setup = recipe.setup(socketPath: socket, agent: recipe.agentName, home: home).trimmingCharacters(in: .newlines)
            if recipe != .other {
                #expect(prompt.contains(setup), "\(recipe.title)")
            }
        }
        #expect(AgentSetupPrompt.text(for: .omp, socketPath: socket, home: home).contains("```ts\n// Reports this OMP session"))
        #expect(AgentSetupPrompt.text(for: .codex, socketPath: socket, home: home).contains("trust Mimamori's"))
    }

    @Test func anyOtherAgentLearnsTheEventsAndItsOwnName() {
        let prompt = AgentSetupPrompt.text(for: .other, socketPath: socket, agent: "Zed Agent", home: home)
        #expect(prompt.hasPrefix("Please connect yourself"))
        for event in AgentEventTranslator.plainEvents {
            #expect(prompt.contains("`\(event.name)`: \(event.meaning)"))
        }
        #expect(prompt.contains(AgentHookRecipe.command(socketPath: socket, agent: "Zed Agent", home: home)))
        #expect(prompt.contains("http://mimamori/event?agent=zed-agent over the Unix socket"))
        // Wrapped lines read as one sentence.
        #expect(!prompt.contains("   are."))
        #expect(AgentSetupPrompt.text(for: .other, socketPath: socket, agent: "", home: home).contains("?agent=agent"))
    }
}

@Suite("OMP")
struct OMPTests {
    private let home = "/Users/someone"
    private var socket: String { home + "/Library/Application Support/Mimamori/mimamori.sock" }

    private func translate(_ json: String) -> HookEvent? {
        AgentEventTranslator.translate(Data(json.utf8), agent: AgentKind.named("omp"))
    }

    @Test func theProcessIsRecognised() {
        let classifier = AgentClassifier()
        #expect(classifier.classify(executable: "/Users/someone/.local/bin/omp", arguments: ["omp"]) == .omp)
        #expect(AgentKind.named("omp") == .omp)
        #expect(AgentKind.named("OMP") == .omp)
    }

    @Test func theExtensionPostsToTheSocketUnderHome() {
        let source = PiExtension.source(for: .omp, socketPath: socket, home: home)
        #expect(source.contains(#"const SOCKET = join(homedir(), "Library/Application Support/Mimamori/mimamori.sock");"#))
        #expect(source.contains(#"const ADDRESS = "/event?agent=omp";"#))
        #expect(!source.contains(home))
        let elsewhere = PiExtension.source(for: .omp, socketPath: "/tmp/m \"x\".sock", home: home)
        #expect(elsewhere.contains(#"const SOCKET = "/tmp/m \"x\".sock";"#))
        #expect(AgentHookRecipe.omp.setup(socketPath: socket).hasPrefix("// Reports this OMP session to Mimamori"))
    }

    @Test func itListensToOMPsEventsAndPostsOnesMimamoriKnows() throws {
        let source = PiExtension.source(for: .omp, socketPath: socket, home: home)
        for event in PiExtension.events {
            #expect(source.contains("pi.on(\"\(event)\""), "\(event)")
        }
        let listened = try Regex(#"pi\.on\("([a-z_]+)""#)
        #expect(Set(source.matches(of: listened).map { String($0.output[1].substring ?? "") }) == Set(PiExtension.events))
        let posted = try Regex(#"base\("([A-Za-z_]+)""#)
        let names = Set(source.matches(of: posted).map { String($0.output[1].substring ?? "") })
        #expect(names.isSubset(of: Set(PiExtension.postedEvents)))
        #expect(names.contains("turn_start") && names.contains("turn_end"))
        for event in PiExtension.postedEvents {
            let translated = try #require(translate(#"{"event":"\#(event)","session_id":"s1","cwd":"/repo"}"#), "\(event)")
            // tasks_changed only lists the background jobs, and changes no state by itself.
            #expect((translated.name == .other) == (event == "tasks_changed"), "\(event)")
            #expect(translated.agent == .omp)
        }
        #expect(source.contains(#"event: "tasks_changed""#))
        #expect(source.contains("ctx?.getAsyncJobSnapshot?.()"))
        // Edits and failures read as they do for every other agent.
        #expect(source.contains(#"event.isError ? "tool_failed" : "tool_end""#))
    }

    @Test func itsStepsReadLikeAnyAgents() throws {
        let edit = try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"edit","tool_use_id":"c1","tool_input":{"path":"src/a.ts"}}"#))
        #expect(edit.name == .preToolUse)
        #expect(edit.filePath == "/repo/src/a.ts")
        #expect(edit.isMutatingTool)
        let bash = try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_input":{"command":"swift test"}}"#))
        #expect(bash.command == "swift test")
        #expect(bash.isMutatingTool)
        let read = try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"read","tool_input":{"path":"README.md"}}"#))
        #expect(!read.isMutatingTool)
        let sub = try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"grep","agent_id":"0-Explore","agent_type":"explore"}"#))
        #expect(sub.agentID == "0-Explore")
        #expect(sub.agentType == "explore")
        let stop = try #require(translate(#"{"event":"SubagentStop","session_id":"s1","cwd":"/repo","agent_id":"0-Explore"}"#))
        #expect(stop.name == .subagentStop)
    }

    /// As in a live session: a command OMP moved to the background after a minute, a turn that
    /// ended waiting only on it, and the job ending while the agent sat waiting.
    @Test func aTurnEndedOnABackgroundJobWaitsOnItUntilItEnds() throws {
        var machine = AgentStatusMachine()
        let job = #"[{"id":"bg_2","type":"shell","status":"running","description":"Load test"}]"#
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Run it","background_tasks":[]}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1","tool_input":{"command":"dart run bin/run.dart"},"background_tasks":[]}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"tool_end","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1","background_tasks":\#(job)}"#)))
        #expect(machine.status?.backgroundCommands == 1)
        #expect(machine.status?.commands.first?.description == "Load test")
        let notes = machine.apply(try #require(translate(#"{"event":"turn_end","session_id":"s1","cwd":"/repo","background_tasks":\#(job)}"#)))
        #expect(machine.status?.activity == .ready)
        #expect(machine.status?.backgroundCommands == 1)
        #expect(notes.count == 1)
        // The job ends with no turn: the list says so, and nothing else changes.
        let ended = machine.apply(try #require(translate(#"{"event":"tasks_changed","session_id":"s1","cwd":"/repo","background_tasks":[]}"#)))
        #expect(ended.isEmpty)
        #expect(machine.status?.activity == .ready)
        #expect(machine.status?.backgroundCommands == 0)
        #expect(machine.status?.commands.first?.finishedAt != nil)
    }

    @Test func aTasksChangedMidTurnKeepsTheAgentWorking() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Run it"}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"read","tool_use_id":"r1","tool_input":{"path":"a.md"}}"#)))
        let before = machine.status?.activity
        _ = machine.apply(try #require(translate(#"{"event":"tasks_changed","session_id":"s1","cwd":"/repo","background_tasks":[{"id":"bg_1","type":"shell"}]}"#)))
        #expect(machine.status?.activity == before)
        #expect(machine.status?.backgroundCommands == 1)
    }

    @Test func aTurnWithAQuestionNeedsYouUntilItIsAnswered() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Ship it"}"#)))
        #expect(machine.status?.task == "Ship it")
        _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"ask","tool_use_id":"q1","tool_input":{"question":"Which branch?"}}"#)))
        #expect(machine.status?.activity == .askedQuestion(detail: "Which branch?"))
        _ = machine.apply(try #require(translate(#"{"event":"tool_end","session_id":"s1","cwd":"/repo","tool_name":"ask","tool_use_id":"q1"}"#)))
        #expect(machine.status?.activity == .working(tool: nil, detail: nil))
        _ = machine.apply(try #require(translate(#"{"event":"needs_permission","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1"}"#)))
        #expect(machine.status?.activity == .needsPermission(tool: "bash", detail: nil))
        _ = machine.apply(try #require(translate(#"{"event":"turn_end","session_id":"s1","cwd":"/repo"}"#)))
        #expect(machine.status?.activity == .ready)
    }

    @Test func aPermissionAllowedInOMPGoesBackToWork() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Ship it"}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1","tool_input":{"command":"make"}}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"needs_permission","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1"}"#)))
        #expect(machine.status?.activity == .needsPermission(tool: "bash", detail: nil))
        // Another call's answer settles nothing.
        _ = machine.apply(try #require(translate(#"{"event":"permission_granted","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b0"}"#)))
        #expect(machine.status?.activity == .needsPermission(tool: "bash", detail: nil))
        _ = machine.apply(try #require(translate(#"{"event":"permission_granted","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1"}"#)))
        #expect(machine.status?.activity == .working(tool: "bash", detail: "make"))
        #expect(machine.status?.pendingPermission == nil)
        // The call itself is still running.
        #expect(machine.status?.recentToolCalls.last?.finishedAt == nil)
    }

    @Test func aPermissionDeniedInOMPEndsItsCall() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Ship it"}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1","tool_input":{"command":"rm -rf build"}}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"needs_permission","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1"}"#)))
        _ = machine.apply(try #require(translate(#"{"event":"permission_denied","session_id":"s1","cwd":"/repo","tool_name":"bash","tool_use_id":"b1","message":"denied by user"}"#)))
        #expect(machine.status?.activity == .working(tool: nil, detail: nil))
        #expect(machine.status?.recentToolCalls.last?.failed == true)
    }

    @Test func theExtensionHoldsBackRequestsAnsweredAtOnce() {
        let source = PiExtension.source(for: .omp, socketPath: socket, home: home)
        #expect(source.contains("const APPROVAL_DELAY = 1500;"))
        #expect(source.contains("if (!entry.posted) return;"))
    }

    @Test func askReadsItsQuestionsFromItsForm() throws {
        let form = #"<form><p>Pick a server.</p><fieldset><legend>1. Where does it run?</legend><label><input type='radio' name='server' value='cloud' checked> Cloud &amp; free — no infra</label><label><input type='radio' name='server' value='local'> Local</label></fieldset></form>"#
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Ship it"}"#)))
        let ask = try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"ask","tool_use_id":"q1","tool_input":{"html":"\#(form)"}}"#))
        #expect(ask.summary == "1. Where does it run?")
        // Shown only: with no JSON, nothing answers them in place of OMP's dialog.
        #expect(ask.questionsJSON == nil)
        _ = machine.apply(ask)
        #expect(machine.status?.activity == .askedQuestion(detail: "1. Where does it run?"))
        let question = try #require(machine.status?.questions?.first)
        #expect(question.options == [.init(label: "Cloud & free", description: "no infra"), .init(label: "Local")])
        #expect(!question.multiSelect)
        _ = machine.apply(try #require(translate(#"{"event":"tool_end","session_id":"s1","cwd":"/repo","tool_name":"ask","tool_use_id":"q1"}"#)))
        #expect(machine.status?.questions == nil)
    }

    @Test func theExtensionSendsAsksFormOnly() {
        let source = PiExtension.source(for: .omp, socketPath: socket, home: home)
        #expect(source.contains(#"if (tool === "ask" && typeof form === "string") out.html = form.slice(0, FORM_LIMIT);"#))
        #expect(source.contains("const input = inputs(event.input, event.toolName);"))
    }

    /// OMP's edit names its file inside the patch, sometimes shortened; its result has the whole path.
    @Test func anEditTakesTheFileItsEndNames() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"event":"turn_start","session_id":"s1","cwd":"/repo","prompt":"Fix it"}"#)))
        for (id, start) in [("e1", "{}"), ("e2", #"{"path":"a.ts"}"#), ("e3", #"{"path":"src/a.ts"}"#)] {
            _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"edit","tool_use_id":"\#(id)","tool_input":\#(start)}"#)))
            let notes = machine.apply(try #require(translate(#"{"event":"tool_end","session_id":"s1","cwd":"/repo","tool_name":"edit","tool_use_id":"\#(id)","tool_input":{"path":"/repo/src/a.ts"}}"#)))
            let step = try #require(notes.compactMap(\.step).first)
            #expect(step.path == "/repo/src/a.ts", "\(id)")
            #expect(step.summary?.hasSuffix("src/a.ts") == true, "\(id)")
        }
        // An end that names no file leaves what the start said.
        _ = machine.apply(try #require(translate(#"{"event":"tool_start","session_id":"s1","cwd":"/repo","tool_name":"edit","tool_use_id":"e4","tool_input":{"path":"b.ts"}}"#)))
        let notes = machine.apply(try #require(translate(#"{"event":"tool_failed","session_id":"s1","cwd":"/repo","tool_name":"edit","tool_use_id":"e4","tool_input":{}}"#)))
        #expect(notes.compactMap(\.step).first?.path == "/repo/b.ts")
    }

    @Test func theExtensionSendsOnlyTheFileOfAnEdit() {
        let source = PiExtension.source(for: .omp, socketPath: socket, home: home)
        #expect(source.contains(#"if (event.toolName === "edit") input.path ??= namedFile(event.input?.input, ctx?.cwd);"#))
        #expect(source.contains(#"if (event.toolName === "edit") input.path = editedFile(event.details) ?? input.path;"#))
        #expect(source.contains(#"const INPUTS = ["path", "file_path", "command", "pattern", "url", "description", "prompt", "query", "question", "title"];"#))
    }
}

@Suite("OMP's ask form")
struct AskFormTests {
    @Test func eachFieldsetIsAQuestion() throws {
        let html = """
        <form>
          <p>Context: <b>the plumbing</b> is shipped.</p>
          <fieldset>
            <legend>1. Which surface first?</legend>
            <label><input type="checkbox" name="s" value="ios"> <b>iOS</b> — the phone</label>
            <label><input type='checkbox' name='s' value='mac'> Mac</label>
          </fieldset>
          <fieldset><legend>2. Anything else?</legend><textarea name="notes"></textarea></fieldset>
          <fieldset><legend>3. Region</legend><select name="r"><option>us-west-2</option><option>eu&#8209;west&#x2D;1</option></select></fieldset>
        </form>
        """
        let questions = try #require(AskForm.questions(in: html))
        #expect(questions.map(\.question) == ["1. Which surface first?", "2. Anything else?", "3. Region"])
        #expect(questions[0].multiSelect)
        #expect(questions[0].options == [.init(label: "iOS", description: "the phone"), .init(label: "Mac")])
        #expect(questions[1].options.isEmpty)
        #expect(questions[2].options.map(\.label) == ["us-west-2", "eu\u{2011}west-1"])
        #expect(AskForm.lead(in: html) == "Context: the plumbing is shipped.")
    }

    @Test func withoutFieldsetsButtonsAreGroupedByName() throws {
        let html = """
        <form>
          <p>A tab is open in your Orca window.</p>
          <label>Done installing the app?</label>
          <input type="radio" name="done" value="yes" checked> Yes — installed (or <b>something</b> else)
          <input type="radio" name="done" value="note"> It asked something unexpected
          <label>Notes</label>
          <textarea name="notes"></textarea>
          <p>Which to keep?</p>
          <label><input type="checkbox" name="keep" value="a"> Alpha</label>
          <label><input type="checkbox" name="keep" value="b"> Beta (fast — risky)</label>
        </form>
        """
        let questions = try #require(AskForm.questions(in: html))
        #expect(questions.map(\.question) == ["Done installing the app?", "Which to keep?"])
        #expect(questions[0].options == [.init(label: "Yes", description: "installed (or something else)"),
                                         .init(label: "It asked something unexpected")])
        #expect(!questions[0].multiSelect)
        #expect(questions[1].multiSelect)
        // A dash inside parentheses is part of the label.
        #expect(questions[1].options.map(\.label) == ["Alpha", "Beta (fast — risky)"])
    }

    @Test func aFormWithNothingToChooseHasNoQuestions() {
        #expect(AskForm.questions(in: "<form><label>Notes</label><textarea name=\"n\"></textarea></form>") == nil)
        #expect(AskForm.lead(in: "<form><p>Go on?</p></form>") == "Go on?")
    }

    @Test func aCutOffFormStillReadsWhatItHas() throws {
        let html = #"<form><fieldset><legend>Run it now?</legend><label><input type="radio" name="go" value="y"> Yes</label><label><input type="radio" name="go""#
        let question = try #require(AskForm.questions(in: html)?.first)
        #expect(question.question == "Run it now?")
        #expect(question.options.map(\.label) == ["Yes"])
    }

    @Test func attributesAndEntities() {
        #expect(AskForm.attribute("type", in: #"<input type="radio" name="type">"#) == "radio")
        #expect(AskForm.attribute("multiple", in: "<select name=r multiple>") == "")
        #expect(AskForm.attribute("value", in: #"<input name="value">"#) == nil)
        #expect(AskForm.decodeEntities("a &lt;b&gt; &amp;c &bogus; &") == "a <b> &c &bogus; &")
        #expect(AskForm.elements("p", in: "<pre>x</pre><p>y</p>") == ["<p>y</p>"])
    }
}

@Suite("pi")
struct PiTests {
    private let home = "/Users/someone"
    private var socket: String { home + "/Library/Application Support/Mimamori/mimamori.sock" }

    @Test func theProcessIsRecognisedButNotEverythingCalledPi() {
        let classifier = AgentClassifier()
        let cli = "/Users/someone/.hermes/node/lib/node_modules/@earendil-works/pi-coding-agent/dist/cli.js"
        #expect(classifier.classify(executable: "/usr/local/bin/node", arguments: ["node", cli]) == .pi)
        #expect(classifier.classify(executable: "/Users/someone/.local/bin/pi", arguments: ["pi"]) == .pi)
        #expect(classifier.classify(executable: "/usr/bin/python3", arguments: ["python3", "pi_digits.py"]) == nil)
        #expect(classifier.classify(executable: "/usr/local/bin/pi-hole", arguments: []) == nil)
        #expect(AgentKind.named("pi") == .pi)
        #expect(AgentKind.named("omp") == .omp)
    }

    @Test func itGetsTheSameExtensionUnderItsOwnName() {
        let pi = PiExtension.source(for: .pi, socketPath: socket, home: home)
        let omp = PiExtension.source(for: .omp, socketPath: socket, home: home)
        #expect(pi.hasPrefix("// Reports this pi session to Mimamori"))
        #expect(pi.contains(#"const ADDRESS = "/event?agent=pi";"#))
        #expect(pi.replacingOccurrences(of: "agent=pi", with: "agent=omp").replacingOccurrences(of: "this pi session", with: "this OMP session") == omp)
        #expect(AgentHookRecipe.pi.file == "~/.pi/agent/extensions/mimamori.ts")
        #expect(AgentHookRecipe.pi.setup(socketPath: socket, home: home) == pi)
        #expect(AgentSetupPrompt.text(for: .pi, socketPath: socket, home: home).contains("~/.pi/agent/extensions/mimamori.ts"))
        // Node and Bun both have node:http; Bun's fetch over a socket isn't in Node.
        #expect(pi.contains(#"import { request } from "node:http";"#))
        #expect(!pi.contains("fetch("))
        // pi's print mode exits straight after a turn: those handlers wait for the events to go.
        #expect(pi.components(separatedBy: "return flush();").count == 3)
    }

    @Test func itsEventsReadAsPis() throws {
        let event = try #require(AgentEventTranslator.translate(Data(#"{"event":"tool_start","session_id":"p1","cwd":"/repo","tool_name":"write","tool_input":{"path":"a.md"}}"#.utf8), agent: AgentKind.named("pi")))
        #expect(event.agent == .pi)
        #expect(event.filePath == "/repo/a.md")
        #expect(event.isMutatingTool)
    }
}

@Suite("Qwen Code")
struct QwenCodeTests {
    private func translate(_ json: String) -> HookEvent? {
        AgentEventTranslator.translate(Data(json.utf8), agent: AgentKind.named("qwen"))
    }

    @Test func theProcessIsRecognisedButNotEverythingCalledQwen() {
        let classifier = AgentClassifier()
        let node = "/Users/someone/.local/lib/qwen-code/node/bin/node"
        // The standalone installer's layout, and an npm install.
        #expect(classifier.classify(executable: node, arguments: [node, "/Users/someone/.local/lib/qwen-code/lib/cli-entry.js"]) == .qwen)
        #expect(classifier.classify(executable: "/usr/local/bin/node",
                                    arguments: ["node", "/usr/local/lib/node_modules/@qwen-code/qwen-code/cli.js"]) == .qwen)
        #expect(classifier.classify(executable: "/usr/local/bin/qwen", arguments: ["qwen"]) == .qwen)
        // A model's own scripts, and anyone's cli-entry.js, are not the agent.
        #expect(classifier.classify(executable: "/usr/bin/python3", arguments: ["python3", "qwen_vl.py"]) == nil)
        #expect(classifier.classify(executable: "/usr/local/bin/node", arguments: ["node", "/work/my-tool/lib/cli-entry.js"]) == nil)
        #expect(AgentKind.named("qwen-code") == .qwen)
        #expect(AgentKind.named("Qwen Code") == .qwen)
    }

    @Test func itsSetupUsesClaudeCodesNamesAndMilliseconds() throws {
        let socket = "/Users/someone/Library/Application Support/Mimamori/mimamori.sock"
        let text = AgentHookRecipe.qwen.setup(socketPath: socket, home: "/Users/someone")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let hooks = try #require(object["hooks"] as? [String: [[String: Any]]])
        #expect(hooks.keys.contains("PreToolUse") && hooks.keys.contains("Stop") && hooks.keys.contains("PermissionRequest"))
        let hook = try #require((hooks["Stop"]?.first?["hooks"] as? [[String: Any]])?.first)
        #expect(hook["timeout"] as? Int == 5000)
        #expect((hook["command"] as? String)?.contains("?agent=qwen") == true)
        #expect(AgentSetupPrompt.text(for: .qwen, socketPath: socket, home: "/Users/someone").contains("~/.qwen/settings.json"))
    }

    @Test func itsStepsReadLikeAnyAgents() throws {
        let edit = try #require(translate(#"{"hook_event_name":"PreToolUse","session_id":"q1","cwd":"/repo","tool_name":"edit","tool_use_id":"t1","tool_input":{"file_path":"/repo/src/a.ts","old_string":"x","new_string":"y"}}"#))
        #expect(edit.agent == .qwen)
        #expect(edit.name == .preToolUse)
        #expect(edit.filePath == "/repo/src/a.ts")
        #expect(edit.isMutatingTool)
        let shell = try #require(translate(#"{"hook_event_name":"PreToolUse","session_id":"q1","cwd":"/repo","tool_name":"run_shell_command","tool_input":{"command":"npm test"}}"#))
        #expect(shell.command == "npm test")
        #expect(shell.isMutatingTool)
        let sub = try #require(translate(#"{"hook_event_name":"PreToolUse","session_id":"q1","cwd":"/repo","tool_name":"read_file","agent_id":"a1","agent_type":"Explorer","tool_input":{"file_path":"README.md"}}"#))
        #expect(sub.agentID == "a1")
        #expect(!sub.isMutatingTool)
    }

    @Test func signingInIsNotNews() throws {
        var machine = AgentStatusMachine()
        let start = try #require(translate(#"{"hook_event_name":"SessionStart","session_id":"q1","cwd":"/repo","source":"startup"}"#))
        _ = machine.apply(start)
        let signedIn = try #require(translate(#"{"hook_event_name":"Notification","session_id":"q1","cwd":"/repo","notification_type":"auth_success","message":"Successfully authenticated with openai"}"#))
        let before = machine.status?.activity
        #expect(machine.apply(signedIn).isEmpty)
        #expect(machine.status?.activity == before)
    }

    @Test func aPromptHandedBackAfterAToolIsTheSameTurn() throws {
        // Qwen Code sends an empty UserPromptSubmit when it gives the model a tool's result.
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"UserPromptSubmit","session_id":"q1","cwd":"/repo","prompt":"Run cat a.txt"}"#)))
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"PreToolUse","session_id":"q1","cwd":"/repo","tool_name":"run_shell_command","tool_use_id":"t1","tool_input":{"command":"cat a.txt"}}"#)))
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"PostToolUse","session_id":"q1","cwd":"/repo","tool_name":"run_shell_command","tool_use_id":"t1"}"#)))
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"UserPromptSubmit","session_id":"q1","cwd":"/repo","prompt":""}"#)))
        #expect(machine.status?.task == "Run cat a.txt")
        #expect(machine.status?.toolCallsThisTurn == 1)
    }

    @Test func itsQuestionsNeedYouUntilAnswered() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"UserPromptSubmit","session_id":"q1","cwd":"/repo","prompt":"Ship it"}"#)))
        let ask = try #require(translate(#"{"hook_event_name":"PreToolUse","session_id":"q1","cwd":"/repo","tool_name":"ask_user_question","tool_use_id":"t2","tool_input":{"questions":[{"question":"Which branch?","header":"Branch","options":[{"label":"main","description":"the main branch"},{"label":"dev","description":"the dev branch"}],"multiSelect":false}]}}"#))
        #expect(ask.isQuestionTool)
        #expect(ask.questions?.first?.question == "Which branch?")
        _ = machine.apply(ask)
        #expect(machine.status?.activity == .askedQuestion(detail: "Which branch?"))
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"PostToolUse","session_id":"q1","cwd":"/repo","tool_name":"ask_user_question","tool_use_id":"t2"}"#)))
        #expect(machine.status?.activity == .working(tool: nil, detail: nil))
        _ = machine.apply(try #require(translate(#"{"hook_event_name":"Stop","session_id":"q1","cwd":"/repo"}"#)))
        #expect(machine.status?.activity == .ready)
    }
}

@Suite("Agent glyphs")
struct AgentGlyphTests {
    @Test func everyAgentHasASymbolThatExists() {
        let custom = [AgentKind.named("my-agent"), AgentKind.unnamed, AgentKind(id: "42", displayName: "42")].compactMap { $0 }
        for kind in AgentKind.known + custom {
            #expect(NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil) != nil, "\(kind.displayName): \(kind.symbolName)")
        }
        // Known agents each get their own.
        #expect(Set(AgentKind.known.map(\.symbolName)).count == AgentKind.known.count)
        #expect(AgentKind.named("my-agent")?.symbolName == "m.circle")
        #expect(AgentKind.symbolName(forDisplayName: "Codex") == "curlybraces")
        #expect(AgentKind.symbolName(forDisplayName: "Zed Agent") == "z.circle")
    }
}
