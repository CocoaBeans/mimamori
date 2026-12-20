import Foundation

/// When to take the snapshot that follows an agent's edit: half a second after the last edit, so a
/// burst of edits (MultiEdit, several in parallel) makes one, but never more than two seconds after
/// the first, so a long burst still gets one. The snapshot names the last edit of its burst.
public struct EditSnapshotSchedule: Sendable, Equatable {
    public static let settle: TimeInterval = 0.5
    public static let maxWait: TimeInterval = 2

    public struct Burst: Sendable, Equatable {
        /// The last edit's call id: the snapshot holds what it left.
        public var stepID: String
        /// When the burst's first edit started: a snapshot taken since may already hold its work.
        public var startedAt: Date
        var firstFinishedAt: Date
    }

    public private(set) var burst: Burst?

    public init() {}

    /// A snapshot is due soon: the timer's own snapshots wait, so this one gets the change.
    public var isPending: Bool { burst != nil }

    /// An edit (`stepID`, which started at `startedAt`) finished at `now`. Returns how long to
    /// wait before taking the snapshot.
    public mutating func editFinished(stepID: String, startedAt: Date, at now: Date) -> TimeInterval {
        if var current = burst {
            current.stepID = stepID
            current.startedAt = min(current.startedAt, startedAt)
            burst = current
        } else {
            burst = Burst(stepID: stepID, startedAt: startedAt, firstFinishedAt: now)
        }
        let deadline = burst!.firstFinishedAt.addingTimeInterval(Self.maxWait)
        return max(0, min(Self.settle, deadline.timeIntervalSince(now)))
    }

    /// The snapshot is being taken: the burst it is for, and the schedule starts afresh.
    public mutating func take() -> Burst? {
        defer { burst = nil }
        return burst
    }
}
