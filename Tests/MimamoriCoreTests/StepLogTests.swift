import Foundation
import Testing
@testable import MimamoriCore

@Suite("Timeline steps from hook events")
struct TimelineStepNoteTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func event(_ name: HookEvent.Name, tool: String? = nil, id: String? = nil, file: String? = nil,
                       message: String? = nil, agent: String? = nil, interrupt: Bool = false, batch: [String] = [],
                       at seconds: TimeInterval) -> HookEvent {
        HookEvent(name: name, rawName: name.rawValue, sessionID: "s1", cwd: "/repo", toolName: tool, toolUseID: id,
                  filePath: file, summary: file, message: message, agentID: agent, isInterrupt: interrupt,
                  batchToolUseIDs: batch, receivedAt: at(seconds))
    }

    private func steps(_ notes: [AgentNote]) -> [StepRecord] { notes.filter { $0.kind == .toolFinished }.compactMap(\.step) }

    @Test func aFinishedCallBecomesAStep() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "Add a login form\nwith a remember-me box", at: 0))
        let started = machine.apply(event(.preToolUse, tool: "Edit", id: "e1", file: "/repo/Login.swift", at: 2))
        #expect(steps(started).isEmpty)
        let notes = machine.apply(event(.postToolUse, tool: "Edit", id: "e1", file: "/repo/Login.swift", at: 5))
        let step = try #require(steps(notes).first)
        #expect(steps(notes).count == 1)
        #expect(step.callID == "e1" && step.tool == "Edit" && step.category == .edit)
        #expect(step.sessionID == "s1" && step.agent == "claude" && step.agentID == nil)
        #expect(step.path == "/repo/Login.swift")
        #expect(step.startedAt == at(2) && step.finishedAt == at(5))
        #expect(step.outcome == .finished)
        // The app fills the worktree in.
        #expect(step.worktree.isEmpty)
    }

    @Test func tellsHowACallEnded() {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "go", at: 0))
        _ = machine.apply(event(.preToolUse, tool: "Bash", id: "b1", at: 1))
        #expect(steps(machine.apply(event(.postToolUseFailure, tool: "Bash", id: "b1", at: 2))).map(\.outcome) == [.failed])
        _ = machine.apply(event(.preToolUse, tool: "Bash", id: "b2", at: 3))
        #expect(steps(machine.apply(event(.postToolUseFailure, tool: "Bash", id: "b2", interrupt: true, at: 4))).map(\.outcome)
                == [.interrupted])
        _ = machine.apply(event(.preToolUse, tool: "Write", id: "w1", at: 5))
        #expect(steps(machine.apply(event(.permissionDenied, tool: "Write", id: "w1", at: 6))).map(\.outcome) == [.denied])
        // Denied in the agent's prompt: only the batch says it's done.
        _ = machine.apply(event(.preToolUse, tool: "Edit", id: "x1", at: 7))
        #expect(steps(machine.apply(event(.postToolBatch, batch: ["x1"], at: 8))).map(\.outcome) == [.denied])
        // A turn ending with a call still open ends it too.
        _ = machine.apply(event(.preToolUse, tool: "Read", id: "r1", at: 9))
        let stop = machine.apply(event(.stop, at: 10))
        #expect(steps(stop).map { "\($0.callID) \($0.outcome)" } == ["r1 interrupted"])
    }

    @Test func eachCallIsToldOnce() {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "go", at: 0))
        _ = machine.apply(event(.preToolUse, tool: "Read", id: "r1", at: 1))
        #expect(steps(machine.apply(event(.postToolUse, tool: "Read", id: "r1", at: 2))).count == 1)
        // A late batch naming a call already ended adds nothing.
        #expect(steps(machine.apply(event(.postToolBatch, batch: ["r1"], at: 3))).isEmpty)
        #expect(steps(machine.apply(event(.stop, at: 4))).isEmpty)
    }

    @Test func aCallLeftOpenStaysWithItsSession() {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "go", at: 0))
        _ = machine.apply(event(.preToolUse, tool: "Read", id: "r1", at: 1))
        var other = event(.userPromptSubmit, message: "something else", at: 5)
        other.sessionID = "s2"
        let notes = machine.apply(other)
        #expect(steps(notes).map { "\($0.callID) \($0.sessionID ?? "") \($0.outcome)" } == ["r1 s1 interrupted"])
    }

    @Test func aSubagentsStepSaysWhichSubagent() {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "go", at: 0))
        _ = machine.apply(event(.preToolUse, tool: "Grep", id: "g1", agent: "a1", at: 1))
        let notes = machine.apply(event(.postToolUse, tool: "Grep", id: "g1", agent: "a1", at: 2))
        #expect(steps(notes).map(\.agentID) == ["a1"])
    }

    @Test func aCallDeclinedInTheAgentsPromptIsADeniedStepAndEndsTheTurn() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "Clean up", at: 0))
        _ = machine.apply(event(.preToolUse, tool: "Bash", id: "b1", at: 1))
        _ = machine.apply(event(.permissionRequest, tool: "Bash", at: 2))
        let declined = machine.noteDeclined(at: at(5))
        let notes = try #require(declined)
        #expect(steps(notes).map { "\($0.callID) \($0.outcome)" } == ["b1 denied"])
        let turn = try #require(notes.first { $0.kind == .turnClosed }?.turn)
        #expect(turn.startedAt == at(0) && turn.endedAt == at(5) && turn.prompt == "Clean up")
    }

    @Test func anotherSessionTakingOverEndsTheLastOnesTurn() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "First", at: 0))
        var other = event(.userPromptSubmit, message: "Second", at: 9)
        other.sessionID = "s2"
        let notes = machine.apply(other)
        let closed = try #require(notes.first { $0.kind == .turnClosed }?.turn)
        #expect(closed.sessionID == "s1" && closed.startedAt == at(0) && closed.endedAt == at(9) && closed.prompt == "First")
        let opened = try #require(notes.first { $0.kind == .turnStarted }?.turn)
        #expect(opened.sessionID == "s2" && opened.endedAt == nil)
    }

    @Test func aSessionThatWentEndsItsCallsAndTurnWhenLastHeard() throws {
        var machine = AgentStatusMachine()
        _ = machine.apply(event(.userPromptSubmit, message: "go", at: 0))
        _ = machine.apply(event(.preToolUse, tool: "Read", id: "r1", at: 4))
        let notes = machine.close(at: at(4))
        #expect(steps(notes).map { "\($0.callID) \($0.outcome) \($0.finishedAt == at(4))" } == ["r1 interrupted true"])
        let turn = try #require(notes.first { $0.kind == .turnClosed }?.turn)
        #expect(turn.startedAt == at(0) && turn.endedAt == at(4))
        // Told once.
        #expect(machine.close(at: at(8)).isEmpty)
    }

    @Test func aStatusFromARecordHasNothingToEnd() {
        var machine = AgentStatusMachine()
        _ = machine.adopt(ClaudeSessionRecord(pid: 7, sessionID: "s1", status: "busy", statusUpdatedAt: at(0)))
        #expect(machine.status?.fromSessionRecord == true)
        #expect(machine.close(at: at(4)).isEmpty)
    }

    @Test func turnsCarryTheirStartEndAndPrompt() throws {
        var machine = AgentStatusMachine()
        let started = machine.apply(event(.userPromptSubmit, message: "\n  Add a login form  \nwith a box", at: 0))
        let open = try #require(started.first { $0.kind == .turnStarted }?.turn)
        #expect(open.startedAt == at(0) && open.endedAt == nil)
        #expect(open.prompt == "Add a login form")
        #expect(open.sessionID == "s1" && open.agent == "claude")
        let ended = machine.apply(event(.stop, at: 30))
        let closed = try #require(ended.first { $0.kind == .turnFinished }?.turn)
        #expect(closed.startedAt == at(0) && closed.endedAt == at(30))
        #expect(closed.prompt == "Add a login form")
    }

    @Test func longTextIsCut() {
        let step = StepRecord(sessionID: nil, agent: "claude", agentID: nil, callID: "c", tool: "Bash",
                              summary: String(repeating: "x", count: 2_000), path: nil, startedAt: start, finishedAt: start,
                              outcome: .finished)
        #expect(step.summary?.count == StepRecord.maxSummary + 1)
        let turn = TurnRecord(sessionID: nil, agent: "claude", startedAt: start, endedAt: nil, prompt: String(repeating: "y", count: 900))
        #expect(turn.prompt?.count == TurnRecord.maxPrompt + 1)
    }
}

