import Foundation
import Testing
@testable import MimamoriCore

@Suite("The companion's Live Activity state")
struct AgentsActivityStateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func agent(_ state: AgentWidgetSnapshot.State, path: String = "/repo/main", task: String? = "Add a cart",
                       steps: [AgentWidgetSnapshot.Step] = [], status: String = "working · Edit",
                       since: TimeInterval = 0) -> AgentWidgetSnapshot.Agent {
        .init(worktreePath: path, repository: "shop", worktree: (path as NSString).lastPathComponent, agent: "Claude Code",
              state: state, status: status, since: now.addingTimeInterval(since), task: task, steps: steps)
    }

    @Test func countsEveryAgentButShowsTheFirstFewLeavingEndedOnesOut() {
        let snapshot = AgentWidgetSnapshot(writtenAt: now, agents: [
            agent(.needsYou, path: "/repo/a"), agent(.working, path: "/repo/b"), agent(.running, path: "/repo/c"),
            agent(.ended, path: "/repo/d"), agent(.ready, path: "/repo/e"),
        ])
        let state = AgentsActivityState(snapshot: snapshot, connected: true)
        #expect(state.agents.map(\.worktree) == ["a", "b", "c"])
        #expect(state.needingYou == 1)
        #expect(state.working == 2)
        #expect(state.total == 4)
        #expect(state.featured?.worktree == "a")
        #expect(state.summary == "1 needs you · 2 working")
    }

    /// The agent that changed state last goes on top, even from past the rows shown; the rest keep
    /// the Mac's order.
    @Test func featuresTheAgentThatChangedLast() {
        let agents = [
            agent(.working, path: "/repo/a", since: -600), agent(.working, path: "/repo/b", since: -300),
            agent(.ready, path: "/repo/c", since: -900), agent(.ready, path: "/repo/d", since: -5),
        ]
        var changes = AgentStateChanges()
        changes.note(agents)
        let state = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: agents), connected: true,
                                        changedAt: changes.changedAt)
        #expect(state.featured?.worktree == "d")
        #expect(state.agents.map(\.worktree) == ["d", "a", "b"])
        #expect(state.total == 4)
    }

    /// The Mac's `since` moves on with each tool call; only a change of state moves an agent up, so
    /// two working agents don't swap places with every step.
    @Test func onlyAChangeOfStateMovesAnAgentUp() {
        var changes = AgentStateChanges()
        changes.note([agent(.working, path: "/repo/a", since: -600), agent(.working, path: "/repo/b", since: -300)])
        #expect(changes.changedAt["/repo/b"] == now.addingTimeInterval(-300))

        // a's next tool call: still working, so it keeps its time and b stays on top.
        changes.note([agent(.working, path: "/repo/a", since: -1), agent(.working, path: "/repo/b", since: -300)])
        #expect(changes.changedAt["/repo/a"] == now.addingTimeInterval(-600))
        let stepped = AgentsActivityState(
            snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [agent(.working, path: "/repo/a"), agent(.working, path: "/repo/b")]),
            connected: true, changedAt: changes.changedAt)
        #expect(stepped.featured?.worktree == "b")

        // a finishes its turn: that's a change, and it goes on top.
        let finished = [agent(.ready, path: "/repo/a", since: 0), agent(.working, path: "/repo/b", since: -2)]
        changes.note(finished)
        let state = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: finished), connected: true,
                                        changedAt: changes.changedAt)
        #expect(state.featured?.worktree == "a")

        // Gone from the snapshot, it's forgotten.
        changes.note([agent(.working, path: "/repo/b", since: -2)])
        #expect(changes.changedAt.keys.sorted() == ["/repo/b"])
    }

    /// While an agent needs you, it stays on top however recently another changed.
    @Test func whoNeedsYouStaysOnTop() {
        let agents = [
            agent(.needsYou, path: "/repo/a", since: -600), agent(.needsYou, path: "/repo/b", since: -60),
            agent(.working, path: "/repo/c", since: -5),
        ]
        var changes = AgentStateChanges()
        changes.note(agents)
        let state = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: agents), connected: true,
                                        changedAt: changes.changedAt)
        #expect(state.agents.map(\.worktree) == ["a", "b", "c"])
    }

    /// Changed at the same moment, or not known at all, the Mac's first stays first.
    @Test func tiesAndUnknownAgentsKeepTheMacsOrder() {
        let agents = [agent(.working, path: "/repo/a"), agent(.working, path: "/repo/b", since: 60)]
        let snapshot = AgentWidgetSnapshot(writtenAt: now, agents: agents)
        #expect(AgentsActivityState(snapshot: snapshot, connected: true).featured?.worktree == "a")
        let tied = ["/repo/a": now, "/repo/b": now]
        #expect(AgentsActivityState(snapshot: snapshot, connected: true, changedAt: tied).featured?.worktree == "a")
    }

    /// Who needs you goes out at once; a step moving on waits for the next routine update.
    @Test func onlyChangesInWhoNeedsYouOrWhatAgentsDoAreUrgent() {
        let working = agent(.working, path: "/repo/a", steps: [.init(tool: "Edit", target: "Cart.swift", running: true)])
        let base = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [working]), connected: true)
        #expect(base.isUrgent(comparedTo: nil))
        #expect(!base.isUrgent(comparedTo: base))

        // The next step, a new status line and a later start: routine.
        var stepped = working
        stepped.steps = [.init(tool: "Bash", target: "swift test", running: true)]
        stepped.status = "working · Bash"
        stepped.since = now.addingTimeInterval(30)
        let next = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [stepped]), connected: true)
        #expect(!next.isUrgent(comparedTo: base))

        // It needs you, finishes its turn, another agent appears, or the phone loses touch: urgent.
        let needs = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [agent(.needsYou, path: "/repo/a")]),
                                        connected: true)
        #expect(needs.isUrgent(comparedTo: base))
        let ready = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [agent(.ready, path: "/repo/a")]),
                                        connected: true)
        #expect(ready.isUrgent(comparedTo: base))
        let two = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [working, agent(.working, path: "/repo/b")]),
                                      connected: true)
        #expect(two.isUrgent(comparedTo: base))
        let lost = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [working]), connected: false)
        #expect(lost.isUrgent(comparedTo: base))

        // A branch switched, say from a detached HEAD: urgent too, or "detached" would linger.
        var renamed = working
        renamed.worktree = "add-cart"
        let switched = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [renamed]), connected: true)
        #expect(switched.isUrgent(comparedTo: base))
    }

    @Test func summarySaysHowManyWhenNoneNeedYouOrWork() {
        #expect(AgentsActivityState(snapshot: nil, connected: true).summary == "No agents at work")
        let ready = AgentWidgetSnapshot(writtenAt: now, agents: [agent(.ready, path: "/repo/a"), agent(.ready, path: "/repo/b")])
        #expect(AgentsActivityState(snapshot: ready, connected: true).summary == "2 agents")
        let one = AgentWidgetSnapshot(writtenAt: now, agents: [agent(.ready)])
        #expect(AgentsActivityState(snapshot: one, connected: false).summary == "1 agent")
    }

    @Test func rowsKeepTheLatestStepAndOneShortLineOfTask() throws {
        var full = agent(.needsYou, task: "Tidy the cart\nand then the checkout",
                         steps: [.init(tool: "Edit", target: "Cart.swift", running: true), .init(tool: "Bash", target: "swift test")])
        full.card = .init(reportsSteps: true, turnUnderway: true, turnStartedAt: now, callsThisTurn: 2)
        full.permissionRequest = .init(id: "r1", tool: "Bash", detail: "rm -rf build", since: now)
        let state = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [full]), connected: true)
        let shown = try #require(state.featured)
        #expect(shown.task == "Tidy the cart")
        #expect(shown.steps == [.init(tool: "Edit", target: "Cart.swift", running: true)])
        #expect(shown.card == nil)
        #expect(shown.permissionRequest == nil)

        let long = String(repeating: "x", count: 300)
        let cut = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: [agent(.working, task: long)]),
                                      connected: true)
        #expect(cut.featured?.task?.count == 80)
        #expect(cut.featured?.task?.hasSuffix("…") == true)
    }

    @Test func staysWithinTheBudgetHoweverLongThePaths() {
        let deep = "/" + Array(repeating: String(repeating: "folder", count: 20), count: 12).joined(separator: "/")
        let agents = (0..<3).map { index in
            agent(.working, path: "\(deep)/\(index)", task: String(repeating: "t", count: 200),
                  steps: [.init(tool: "Edit", target: deep)])
        }
        let state = AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: agents), connected: true)
        #expect(state.encodedSize <= AgentsActivityState.byteBudget)
        #expect(state.total == 3)
        #expect(state.working == 3)
    }

    @Test func roundTripsAsActivityKitStoresIt() throws {
        let snapshot = AgentWidgetSnapshot(writtenAt: now, agents: [agent(.working, steps: [.init(tool: "Edit", target: "a.swift")])])
        let state = AgentsActivityState(snapshot: snapshot, connected: false)
        let decoded = try JSONDecoder().decode(AgentsActivityState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
    }
}
