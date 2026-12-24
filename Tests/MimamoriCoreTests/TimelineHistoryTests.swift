import Foundation
import Testing
@testable import MimamoriCore

@Suite("Timeline history")
struct TimelineHistoryTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func step(_ id: String, _ tool: String, from: TimeInterval, to: TimeInterval, session: String = "s1",
                      agent: String = "claude", subagent: String? = nil, outcome: StepOutcome = .finished) -> StepLogLine {
        StepLogLine(step: StepRecord(worktree: "/w", sessionID: session, agent: agent, agentID: subagent, callID: id, tool: tool,
                                     summary: nil, path: nil, startedAt: at(from), finishedAt: at(to), outcome: outcome))
    }

    private func turn(_ from: TimeInterval, _ to: TimeInterval?, session: String = "s1", prompt: String? = nil) -> StepLogLine {
        StepLogLine(turn: TurnRecord(worktree: "/w", sessionID: session, agent: "claude", startedAt: at(from),
                                     endedAt: to.map(at), prompt: prompt))
    }

    /// The turn a session's status says it is in.
    private func current(_ from: TimeInterval, session: String = "s1", prompt: String? = nil) -> TimelineLiveTurn {
        TimelineLiveTurn(sessionID: session, agent: "claude", startedAt: at(from), prompt: prompt)
    }

    @Test func groupsStepsIntoLanesBySession() {
        let history = TimelineHistory(lines: [
            step("b", "Edit", from: 20, to: 22, session: "s2", agent: "hermes"),
            step("a", "Read", from: 10, to: 11),
            step("c", "Grep", from: 30, to: 31, subagent: "x1"),
            step("d", "Glob", from: 32, to: 33, subagent: "x2"),
            step("e", "Grep", from: 34, to: 35, subagent: "x1"),
        ])
        #expect(history.steps.map(\.callID) == ["a", "b", "c", "d", "e"])
        // In the order each began.
        #expect(history.lanes.map(\.id) == ["session:s1", "session:s2"])
        #expect(history.lanes.map(\.agent) == ["claude", "hermes"])
        #expect(history.lanes.first?.subagents == ["x1", "x2"])
        #expect(history.start == at(10))
    }

    @Test func anOpenCallJoinsUntilItsLineComes() {
        let open = AgentToolCall(id: "live", toolName: "Bash", summary: "make", filePath: nil, startedAt: at(40))
        let waiting = TimelineLiveCall(sessionID: "s1", agent: "claude", call: open, waiting: true)
        let history = TimelineHistory(lines: [step("a", "Read", from: 10, to: 11)], live: [waiting])
        let live = history.steps.last
        #expect(live?.callID == "live" && live?.isRunning == true && live?.waiting == true && live?.outcome == nil)
        #expect(live?.end(now: at(50)) == at(50))
        // Once it has ended, its line wins.
        let ended = TimelineHistory(lines: [step("a", "Read", from: 10, to: 11), step("live", "Bash", from: 40, to: 45)],
                                    live: [waiting])
        #expect(ended.steps.count == 2 && ended.steps.last?.isRunning == false)
    }

    @Test func aTurnsEndReplacesItsStart() {
        let history = TimelineHistory(lines: [
            turn(0, nil, prompt: "Add a form"),
            step("a", "Edit", from: 5, to: 6),
            // Hooks moved the start back after the turn began.
            turn(-3, 60, prompt: "Add a form"),
            turn(100, nil, prompt: "Now the tests"),
        ], inTurn: [current(100)])
        #expect(history.turns.count == 2)
        #expect(history.turns[0].startedAt == at(-3) && history.turns[0].endedAt == at(60))
        #expect(history.turns[0].prompt == "Add a form")
        #expect(history.turns[1].endedAt == nil && history.turns[1].end(now: at(130)) == at(130))
        #expect(history.latestTurn?.prompt == "Now the tests")
        #expect(history.turn(in: "session:s1", at: at(30), now: at(130))?.prompt == "Add a form")
        #expect(history.turn(in: "session:s1", at: at(80), now: at(130)) == nil)
    }

    @Test func aTurnWhoseEndNeverCameEndsAtTheNext() {
        let history = TimelineHistory(lines: [turn(0, nil), turn(50, nil), turn(50, 80)])
        #expect(history.turns.map(\.startedAt) == [at(0), at(50)])
        #expect(history.turns.map(\.endedAt) == [at(50), at(80)])
    }

    @Test func aTurnLeftOpenInALaneNoLongerInOneEndsAtItsLastStep() {
        let lines = [turn(0, nil), step("a", "Read", from: 5, to: 8), step("b", "Edit", from: 9, to: 12)]
        // Mimamori quit before the end came, and the session is gone.
        #expect(TimelineHistory(lines: lines).turns.map(\.endedAt) == [at(12)])
        // Still in it.
        #expect(TimelineHistory(lines: lines, inTurn: [current(0)]).turns.map(\.endedAt) == [nil])
        // A call still open says so too.
        let open = AgentToolCall(id: "c", toolName: "Bash", summary: nil, filePath: nil, startedAt: at(20))
        let live = TimelineLiveCall(sessionID: "s1", agent: "claude", call: open, waiting: false)
        #expect(TimelineHistory(lines: lines, live: [live]).turns.map(\.endedAt) == [nil])
        // With no step, it ends where it began.
        #expect(TimelineHistory(lines: [turn(0, nil)]).turns.map(\.endedAt) == [at(0)])
    }

    @Test func aTurnUnderWayWithNoStartInTheLogShowsToo() throws {
        // The agent went on after its turn ended, as a stop hook makes it: no prompt came.
        let lines = [turn(0, 10, prompt: "Fix it"), step("a", "Read", from: 5, to: 8), step("b", "Bash", from: 12, to: 20)]
        let history = TimelineHistory(lines: lines, inTurn: [current(12, prompt: "Fix it\nand test it")])
        #expect(history.turns.map(\.startedAt) == [at(0), at(12)])
        #expect(history.turns.map(\.endedAt) == [at(10), nil])
        let turn = try #require(history.turn(in: "session:s1", at: at(15), now: at(30)))
        #expect(turn.startedAt == at(12) && turn.prompt == "Fix it")
        // Its end, once told, takes its place.
        let ended = TimelineHistory(lines: lines + [self.turn(12, 25, prompt: "Fix it")])
        #expect(ended.turns.map(\.id) == history.turns.map(\.id))
        #expect(ended.turns.last?.endedAt == at(25))
    }

    @Test func aTurnJoinedMidwayKeepsItsStartFromTheLog() {
        // Mimamori restarted, or Claude Code compacted, mid-turn: the status counts from the next step.
        let lines = [turn(0, nil, prompt: "Fix it"), step("a", "Read", from: 5, to: 8)]
        let history = TimelineHistory(lines: lines, inTurn: [current(50)])
        #expect(history.turns.map(\.startedAt) == [at(0)])
        #expect(history.turns.first?.endedAt == nil && history.turns.first?.prompt == "Fix it")
    }

    @Test func aTurnBeforeItsFirstStepHasALane() {
        let history = TimelineHistory(lines: [step("a", "Read", from: 5, to: 8)], inTurn: [current(20, session: "s2")])
        #expect(history.lanes.map(\.id) == ["session:s1", "session:s2"])
        #expect(history.turns.map(\.laneID) == ["session:s2"])
    }

    @Test func twoSessionsMayShareACallID() {
        let history = TimelineHistory(lines: [step("call_0", "Read", from: 10, to: 11),
                                              step("call_0", "Read", from: 20, to: 21, session: "s2")])
        #expect(history.steps.map(\.laneID) == ["session:s1", "session:s2"])
        #expect(Set(history.steps.map(\.id)).count == 2)
    }

    @Test func findsStepsAndTurnsAroundAMoment() {
        let history = TimelineHistory(lines: [
            turn(0, 40), step("a", "Read", from: 1, to: 10), step("b", "Edit", from: 5, to: 6), step("c", "Bash", from: 20, to: 30),
            turn(50, 90), step("d", "Edit", from: 55, to: 56),
        ])
        // Of two running at once, the one that started last.
        #expect(history.step(at: at(5.5), now: at(100))?.callID == "b")
        #expect(history.step(at: at(8), now: at(100))?.callID == "a")
        #expect(history.step(at: at(15), now: at(100)) == nil)
        #expect(history.step(before: at(20))?.callID == "b")
        #expect(history.step(after: at(20))?.callID == "d")
        #expect(history.step(after: at(55)) == nil)
        #expect(history.turn(after: at(0))?.startedAt == at(50))
        #expect(history.turn(before: at(50))?.startedAt == at(0))
        #expect(history.snap(at(19.5), within: 1) == at(20))
        #expect(history.snap(at(17), within: 1) == at(17))
    }

    @Test func countsTheKindsAndStatesInView() {
        let open = AgentToolCall(id: "o", toolName: "Bash", summary: nil, filePath: nil, startedAt: at(25))
        let history = TimelineHistory(lines: [
            step("a", "Edit", from: 1, to: 2), step("b", "Edit", from: 3, to: 4, outcome: .denied),
            step("c", "Read", from: 100, to: 101),
            turn(0, 30), turn(90, 120),
        ], live: [TimelineLiveCall(sessionID: "s1", agent: "claude", call: open, waiting: false)])
        let counts = history.counts(in: at(0)...at(50), now: at(60))
        #expect(counts[.kind(.edit)] == 2 && counts[.kind(.command)] == 1 && counts[.kind(.read)] == nil)
        #expect(counts[.failed] == 1 && counts[.running] == 1 && counts[.waiting] == nil)
        #expect(counts[.turn] == 1)
    }
}

