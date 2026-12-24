import Foundation

/// What the Timeline window's file list compares the playhead's snapshot with.
public enum TimelineCompare: Hashable, Sendable {
    /// The snapshot before it: what changed at this point.
    case changedHere
    /// A baseline: everything changed up to this point.
    case upToHere(TimelineBaseline)
}

/// The baselines "All changes up to here" offers, each as it stood when the snapshot was taken.
public enum TimelineBaseline: String, Hashable, Sendable, CaseIterable, Identifiable {
    /// The snapshot's parent, HEAD then.
    case uncommittedThen
    /// The start marker.
    case sinceStart
    /// Where HEAD then left the default branch.
    case sinceBranchPoint

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .uncommittedThen: "Uncommitted Then"
        case .sinceStart: "Since Start"
        case .sinceBranchPoint: "Since Branch Point"
        }
    }

    /// The one matching the main window's baseline, to start on.
    public init(matching baseline: Baseline) {
        switch baseline {
        case .head, .snapshot: self = .uncommittedThen
        case .start: self = .sinceStart
        case .branchPoint: self = .sinceBranchPoint
        }
    }
}

/// The snapshot whose files go with a moment on the Timeline.
public struct TimelineFiles: Hashable, Sendable {
    public var snapshot: SnapshotRecord
    /// Taken after the edit at the playhead, rather than simply the latest before it.
    public var afterStep: Bool
}

/// Two revisions to diff, or why they can't be.
public struct TimelineComparison: Hashable, Sendable {
    public var from: String?
    public var to: String
    public var unavailableReason: String?

    public init(from: String?, to: String, unavailableReason: String? = nil) {
        self.from = from
        self.to = to
        self.unavailableReason = unavailableReason
    }
}

extension TimelineHistory {
    /// The snapshot for the playhead: on an edit step, the one taken after it; otherwise the
    /// latest at or before it. Nil before the oldest kept snapshot.
    public func files(at date: Date, now: Date) -> TimelineFiles? {
        if let step = step(at: date, now: now), step.category == .edit, let own = snapshot(after: step) {
            return TimelineFiles(snapshot: own, afterStep: true)
        }
        guard let latest = snapshots.last(where: { $0.date <= date }) else { return nil }
        return TimelineFiles(snapshot: latest, afterStep: false)
    }

    /// The step to show while following now, which mostly falls between steps: the one running in
    /// the lane that took a step last, or that last step. A subagent's call is running all the
    /// while its subagent works, so it doesn't take the place of the subagent's own steps.
    public var followedStep: TimelineStep? {
        guard let latest = steps.last else { return nil }
        return runningSteps.last { $0.laneID == latest.laneID && $0.category != .subagent } ?? latest
    }

    /// The snapshot to show while following now: the latest, whichever step is running.
    public var followedFiles: TimelineFiles? {
        guard let latest = snapshots.last else { return nil }
        let own = followedStep.flatMap { $0.category == .edit ? snapshot(after: $0) : nil }
        return TimelineFiles(snapshot: latest, afterStep: own?.id == latest.id)
    }

    /// The latest edit `snapshot` holds: the one it was taken after, or the last finished by then.
    public func latestEdit(in snapshot: SnapshotRecord) -> TimelineStep? {
        if let tied = step(tiedTo: snapshot) { return tied }
        return steps.last { step in
            step.category == .edit && step.finishedAt.map { $0 <= snapshot.date } ?? false
        }
    }

    /// The snapshot taken after `step`, if one was: the first naming its call since it began, as
    /// another session's step may share its call id.
    public func snapshot(after step: TimelineStep) -> SnapshotRecord? {
        snapshots.first { $0.stepID == step.callID && $0.date >= step.startedAt }
    }

    /// The step `snapshot` was taken after, if it was: the latest naming its call to start before it.
    public func step(tiedTo snapshot: SnapshotRecord) -> TimelineStep? {
        guard let callID = snapshot.stepID else { return nil }
        return steps.last { $0.callID == callID && $0.startedAt <= snapshot.date }
    }

    public func snapshot(before date: Date) -> SnapshotRecord? {
        snapshots.last { $0.date < date.addingTimeInterval(-0.001) }
    }

    public func snapshot(after date: Date) -> SnapshotRecord? {
        snapshots.first { $0.date > date.addingTimeInterval(0.001) }
    }

    /// What `compare` diffs for `snapshot`. `branchPoint` is where HEAD then left the default
    /// branch, which only git can say.
    public func comparison(for snapshot: SnapshotRecord, compare: TimelineCompare, branchPoint: String?) -> TimelineComparison {
        let to = snapshot.commitOID
        switch compare {
        case .changedHere:
            // The first snapshot kept is compared with HEAD when it was taken.
            let earlier = snapshots.last { $0.date < snapshot.date && $0.commitOID != to }
            if let earlier { return TimelineComparison(from: earlier.commitOID, to: to) }
            if let parent = snapshot.parentOID { return TimelineComparison(from: parent, to: to) }
            return TimelineComparison(from: nil, to: to, unavailableReason: "No snapshot or commit before this one to compare it with.")
        case .upToHere(.uncommittedThen):
            guard let parent = snapshot.parentOID else {
                return TimelineComparison(from: nil, to: to, unavailableReason: "The repository had no commits when this snapshot was taken.")
            }
            return TimelineComparison(from: parent, to: to)
        case .upToHere(.sinceStart):
            guard let start = snapshots.last(where: \.isStart) else {
                return TimelineComparison(from: nil, to: to, unavailableReason: "No start marker. Use Mark Start when you launch the agent.")
            }
            guard start.date <= snapshot.date else {
                return TimelineComparison(from: nil, to: to, unavailableReason: "The start marker was set after this snapshot.")
            }
            return TimelineComparison(from: start.commitOID, to: to)
        case .upToHere(.sinceBranchPoint):
            guard let branchPoint else {
                return TimelineComparison(from: nil, to: to, unavailableReason: "No branch point with the default branch was found.")
            }
            return TimelineComparison(from: branchPoint, to: to)
        }
    }
}