@Suite("Step log")
struct StepLogTests {
    @Test func pathsInsideTheWorktreeAreRelativeToIt() {
        #expect(StepRecord.path("/w/Sources/A.swift", in: "/w") == "Sources/A.swift")
        #expect(StepRecord.path("/w2/A.swift", in: "/w") == "/w2/A.swift")
        #expect(StepRecord.path("A.swift", in: "/w") == "A.swift")
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("mimamori-steps-\(UUID().uuidString)")
            .appendingPathComponent("steps.jsonl")
    }

    private func step(_ id: String, worktree: String = "/w", at date: Date) -> StepLogLine {
        StepLogLine(step: StepRecord(worktree: worktree, sessionID: "s", agent: "claude", agentID: nil, callID: id, tool: "Edit",
                                     summary: "a.swift", path: "a.swift", startedAt: date.addingTimeInterval(-1), finishedAt: date,
                                     outcome: .finished))
    }

    @Test func stepsAndTurnsSurviveAReload() {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // Whole seconds, so dates compare equal after a trip through JSON.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let log = StepLog(url: url, retention: 86_400, label: "test-steps")
        let turn = StepLogLine(turn: TurnRecord(worktree: "/w", sessionID: "s", agent: "claude", startedAt: now.addingTimeInterval(-60),
                                                endedAt: nil, prompt: "Do it"))
        log.append([turn, step("e1", at: now.addingTimeInterval(-30))])
        log.flush()
        let reloaded = StepLog(url: url, retention: 86_400, label: "test-steps").load(now: now)
        #expect(reloaded == [turn, step("e1", at: now.addingTimeInterval(-30))])
        #expect(reloaded.map(\.worktree) == ["/w", "/w"])
    }

