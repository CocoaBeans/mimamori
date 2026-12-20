import Foundation

/// Where each moment falls along the Timeline window's tracks, at a zoom. A stretch of more than
/// ten minutes with nothing in it folds into a narrow break, so a night's quiet doesn't squash a
/// day's work into slivers; one you unfold is drawn at full length.
public struct TimelineScale: Sendable, Equatable {
    public static let foldAfter: TimeInterval = 600
    public static let foldWidth: Double = 36

    /// A stretch of the tracks: drawn to scale, or folded into a break.
    public struct Segment: Sendable, Hashable {
        public var start: Date
        public var end: Date
        public var x: Double
        public var width: Double
        public var folded: Bool
    }

    public let start: Date
    public let end: Date
    public let pointsPerSecond: Double
    public private(set) var segments: [Segment] = []

    /// `busy`: when something was happening (steps; snapshots as single moments). `unfolded`: the
    /// starts of breaks you opened.
    public init(start: Date, end: Date, busy: [ClosedRange<Date>], pointsPerSecond: Double, unfolded: Set<Date> = []) {
        self.start = start
        self.end = max(end, start)
        self.pointsPerSecond = max(pointsPerSecond, 1e-9)
        // Kept between start and end at both ends: something can come in dated after the end,
        // which moves on only as the window's clock does.
        let spans = Self.merge(busy.map { range in
            let lower = min(max(range.lowerBound, start), self.end)
            return lower...min(max(range.upperBound, lower), self.end)
        })
        var x = 0.0
        var cursor = start
        func add(_ from: Date, _ to: Date, folded: Bool) {
            guard to > from else { return }
            let width = folded ? Self.foldWidth : to.timeIntervalSince(from) * self.pointsPerSecond
            segments.append(Segment(start: from, end: to, x: x, width: width, folded: folded))
            x += width
        }
        for span in spans + [self.end...self.end] {
            let gapEnd = span.lowerBound
            if gapEnd.timeIntervalSince(cursor) > Self.foldAfter, !unfolded.contains(cursor) {
                add(cursor, gapEnd, folded: true)
            } else {
                add(cursor, gapEnd, folded: false)
            }
            add(max(cursor, span.lowerBound), span.upperBound, folded: false)
            cursor = max(cursor, span.upperBound)
        }
    }

    /// Joins ranges that overlap, or that are no more than `gap` seconds apart.
    static func merge(_ ranges: [ClosedRange<Date>], within gap: TimeInterval = 0) -> [ClosedRange<Date>] {
        var merged: [ClosedRange<Date>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound.timeIntervalSince(last.upperBound) <= gap {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    public var totalWidth: Double { segments.last.map { $0.x + $0.width } ?? 0 }

    public var folds: [Segment] { segments.filter(\.folded) }

    /// The segment `date` falls in; the last for one at or past the end.
    private func segment(containing date: Date) -> Segment? {
        guard !segments.isEmpty else { return nil }
        var low = 0, high = segments.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if segments[mid].start <= date { low = mid } else { high = mid - 1 }
        }
        return segments[low]
    }

    public func x(for date: Date) -> Double {
        guard let segment = segment(containing: date) else { return 0 }
        if date <= start { return 0 }
        let length = segment.end.timeIntervalSince(segment.start)
        let share = length > 0 ? min(1, max(0, date.timeIntervalSince(segment.start) / length)) : 0
        return segment.x + share * segment.width
    }

    /// The moment at `x`; across a break, its time runs quickly from one side to the other.
    public func date(at x: Double) -> Date {
        guard !segments.isEmpty else { return start }
        if x <= 0 { return start }
        guard let segment = segments.last(where: { $0.x <= x }) else { return start }
        let share = segment.width > 0 ? min(1, (x - segment.x) / segment.width) : 0
        return segment.start.addingTimeInterval(share * segment.end.timeIntervalSince(segment.start))
    }
}

extension TimelineHistory {
    /// The step running at `date`; of several, the one that started last. Steps are in order of
    /// their start, so only those that began within the longest finished step's length are looked
    /// at, and then the few still running.
    public func step(at date: Date, now: Date) -> TimelineStep? {
        var low = 0, high = steps.count
        while low < high {
            let mid = (low + high) / 2
            if steps[mid].startedAt <= date { low = mid + 1 } else { high = mid }
        }
        let earliest = date.addingTimeInterval(-longestSettled)
        var index = low - 1
        while index >= 0, steps[index].startedAt >= earliest {
            if date <= steps[index].end(now: now) { return steps[index] }
            index -= 1
        }
        // A step still open may have begun before any finished one could reach.
        return runningSteps.last { $0.startedAt <= date && date <= $0.end(now: now) }
    }

    /// The last step that started before `date`.
    public func step(before date: Date) -> TimelineStep? {
        steps.last { $0.startedAt < date.addingTimeInterval(-0.001) }
    }

    /// The first step that starts after `date`.
    public func step(after date: Date) -> TimelineStep? {
        steps.first { $0.startedAt > date.addingTimeInterval(0.001) }
    }

    public func turn(before date: Date) -> TimelineTurn? {
        turns.last { $0.startedAt < date.addingTimeInterval(-0.001) }
    }

    public func turn(after date: Date) -> TimelineTurn? {
        turns.first { $0.startedAt > date.addingTimeInterval(0.001) }
    }

    /// The step start or snapshot nearest `date` within `tolerance` seconds, to snap a dragged
    /// playhead to.
    public func snap(_ date: Date, within tolerance: TimeInterval) -> Date {
        let nearest = (steps.map(\.startedAt) + snapshots.map(\.date)).min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
        guard let nearest, abs(nearest.timeIntervalSince(date)) <= tolerance else { return date }
        return nearest
    }

    /// How many steps of each kind, and in each state, ran in `range`, for the key.
    public func counts(in range: ClosedRange<Date>, now: Date) -> [TimelineLegendItem: Int] {
        var counts: [TimelineLegendItem: Int] = [:]
        for step in steps where step.startedAt <= range.upperBound && step.end(now: now) >= range.lowerBound {
            counts[.kind(step.category), default: 0] += 1
            if step.waiting { counts[.waiting, default: 0] += 1 } else if step.isRunning { counts[.running, default: 0] += 1 }
            if step.didFail { counts[.failed, default: 0] += 1 }
        }
        for snapshot in snapshots where range.contains(snapshot.date) {
            counts[snapshot.isStart ? .start : .snapshot, default: 0] += 1
        }
        let turnsInView = turns.filter { $0.startedAt <= range.upperBound && $0.end(now: now) >= range.lowerBound }.count
        if turnsInView > 0 { counts[.turn] = turnsInView }
        return counts
    }
}