@Suite("Timeline scale")
struct TimelineScaleTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    @Test func drawsABusyStretchToScale() {
        let scale = TimelineScale(start: at(0), end: at(100), busy: [at(0)...at(40), at(60)...at(100)], pointsPerSecond: 2)
        #expect(scale.folds.isEmpty)
        #expect(scale.totalWidth == 200)
        #expect(scale.x(for: at(50)) == 100)
        #expect(scale.date(at: 100) == at(50))
        #expect(scale.x(for: at(-10)) == 0 && scale.x(for: at(500)) == 200)
    }

    @Test func foldsALongQuiet() {
        let scale = TimelineScale(start: at(0), end: at(4_000), busy: [at(0)...at(100), at(3_000)...at(3_100)], pointsPerSecond: 1)
        let fold = try? #require(scale.folds.first)
        #expect(scale.folds.count == 2)
        #expect(fold?.start == at(100) && fold?.end == at(3_000))
        // 100 + break + 100, then the quiet after the last step folds too.
        #expect(scale.totalWidth == 100 + TimelineScale.foldWidth + 100 + TimelineScale.foldWidth)
        #expect(scale.x(for: at(3_000)) == 100 + TimelineScale.foldWidth)
        #expect(scale.x(for: at(3_050)) == 150 + TimelineScale.foldWidth)
        #expect(scale.date(at: 150 + TimelineScale.foldWidth) == at(3_050))
        // Across a break, time runs quickly.
        #expect(scale.date(at: 100 + TimelineScale.foldWidth / 2) == at(1_550))
    }

    @Test func aBreakYouOpenIsDrawnInFull() {
        let busy = [at(0)...at(100), at(3_000)...at(3_100)]
        let scale = TimelineScale(start: at(0), end: at(3_100), busy: busy, pointsPerSecond: 1, unfolded: [at(100)])
        #expect(scale.folds.isEmpty)
        #expect(scale.totalWidth == 3_100)
    }

    @Test func aShortQuietStays() {
        let scale = TimelineScale(start: at(0), end: at(700), busy: [at(0)...at(10), at(500)...at(700)], pointsPerSecond: 1)
        #expect(scale.folds.isEmpty && scale.totalWidth == 700)
    }

    /// The window's clock moves on once a second, so a step or snapshot can come in dated just
    /// after it. The scale ends at its end all the same.
    @Test func somethingAfterTheEndIsDrawnAtTheEnd() {
        let busy = [at(0)...at(100), at(1_800)...at(1_801), at(2_000)...at(2_000)]
        let scale = TimelineScale(start: at(0), end: at(1_000), busy: busy, pointsPerSecond: 1)
        #expect(scale.folds.count == 1)
        #expect(scale.totalWidth == 100 + TimelineScale.foldWidth)
        #expect(scale.x(for: at(1_800)) == scale.totalWidth)
    }
}

