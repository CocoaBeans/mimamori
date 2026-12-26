import Foundation
import Testing
@testable import MimamoriShared

@Suite("The iPhone's widgets")
struct AgentsWidgetStateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func agent(_ name: String, _ state: AgentWidgetSnapshot.State, status: String = "working · Edit", since: Date,
                       turn: Date? = nil) -> AgentWidgetSnapshot.Agent {
        .init(worktreePath: "/\(name)", repository: "backend", worktree: name, agent: "Codex", state: state, status: status,
              since: since, steps: [.init(tool: "Edit", target: "A.swift")],
              card: .init(reportsSteps: true, turnUnderway: true, turnStartedAt: turn))
    }

    private func shown(_ agents: AgentWidgetSnapshot.Agent...) -> AgentsActivityState {
        AgentsWidgetState.agents(in: AgentWidgetSnapshot(writtenAt: now, agents: agents))
    }

    @Test func aStepMovingOnChangesNothingTheWidgetShows() {
        let turn = now.addingTimeInterval(-600)
        let before = shown(agent("main", .working, status: "working · Edit", since: now.addingTimeInterval(-9), turn: turn))
        let after = shown(agent("main", .working, status: "working · Bash", since: now, turn: turn))
        #expect(before == after)
        #expect(before.featured?.since == turn)
        #expect(before.featured?.status == "working")
    }

    @Test func anAgentThatNeedsYouKeepsItsOwnTimeAndStatus() {
        let since = now.addingTimeInterval(-60)
        let waiting = shown(agent("main", .needsYou, status: "needs permission · Bash", since: since, turn: now.addingTimeInterval(-600)))
        #expect(waiting.featured?.since == since)
        #expect(waiting.featured?.status == "needs permission · Bash")
    }

    @Test func aWorkingAgentWithoutATurnKeepsTheMacsTime() {
        let since = now.addingTimeInterval(-60)
        #expect(shown(agent("main", .working, since: since)).featured?.since == since)
    }

    @Test func isCurrentOnlyUntilItSays() {
        let state = AgentsWidgetState(macName: "Mac", agents: AgentsActivityState(), asOf: now, currentUntil: now.addingTimeInterval(300))
        #expect(state.isCurrent(at: now.addingTimeInterval(299)))
        #expect(!state.isCurrent(at: now.addingTimeInterval(300)))
        #expect(!AgentsWidgetState(macName: "Mac").isCurrent(at: now))
    }

    @Test func isDrawnAgainWhenItStopsBeingCurrentAndAtMidnight() throws {
        let until = now.addingTimeInterval(300)
        let state = AgentsWidgetState(macName: "Mac", agents: AgentsActivityState(), asOf: now, currentUntil: until)
        let midnight = try #require(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)))
        #expect(state.drawDates(from: now, calendar: calendar) == [now, until, midnight])
        // Already old, and from another day: nothing changes by itself any more.
        let later = now.addingTimeInterval(2 * 86_400)
        #expect(state.drawDates(from: later, calendar: calendar) == [later])
        #expect(AgentsWidgetState().drawDates(from: now, calendar: calendar) == [now])
    }

    @Test func survivesTheTripThroughTheSharedContainer() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("widget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(AgentsWidgetState.load(from: folder) == nil)
        let state = AgentsWidgetState(macName: "Mac", agents: shown(agent("main", .working, since: now)), asOf: now,
                                      currentUntil: now.addingTimeInterval(300), writtenAt: now)
        try state.write(to: folder)
        #expect(AgentsWidgetState.load(from: folder) == state)
        #expect(AgentsWidgetState.load(from: nil) == nil)
    }

    @Test func saysHowRedrawsWent() {
        var draws = AgentsWidgetDraws()
        #expect(draws.summary(of: []) == nil)
        #expect(draws.summary(of: [now]) == "asked iOS to redraw the widget once; it hasn't yet")
        let second = now.addingTimeInterval(100), third = now.addingTimeInterval(1000)
        // The first was overtaken by the second, which one draw then showed.
        draws.add(.init(writtenAt: second, at: second.addingTimeInterval(20)))
        #expect(draws.summary(of: [second]) == "asked iOS to redraw the widget once; it did, 20 s after")
        #expect(draws.summary(of: [now, second, third])
            == "asked iOS to redraw the widget 3 times; it caught up with 2 of them, 2 min after on the median and 2 min at most")
    }

    @Test func keepsOnlyTheLatestDraws() {
        var draws = AgentsWidgetDraws()
        for index in 0..<(AgentsWidgetDraws.limit + 5) {
            draws.add(.init(writtenAt: now, at: now.addingTimeInterval(Double(index))))
        }
        #expect(draws.draws.count == AgentsWidgetDraws.limit)
        #expect(draws.draws.first?.at == now.addingTimeInterval(5))
    }
}
