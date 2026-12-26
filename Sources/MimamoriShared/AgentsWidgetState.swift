import Foundation

/// What the iPhone's Home Screen widgets show: a few agents, and how far they can be trusted. iOS
/// redraws a widget when it likes, a few dozen times a day, so what's drawn is often old: the state
/// says when it was so, and until when timers may tick on it as if it still were.
///
/// The app writes it to the App Group container it shares with its widget extension.
public struct AgentsWidgetState: Codable, Sendable, Hashable {
    /// The widget's kind, for asking WidgetKit to redraw it.
    public static let kind = "CompanionAgents"
    static let fileName = "widget.json"
    /// How long timers tick on what the phone last heard once nothing keeps it current.
    public static let grace: TimeInterval = 5 * 60
    /// How often it's written again, unchanged, while the app stays connected in the background,
    /// and how long each writing lasts, a little longer.
    public static let heartbeat: TimeInterval = 15 * 60
    public static let staysCurrentFor: TimeInterval = 20 * 60

    /// The Mac the agents are on; nil when none is paired.
    public var macName: String?
    /// The agents, as the Live Activity shows them; nil until the Mac has sent some.
    public var agents: AgentsActivityState?
    /// When the agents were known to be so.
    public var asOf: Date?
    /// Until when they're shown as current.
    public var currentUntil: Date?
    /// When the app wrote this, which also tells one writing from another.
    public var writtenAt: Date

    public init(macName: String? = nil, agents: AgentsActivityState? = nil, asOf: Date? = nil,
                currentUntil: Date? = nil, writtenAt: Date = Date()) {
        self.macName = macName
        self.agents = agents
        self.asOf = asOf
        self.currentUntil = currentUntil
        self.writtenAt = writtenAt
    }

    public func isCurrent(at now: Date) -> Bool {
        guard agents != nil, let currentUntil else { return false }
        return now < currentUntil
    }

    /// When to draw it: now, when it stops being current, and at the next midnight, from when "as
    /// of 3:40 PM" needs its day. WidgetKit draws these by itself, without the app.
    public func drawDates(from now: Date, calendar: Calendar = .current) -> [Date] {
        var dates = [now]
        if let currentUntil, agents != nil, currentUntil > now { dates.append(currentUntil) }
        if let asOf, calendar.isDate(asOf, inSameDayAs: now),
           let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            dates.append(midnight)
        }
        return dates.sorted()
    }

    // MARK: From the Mac's snapshots

    /// `agents` as a widget can show them: without steps, which move on too often to redraw for.
    /// A working agent's time is its turn's: the Mac's `since` starts again with each tool call, so
    /// a widget drawn once would count from a call long over.
    static func shown(_ agents: [AgentWidgetSnapshot.Agent]) -> [AgentWidgetSnapshot.Agent] {
        agents.map { agent in
            var shown = agent
            shown.steps = []
            if agent.state == .working {
                shown.since = agent.card?.turnStartedAt ?? agent.since
                // "working · Edit": the tool changes with each step.
                shown.status = agent.status.components(separatedBy: " · ").first ?? agent.status
            }
            return shown
        }
    }

    /// `snapshot`'s agents as the widget shows them; `changedAt` as for the Live Activity.
    public static func agents(in snapshot: AgentWidgetSnapshot, changedAt: [String: Date] = [:]) -> AgentsActivityState {
        var snapshot = snapshot
        snapshot.agents = shown(snapshot.agents)
        return AgentsActivityState(snapshot: snapshot, connected: true, changedAt: changedAt)
    }

    // MARK: The shared container

    /// The App Group the app and its widget extension share, from the bundle's Info.plist: it
    /// follows the app's bundle ID, so a build with IDs of its own gets a group of its own.
    public static func container(of bundle: Bundle = .main) -> URL? {
        guard let group = bundle.object(forInfoDictionaryKey: "MimamoriAppGroup") as? String, !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    public static func load(from container: URL?) -> AgentsWidgetState? {
        guard let container, let data = try? Data(contentsOf: container.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(AgentsWidgetState.self, from: data)
    }

    public func write(to container: URL) throws {
        try JSONEncoder().encode(self).write(to: container.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

/// When iOS drew the widgets, noted by the widget extension, for the app's background log to say
/// whether iOS redraws them when asked.
public struct AgentsWidgetDraws: Codable, Sendable, Equatable {
    public struct Draw: Codable, Sendable, Equatable {
        /// The writing it drew.
        public var writtenAt: Date
        public var at: Date

        public init(writtenAt: Date, at: Date) {
            self.writtenAt = writtenAt
            self.at = at
        }
    }

    static let fileName = "widget-draws.json"
    static let limit = 200

    /// Oldest first.
    public private(set) var draws: [Draw] = []

    public init() {}

    public mutating func add(_ draw: Draw) {
        draws.append(draw)
        if draws.count > Self.limit { draws.removeFirst(draws.count - Self.limit) }
    }

    public static func load(from container: URL?) -> AgentsWidgetDraws {
        guard let container, let data = try? Data(contentsOf: container.appendingPathComponent(fileName)) else { return .init() }
        return (try? JSONDecoder().decode(AgentsWidgetDraws.self, from: data)) ?? .init()
    }

    public func write(to container: URL) throws {
        try JSONEncoder().encode(self).write(to: container.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// "asked iOS to redraw the widget 12 times; it drew 10 of them, 3 s after on the median and
    /// 4 min at most". A request is met by the first draw of what it wrote, or of something
    /// written later. Nil when nothing was asked.
    public func summary(of requests: [Date]) -> String? {
        guard !requests.isEmpty else { return nil }
        let asked = "asked iOS to redraw the widget \(requests.count == 1 ? "once" : "\(requests.count) times")"
        let waits: [TimeInterval] = requests.compactMap { request in
            draws.first { $0.writtenAt >= request }.map { max(0, $0.at.timeIntervalSince(request)) }
        }.sorted()
        guard let longest = waits.last else { return "\(asked); it hasn't yet" }
        let median = Self.wait(waits[waits.count / 2])
        guard requests.count > 1 else { return "\(asked); it did, \(median) after" }
        let met = waits.count == requests.count ? "it caught up with all of them" : "it caught up with \(waits.count) of them"
        return "\(asked); \(met), \(median) after on the median and \(Self.wait(longest)) at most"
    }

    private static func wait(_ seconds: TimeInterval) -> String {
        seconds < 90 ? "\(Int(seconds.rounded())) s" : "\(Int((seconds / 60).rounded())) min"
    }
}