@Suite("Timeline playhead")
struct TimelinePlayheadTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func step(_ id: String, _ tool: String, from: TimeInterval, to: TimeInterval) -> StepLogLine {
        StepLogLine(step: StepRecord(worktree: "/w", sessionID: "s1", agent: "claude", agentID: nil, callID: id, tool: tool,
                                     summary: nil, path: nil, startedAt: at(from), finishedAt: at(to), outcome: .finished))
    }

    private func snapshot(_ name: String, at seconds: TimeInterval, step: String? = nil, start: Bool = false,
                          parent: String? = "head1") -> SnapshotRecord {
        SnapshotRecord(id: "refs/monitor/w/snapshots/\(name)", commitOID: "c-\(name)", treeOID: "t-\(name)", date: at(seconds),
                       isStart: start, stepID: step, parentOID: parent)
    }

    private var history: TimelineHistory {
        TimelineHistory(lines: [step("e1", "Edit", from: 10, to: 12), step("r1", "Read", from: 20, to: 21),
                                step("e2", "Edit", from: 30, to: 31)],
                        snapshots: [snapshot("s3", at: 31.6, step: "e2"), snapshot("s1", at: 5, start: true),
                                    snapshot("s2", at: 12.5, step: "e1")])
    }

    @Test func anEditShowsTheSnapshotTakenAfterIt() throws {
        // On the edit itself, before its snapshot was even taken.
        let files = try #require(history.files(at: at(11), now: at(100)))
        #expect(files.snapshot.id.hasSuffix("s2") && files.afterStep)
    }

    @Test func elsewhereTheLatestSnapshotBefore() throws {
        let between = try #require(history.files(at: at(20.5), now: at(100)))
        #expect(between.snapshot.id.hasSuffix("s2") && !between.afterStep)
        #expect(history.files(at: at(2), now: at(100)) == nil)
        #expect(history.snapshots.map(\.commitOID) == ["c-s1", "c-s2", "c-s3"])
    }

    @Test func aSnapshotGoesWithItsOwnSessionsStepWhenCallIDsRepeat() throws {
        let line = { (session: String, from: TimeInterval) in
            StepLogLine(step: StepRecord(worktree: "/w", sessionID: session, agent: "omp", agentID: nil, callID: "call_0",
                                         tool: "Edit", summary: nil, path: nil, startedAt: self.at(from),
                                         finishedAt: self.at(from + 2), outcome: .finished))
        }
        let history = TimelineHistory(lines: [line("s1", 10), line("s2", 50)],
                                      snapshots: [snapshot("one", at: 12.5, step: "call_0"), snapshot("two", at: 52.5, step: "call_0")])
        let first = try #require(history.files(at: at(11), now: at(100)))
        let second = try #require(history.files(at: at(51), now: at(100)))
        #expect(first.snapshot.id.hasSuffix("one") && first.afterStep)
        #expect(second.snapshot.id.hasSuffix("two") && second.afterStep)
        #expect(history.step(tiedTo: second.snapshot)?.laneID == "session:s2")
        #expect(history.step(tiedTo: first.snapshot)?.laneID == "session:s1")
    }

    @Test func whatChangedHereComparesWithTheSnapshotBefore() {
        let snapshots = history.snapshots
        #expect(history.comparison(for: snapshots[2], compare: .changedHere, branchPoint: nil) == TimelineComparison(from: "c-s2", to: "c-s3"))
        // The first is compared with HEAD when it was taken.
        #expect(history.comparison(for: snapshots[0], compare: .changedHere, branchPoint: nil) == TimelineComparison(from: "head1", to: "c-s1"))
    }

    @Test func upToHereComparesWithTheBaselineChosen() {
        let last = history.snapshots[2]
        #expect(history.comparison(for: last, compare: .upToHere(.uncommittedThen), branchPoint: nil).from == "head1")
        #expect(history.comparison(for: last, compare: .upToHere(.sinceStart), branchPoint: nil).from == "c-s1")
        #expect(history.comparison(for: last, compare: .upToHere(.sinceBranchPoint), branchPoint: "base").from == "base")
        #expect(history.comparison(for: last, compare: .upToHere(.sinceBranchPoint), branchPoint: nil).unavailableReason != nil)
        // A start marker set later can't be the baseline of an earlier snapshot.
        let later = TimelineHistory(lines: [], snapshots: [snapshot("a", at: 1), snapshot("b", at: 9, start: true)])
        let comparison = later.comparison(for: later.snapshots[0], compare: .upToHere(.sinceStart), branchPoint: nil)
        #expect(comparison.from == nil && comparison.unavailableReason != nil)
    }

    @Test func snapshotsCountAndKeepTheirMomentsUnfolded() {
        let history = history
        let counts = history.counts(in: at(0)...at(40), now: at(40))
        #expect(counts[.snapshot] == 2 && counts[.start] == 1)
        #expect(history.start == at(5))
        #expect(history.snap(at(12.4), within: 0.2) == at(12.5))
        #expect(history.snapshot(after: at(12.5))?.commitOID == "c-s3" && history.snapshot(before: at(12.5))?.commitOID == "c-s1")
        let alone = TimelineHistory(lines: [], snapshots: [snapshot("x", at: 0)])
        #expect(!alone.isEmpty && alone.busy(now: at(1)) == [at(0)...at(0)])
    }

    private func open(_ id: String, _ tool: String, from: TimeInterval, session: String = "s1", subagent: String? = nil) -> TimelineLiveCall {
        let call = AgentToolCall(id: id, toolName: tool, summary: nil, filePath: nil, startedAt: at(from), agentID: subagent)
        return TimelineLiveCall(sessionID: session, agent: "claude", call: call, waiting: false)
    }

    @Test func followingNowShowsTheStepRunningOrTheLast() {
        #expect(TimelineHistory(lines: []).followedStep == nil)
        // Nothing runs: the last one, though now is well past it.
        #expect(history.followedStep?.callID == "e2")
        // A quick read came and went while the build runs on.
        let building = TimelineHistory(lines: [step("r1", "Read", from: 20, to: 21)], live: [open("b1", "Bash", from: 10)])
        #expect(building.followedStep?.callID == "b1")
        // Another session's long build doesn't take turns with this one's quick steps.
        let two = TimelineHistory(lines: [step("r1", "Read", from: 20, to: 21)], live: [open("b1", "Bash", from: 10, session: "s2")])
        #expect(two.followedStep?.callID == "r1")
    }

    @Test func followingNowShowsASubagentsStepsRatherThanItsCall() {
        let call = open("t1", "Task", from: 5)
        #expect(TimelineHistory(lines: [], live: [call]).followedStep?.callID == "t1")
        #expect(TimelineHistory(lines: [step("r1", "Read", from: 20, to: 21)], live: [call]).followedStep?.callID == "r1")
        let running = open("g1", "Grep", from: 22, subagent: "a1")
        #expect(TimelineHistory(lines: [step("r1", "Read", from: 20, to: 21)], live: [call, running]).followedStep?.callID == "g1")
    }

    @Test func followingNowShowsTheLatestSnapshot() throws {
        let files = try #require(history.followedFiles)
        #expect(files.snapshot.id.hasSuffix("s3") && files.afterStep)
        // An edit still running has no snapshot yet; one taken later than the edit's own wins.
        let next = TimelineHistory(lines: [step("e1", "Edit", from: 10, to: 12)], live: [open("e2", "Edit", from: 20)],
                                   snapshots: [snapshot("s1", at: 12.5, step: "e1")])
        #expect(next.followedFiles?.snapshot.id.hasSuffix("s1") == true && next.followedFiles?.afterStep == false)
        let later = TimelineHistory(lines: [step("e1", "Edit", from: 10, to: 12)],
                                    snapshots: [snapshot("s1", at: 12.5, step: "e1"), snapshot("s2", at: 30)])
        #expect(later.followedFiles?.snapshot.id.hasSuffix("s2") == true && later.followedFiles?.afterStep == false)
        #expect(TimelineHistory(lines: []).followedFiles == nil)
    }

    @Test func aSnapshotsLatestEditIsItsOwnOrTheLastFinishedByThen() {
        let history = TimelineHistory(lines: [step("e1", "Edit", from: 10, to: 12), step("r1", "Read", from: 20, to: 21),
                                              step("e2", "Edit", from: 28, to: 31)],
                                      snapshots: [snapshot("s0", at: 5), snapshot("s1", at: 12.5, step: "e1"),
                                                  snapshot("s2", at: 30), snapshot("s3", at: 31.6, step: "e2")])
        #expect(history.snapshots.map { history.latestEdit(in: $0)?.callID } == [nil, "e1", "e1", "e2"])
    }

    @Test func baselinesFollowTheMainWindow() {
        #expect(TimelineBaseline(matching: .head) == .uncommittedThen)
        #expect(TimelineBaseline(matching: .start) == .sinceStart)
        #expect(TimelineBaseline(matching: .branchPoint) == .sinceBranchPoint)
    }
}

