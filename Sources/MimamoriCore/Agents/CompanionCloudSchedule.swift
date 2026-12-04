import Foundation

/// When the Mac writes a phone's iCloud records (`CompanionCloud`), worked out apart from CloudKit
/// so it can be tested: the status as soon as who needs you changes, alerts as the phone would
/// post them on the network, and the snapshot at most once a minute, only when something shown
/// changed. A busy afternoon is then a handful of small writes, not one per step.
public struct CompanionCloudSchedule: Sendable {
    public typealias Agent = AgentWidgetSnapshot.Agent

    public static let snapshotInterval: TimeInterval = 60

    public struct Writes: Sendable, Equatable {
        /// The status to write now: the agents that need you or collide. Nil when it's as written.
        public var status: [Agent]?
        /// The notifications to post, newest last.
        public var alerts: [CompanionAlerts.Alert] = []
        /// When the snapshot is due; nil when the one written is current.
        public var snapshotAt: Date?
    }

    private var statusWritten: [Agent]?
    private var alertsBaseline: [Agent]?
    private var snapshotWritten: [Agent]?
    private var snapshotWrittenAt = Date.distantPast

    public init() {}

    /// What to write now that the agents are `agents`.
    public mutating func update(_ agents: [Agent], now: Date) -> Writes {
        var writes = Writes()
        let urgent = agents.filter(Self.isUrgent)
        if urgent != statusWritten {
            writes.status = urgent
            statusWritten = urgent
        }
        // Quiet alerts only add or drop Allow and Deny on one already shown; the status carries that.
        writes.alerts = CompanionAlerts.changes(from: alertsBaseline, to: agents).post.filter { !$0.quiet }
        alertsBaseline = agents
        if agents != snapshotWritten {
            writes.snapshotAt = max(now, snapshotWrittenAt + Self.snapshotInterval)
        }
        return writes
    }

    /// The snapshot of `agents` was written at `date`.
    public mutating func wroteSnapshot(_ agents: [Agent], at date: Date) {
        snapshotWritten = agents
        snapshotWrittenAt = date
    }

    /// A write failed: the next update writes the status and snapshot again. Alerts aren't
    /// repeated, since the phone would announce them twice.
    public mutating func forgetWrites() {
        statusWritten = nil
        snapshotWritten = nil
    }

    /// Worth a phone's attention away from home: an agent waiting on you, one with a request to
    /// answer, or two agents colliding.
    public static func isUrgent(_ agent: Agent) -> Bool {
        agent.state == .needsYou || agent.collision != nil || agent.permissionRequest != nil
    }
}