    @Test func dropsOldStepsAndKeepsTheNewest() {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let now = Date()
        let log = StepLog(url: url, retention: 3_600, maxEntries: 2, label: "test-steps")
        log.append([step("old", at: now.addingTimeInterval(-7_200)), step("a", at: now.addingTimeInterval(-30)),
                    step("b", at: now.addingTimeInterval(-20)), step("c", at: now.addingTimeInterval(-10))])
        log.trim()
        log.flush()
        let kept = StepLog(url: url, retention: 3_600, maxEntries: 2, label: "test-steps").load(now: now)
        #expect(kept.compactMap(\.step?.callID) == ["b", "c"])
    }

    @Test func forgetsAWorktreesSteps() {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let now = Date()
        let log = StepLog(url: url, retention: 86_400, label: "test-steps")
        log.append([step("a", worktree: "/one", at: now), step("b", worktree: "/two", at: now)])
        log.remove { $0.worktree == "/one" }
        log.flush()
        #expect(StepLog(url: url, retention: 86_400, label: "test-steps").load(now: now).compactMap(\.step?.callID) == ["b"])
    }

    @Test func skipsADamagedLine() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let now = Date()
        let log = StepLog(url: url, retention: 86_400, label: "test-steps")
        log.append([step("a", at: now)])
        log.flush()
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"step\":{\"callID\":".utf8))
        try handle.close()
        #expect(StepLog(url: url, retention: 86_400, label: "test-steps").load(now: now).compactMap(\.step?.callID) == ["a"])
    }
}