extension TimelineHistoryTests {
    @Test func joinedBusyStretchesFoldAsEveryStepWould() {
        // Steps a few seconds apart, then a long quiet, then more.
        var lines: [StepLogLine] = []
        var raw: [ClosedRange<Date>] = []
        for index in 0..<40 {
            let from = Double(index) * 7 + (index >= 20 ? 5_000 : 0)
            lines.append(step("s\(index)", "Read", from: from, to: from + 2))
            raw.append(at(from)...at(from + 2))
        }
        let history = TimelineHistory(lines: lines)
        #expect(history.busy(now: at(6_000)).count == 2)
        let joined = TimelineScale(start: at(0), end: at(6_000), busy: history.busy(now: at(6_000)), pointsPerSecond: 3)
        let everyStep = TimelineScale(start: at(0), end: at(6_000), busy: raw, pointsPerSecond: 3)
        #expect(joined.folds.map(\.start) == everyStep.folds.map(\.start))
        #expect(joined.totalWidth == everyStep.totalWidth)
        for seconds in stride(from: 0.0, through: 6_000, by: 37) {
            #expect(abs(joined.x(for: at(seconds)) - everyStep.x(for: at(seconds))) < 0.001)
        }
    }
}

extension TimelineHistoryTests {
    @Test func theStepAtAMomentIsTheLatestStartedThatCoversIt() {
        let open = AgentToolCall(id: "open", toolName: "Bash", summary: nil, filePath: nil, startedAt: at(0))
        let history = TimelineHistory(lines: [
            step("long", "Bash", from: 10, to: 40), step("short", "Read", from: 20, to: 22),
            step("late", "Edit", from: 100, to: 101),
        ], live: [TimelineLiveCall(sessionID: "s1", agent: "claude", call: open, waiting: false)])
        #expect(history.step(at: at(21), now: at(200))?.callID == "short")
        #expect(history.step(at: at(30), now: at(200))?.callID == "long")
        // Between finished steps, the call open since the start still covers it.
        #expect(history.step(at: at(60), now: at(200))?.callID == "open")
        #expect(history.step(at: at(100.5), now: at(200))?.callID == "late")
        let closed = TimelineHistory(lines: [step("a", "Read", from: 10, to: 12)])
        #expect(closed.step(at: at(50), now: at(60)) == nil && closed.step(at: at(5), now: at(60)) == nil)
    }
}
