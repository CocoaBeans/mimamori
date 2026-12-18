import Foundation

/// What the iPhone companion's Live Activity shows: a few agents, cut down to fit an
/// update, and how many need you and are working. ActivityKit refuses an update over 4 KB, and
/// the Lock Screen has room for a few rows, so it carries no cards or permission requests.
public struct AgentsActivityState: Codable, Sendable, Hashable {
    /// ActivityKit's limit is 4 KB; this leaves room for how it wraps the state.
    public static let byteBudget = 3 * 1024
    /// The rows the Lock Screen has room for.
    public static let rows = 3
    static let textLength = 80

    /// The agents not ended, as `featuringLatest` orders them; at most `rows`.
    public var agents: [AgentWidgetSnapshot.Agent]
    public var needingYou: Int
    /// Working, or busy as seen from its process.
    public var working: Int
    /// Every agent not ended, shown or not.
    public var total: Int
    /// False once the phone has lost touch with the Mac: what's shown is the last it heard.
    public var connected: Bool

    public init(agents: [AgentWidgetSnapshot.Agent] = [], needingYou: Int = 0, working: Int = 0, total: Int = 0,
                connected: Bool = true) {
        self.agents = agents
        self.needingYou = needingYou
        self.working = working
        self.total = total
        self.connected = connected
    }

    /// `changedAt` says when each agent, by id, last changed state (`AgentStateChanges`); the one
    /// that changed last goes on top.
    public init(snapshot: AgentWidgetSnapshot?, connected: Bool, changedAt: [String: Date] = [:]) {
        let live = (snapshot?.agents ?? []).filter { $0.state != .ended }
        let shown = Self.featuringLatest(live, changedAt: changedAt).prefix(Self.rows).map(Self.trimmed)
        self.init(agents: Array(shown),
                  needingYou: live.filter { $0.state == .needsYou }.count,
                  working: live.filter { $0.state == .working || $0.state == .running }.count,
                  total: live.count,
                  connected: connected)
        fit(budget: Self.byteBudget)
    }

    /// The agent the Dynamic Island and the top row show: one that needs you, else the one that
    /// changed state last.
    public var featured: AgentWidgetSnapshot.Agent? { agents.first }

    /// `agents` in the Mac's order, with the one that changed state last moved to the top, so the
    /// Lock Screen follows what just happened rather than the alphabet. While one needs you, the
    /// Mac's order stands: it puts whoever has waited longest on you first. The rest keep their
    /// places, so the rows change only when an agent's state does, which goes out at once anyway.
    /// Agents `changedAt` doesn't know, and ties, keep the Mac's order.
    static func featuringLatest(_ agents: [AgentWidgetSnapshot.Agent],
                                changedAt: [String: Date]) -> [AgentWidgetSnapshot.Agent] {
        func changed(_ index: Int) -> Date { changedAt[agents[index].id] ?? .distantPast }
        guard !agents.contains(where: { $0.state == .needsYou }),
              let latest = agents.indices.max(by: { changed($0) < changed($1) }) else { return agents }
        var ordered = agents
        ordered.insert(ordered.remove(at: latest), at: 0)
        return ordered
    }

    /// Whether going from `old` to this should reach the Lock Screen at once: who needs you, the
    /// connection, which agents are shown, or one of them changing state (working, ready, needs
    /// you) or name (a branch switched). A step or a task moving on can wait for the next routine update, as iOS limits how
    /// often an app may update a Live Activity; the timers count by themselves meanwhile.
    public func isUrgent(comparedTo old: AgentsActivityState?) -> Bool {
        guard let old else { return true }
        if connected != old.connected || needingYou != old.needingYou || working != old.working || total != old.total {
            return true
        }
        guard agents.map(\.id) == old.agents.map(\.id) else { return true }
        return zip(agents, old.agents).contains { $0.state != $1.state || $0.worktree != $1.worktree }
    }

    /// "1 needs you · 2 working", or how many agents there are; "No agents at work" with none.
    public var summary: String {
        var parts: [String] = []
        if needingYou > 0 { parts.append("\(needingYou) need\(needingYou == 1 ? "s" : "") you") }
        if working > 0 { parts.append("\(working) working") }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        switch total {
        case 0: return "No agents at work"
        case 1: return "1 agent"
        default: return "\(total) agents"
        }
    }

    /// The bytes an update carries, near enough: ActivityKit encodes the state as JSON too.
    public var encodedSize: Int {
        (try? JSONEncoder().encode(self).count) ?? .max
    }

    /// An agent as its row shows it: the latest step only, and its texts on one short line.
    static func trimmed(_ agent: AgentWidgetSnapshot.Agent) -> AgentWidgetSnapshot.Agent {
        var agent = agent
        agent.card = nil
        agent.permissionRequest = nil
        agent.task = agent.task.map(line).flatMap { $0.isEmpty ? nil : $0 }
        agent.status = line(agent.status)
        agent.collision = agent.collision.map(line)
        agent.steps = agent.steps.prefix(1).map { step in
            var step = step
            step.target = step.target.map(line)
            return step
        }
        return agent
    }

    /// The first line of `text`, cut to `textLength` characters.
    static func line(_ text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.count > textLength ? String(trimmed.prefix(textLength - 1)) + "…" : trimmed
    }

    /// Long paths and names can still go over `budget` bytes: drop tasks and steps, then rows from
    /// the end.
    public mutating func fit(budget: Int) {
        guard encodedSize > budget else { return }
        for index in agents.indices {
            agents[index].task = nil
            agents[index].steps = []
        }
        while encodedSize > budget, !agents.isEmpty {
            agents.removeLast()
        }
    }
}

/// When each agent last changed state, as the phone saw the Mac's snapshots: working, ready, needs
/// you. The Mac's `since` moves on with each tool call, as each is an activity of its own there,
/// so featuring by it would swap the Live Activity's top row every few seconds between two
/// working agents, each swap an urgent update iOS would soon stop taking.
public struct AgentStateChanges: Sendable, Hashable {
    private var states: [String: AgentWidgetSnapshot.State] = [:]
    /// By agent id, the agents in the last snapshot noted.
    public private(set) var changedAt: [String: Date] = [:]

    public init() {}

    /// Notes `agents`, the latest snapshot's. An agent seen for the first time, or in a new state,
    /// changed at its `since`, the Mac's time for entering that state; one still in the same state
    /// keeps the time it had. Agents gone from the snapshot are forgotten.
    public mutating func note(_ agents: [AgentWidgetSnapshot.Agent]) {
        var states: [String: AgentWidgetSnapshot.State] = [:]
        var changedAt: [String: Date] = [:]
        for agent in agents {
            states[agent.id] = agent.state
            let kept = self.states[agent.id] == agent.state ? self.changedAt[agent.id] : nil
            changedAt[agent.id] = kept ?? agent.since
        }
        self.states = states
        self.changedAt = changedAt
    }
}
