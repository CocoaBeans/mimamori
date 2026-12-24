import AppKit
import SwiftUI
import MimamoriCore

/// Where each lane and subagent row sits on the tracks.
struct TimelineRows {
    struct Row {
        var laneID: String
        /// Nil for the agent's own row.
        var subagent: String?
        var y: CGFloat
        var height: CGFloat
    }

    var rows: [Row] = []
    /// Each lane's full extent, its own row and its subagents', for its turn bands.
    var laneSpans: [String: ClosedRange<CGFloat>] = [:]
    /// The snapshots' row, under the lanes, when there are any.
    var snapshots: Row?
    /// Everything, ruler included.
    var height: CGFloat = 0

    init(history: TimelineHistory) {
        var y = TimelineMetrics.rulerHeight + 6
        for lane in history.lanes {
            let top = y
            rows.append(Row(laneID: lane.id, subagent: nil, y: y, height: TimelineMetrics.laneHeight))
            y += TimelineMetrics.laneHeight
            for subagent in lane.subagents {
                rows.append(Row(laneID: lane.id, subagent: subagent, y: y + 1, height: TimelineMetrics.subagentHeight - 2))
                y += TimelineMetrics.subagentHeight
            }
            laneSpans[lane.id] = top...y
            y += TimelineMetrics.laneGap
        }
        if !history.snapshots.isEmpty {
            snapshots = Row(laneID: "snapshots", subagent: nil, y: y, height: TimelineMetrics.snapshotHeight)
            y += TimelineMetrics.snapshotHeight + TimelineMetrics.laneGap
        }
        height = max(y, 120)
    }

    func row(for step: TimelineStep) -> Row? {
        rows.first { $0.laneID == step.laneID && $0.subagent == step.agentID }
    }
}

/// A lane's name: the agent, and when its session began.
func timelineLaneTitle(_ lane: TimelineLane) -> String {
    AgentKind.known.first { $0.id == lane.agent }?.displayName ?? lane.agent
}

/// The ruler, the lanes with their turns and steps, the folded quiets and the playhead, in one
/// Canvas: a long history has thousands of steps, too many for a view each.
struct TimelineTracks: View {
    let history: TimelineHistory
    let scale: TimelineScale
    let now: Date
    /// The tracks' left edge, in the scale's points.
    let leftX: Double
    let playhead: Date
    /// The step the window shows, for VoiceOver.
    var currentStep: TimelineStep? = nil
    /// The snapshot whose files the window shows, drawn in the accent colour.
    var currentSnapshot: String? = nil
    /// The lanes are taller than the window: scrolling up and down moves through them, not along.
    var scrollsVertically = false
    var onScrub: (Date) -> Void
    var onUnfold: (Date) -> Void
    var onPan: (Double) -> Void
    var onZoom: (Double, Double) -> Void
    var onStep: (Bool) -> Void
    var onTurn: (Bool) -> Void
    var onSnapshot: (Bool) -> Void = { _ in }

    /// The step under the pointer, or the step of the snapshot under it: the two are drawn tied.
    @State private var tiedStep: String?
    @State private var hovering = false
    @State private var scrollMonitor: Any?
    @State private var pinchScale: CGFloat = 1
    @FocusState private var focused: Bool

    var body: some View {
        let rows = TimelineRows(history: history)
        HStack(spacing: 0) {
            labels(rows)
                .frame(width: TimelineMetrics.labelWidth, alignment: .topLeading)
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in draw(in: &context, size: size, rows: rows) }
                        .onContinuousHover { phase in
                            if case .active(let point) = phase { tiedStep = tie(at: point, rows: rows) } else { tiedStep = nil }
                        }
                    TimelineWaitingLayer(history: history, scale: scale, leftX: leftX, rows: rows, now: now)
                }
                .contentShape(Rectangle())
                .gesture(scrubGesture(width: proxy.size.width))
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { value in
                        onZoom(Double(value.magnification / pinchScale), Double(proxy.size.width / 2))
                        pinchScale = value.magnification
                    }
                    .onEnded { _ in pinchScale = 1 })
                .onHover { inside in
                    hovering = inside
                    inside ? startScrollMonitor() : stopScrollMonitor()
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let forward = press.key == .rightArrow
            if press.modifiers.contains(.shift) {
                onTurn(forward)
            } else if press.modifiers.contains(.option) {
                onSnapshot(forward)
            } else {
                onStep(forward)
            }
            return .handled
        }
        .onAppear { focused = true }
        .onDisappear { stopScrollMonitor() }
        .onChange(of: scrollsVertically) {
            // The monitor holds the value it was made with.
            guard hovering else { return }
            stopScrollMonitor()
            startScrollMonitor()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(true)
            case .decrement: onStep(false)
            @unknown default: break
            }
        }
        .accessibilityHint("The arrow keys move to the previous or next step; with Shift, turn; with Option, snapshot")
    }

    private var accessibilityValue: String {
        guard let step = currentStep else {
            return "Between steps, at " + timelineClock(playhead)
        }
        return TimelineStepPane.sentence(for: step, now: now)
    }

    // MARK: Labels

    private func labels(_ rows: TimelineRows) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(history.lanes) { lane in
                if let first = rows.rows.first(where: { $0.laneID == lane.id && $0.subagent == nil }) {
                    laneLabel(lane)
                        .offset(x: 10, y: first.y + 2)
                }
                ForEach(Array(lane.subagents.enumerated()), id: \.element) { index, subagent in
                    if let row = rows.rows.first(where: { $0.laneID == lane.id && $0.subagent == subagent }) {
                        Text("subagent \(index + 1)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .offset(x: 26, y: row.y - 1)
                            .help("A subagent this agent started; its steps run along this row")
                    }
                }
            }
            if let row = rows.snapshots {
                Label("Snapshots", systemImage: "camera")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .offset(x: 10, y: row.y)
                    .help("The worktree's snapshots: ◆ for each, ⚑ for the start marker. One taken after an edit is tied to it: point at either to see the other")
            }
        }
    }

    private func laneLabel(_ lane: TimelineLane) -> some View {
        let kind = AgentKind.known.first { $0.id == lane.agent }
        return Label {
            Text(timelineLaneTitle(lane)).lineLimit(1)
        } icon: {
            Image(systemName: kind?.symbolName ?? "sparkles")
        }
        .font(.callout)
        .help(lane.sessionID.map { "\(timelineLaneTitle(lane)), session \($0)" } ?? timelineLaneTitle(lane))
    }

    // MARK: Input

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                focused = true
                onScrub(scale.date(at: leftX + Double(value.location.x)))
            }
            .onEnded { value in
                // A click on a folded quiet opens it.
                guard abs(value.translation.width) < 3 else { return }
                let x = leftX + Double(value.location.x)
                if let fold = scale.folds.first(where: { x >= $0.x && x <= $0.x + $0.width }) {
                    onUnfold(fold.start)
                }
            }
    }

    /// Scrolling pans and ⌘-scrolling zooms, while the pointer is over the tracks. Up and down
    /// pans too, unless the lanes scroll that way.
    private func startScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard hovering else { return event }
            let dx = Double(event.scrollingDeltaX), dy = Double(event.scrollingDeltaY)
            let unit = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            if event.modifierFlags.contains(.command) {
                let pointer = pointerX(for: event)
                onZoom(exp(dy * 0.01 * unit), pointer)
            } else if abs(dx) >= abs(dy) {
                onPan(-dx * unit)
            } else if scrollsVertically {
                return event
            } else {
                onPan(-dy * unit)
            }
            return nil
        }
    }

    private func stopScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    /// The pointer's distance from the tracks' left edge, for zooming around it.
    private func pointerX(for event: NSEvent) -> Double {
        guard let view = event.window?.contentView else { return 0 }
        let point = view.convert(event.locationInWindow, from: nil)
        return Double(point.x - TimelineMetrics.labelWidth)
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize, rows: TimelineRows) {
        let visibleStart = scale.date(at: leftX)
        let visibleEnd = scale.date(at: leftX + Double(size.width))
        func x(_ date: Date) -> CGFloat { CGFloat(scale.x(for: date) - leftX) }

        drawFolds(in: &context, size: size, visibleRange: leftX...(leftX + Double(size.width)))
        drawRuler(in: &context, size: size)
        drawTurns(in: &context, rows: rows, visibleStart: visibleStart, visibleEnd: visibleEnd, x: x)
        for row in rows.rows {
            let band = CGRect(x: 0, y: row.y, width: size.width, height: row.height)
            context.fill(Path(roundedRect: band, cornerRadius: 3), with: .color(Color.secondary.opacity(row.subagent == nil ? 0.07 : 0.04)))
        }
        for step in history.steps where step.startedAt <= visibleEnd && step.end(now: now) >= visibleStart {
            guard !step.waiting, let row = rows.row(for: step) else { continue }
            let rect = Self.rect(for: step, row: row, now: now, x: x)
            let color = step.didFail ? Color.red : step.category.timelineColor
            let path = step.didFail ? TurnTimelineStrip.notched(rect) : Path(roundedRect: rect, cornerRadius: 2)
            context.fill(path, with: .color(step.isRunning ? color.opacity(0.6) : color))
            if rect.width >= 14, row.subagent == nil {
                let symbol = context.resolve(Image(systemName: step.category.symbol))
                context.draw(symbol, in: CGRect(x: rect.minX + 2, y: rect.midY - 5, width: 10, height: 10))
            }
        }
        if let row = rows.snapshots {
            drawSnapshots(in: &context, row: row, size: size, visibleStart: visibleStart, visibleEnd: visibleEnd, x: x)
            drawTie(in: &context, rows: rows, snapshotRow: row, x: x)
        }
        drawPlayhead(in: &context, size: size, x: x(playhead))
    }

    private func drawSnapshots(in context: inout GraphicsContext, row: TimelineRows.Row, size: CGSize,
                               visibleStart: Date, visibleEnd: Date, x: (Date) -> CGFloat) {
        let band = CGRect(x: 0, y: row.y, width: size.width, height: row.height)
        context.fill(Path(roundedRect: band, cornerRadius: 3), with: .color(Color.secondary.opacity(0.05)))
        for snapshot in history.snapshots where snapshot.date >= visibleStart && snapshot.date <= visibleEnd {
            let center = CGPoint(x: x(snapshot.date), y: row.y + row.height / 2)
            if snapshot.isStart {
                TimelineLegendSwatch.drawStart(at: center, size: 11, in: &context)
            } else {
                let current = snapshot.id == currentSnapshot
                let color = current ? Color.accentColor : TimelineLegendSwatch.snapshotColor
                context.fill(TimelineLegendSwatch.diamond(at: center, size: current ? 11 : 9), with: .color(color))
            }
        }
    }

    /// A ring round the step under the pointer and its snapshot, and a line between them.
    private func drawTie(in context: inout GraphicsContext, rows: TimelineRows, snapshotRow: TimelineRows.Row,
                         x: (Date) -> CGFloat) {
        guard let tiedStep, let step = history.steps.first(where: { $0.id == tiedStep }), let row = rows.row(for: step),
              let snapshot = history.snapshot(after: step) else { return }
        let rect = Self.rect(for: step, row: row, now: now, x: x).insetBy(dx: -2, dy: -2)
        let center = CGPoint(x: x(snapshot.date), y: snapshotRow.y + snapshotRow.height / 2)
        let ring = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
        var link = Path()
        link.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
        link.addLine(to: CGPoint(x: center.x, y: center.y - 8))
        let style = GraphicsContext.Shading.color(Color.accentColor)
        context.stroke(Path(roundedRect: rect, cornerRadius: 3), with: style, lineWidth: 1.5)
        context.stroke(ring, with: style, lineWidth: 1.5)
        context.stroke(link, with: style, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
    }

    /// The step id under `point`, or that of the snapshot there, when the two are tied.
    private func tie(at point: CGPoint, rows: TimelineRows) -> String? {
        let at = scale.date(at: leftX + Double(point.x))
        if let row = rows.snapshots, point.y >= row.y, point.y <= row.y + row.height {
            let tolerance = 6 / scale.pointsPerSecond
            let near = history.snapshots.filter { $0.stepID != nil && abs($0.date.timeIntervalSince(at)) <= tolerance }
            let nearest = near.min { abs($0.date.timeIntervalSince(at)) < abs($1.date.timeIntervalSince(at)) }
            return nearest.flatMap { history.step(tiedTo: $0) }?.id
        }
        guard let row = rows.rows.first(where: { point.y >= $0.y && point.y <= $0.y + $0.height }) else { return nil }
        let step = history.steps.last {
            $0.laneID == row.laneID && $0.agentID == row.subagent && $0.startedAt <= at && at <= $0.end(now: now)
        }
        guard let step, history.snapshot(after: step) != nil else { return nil }
        return step.id
    }

    static func rect(for step: TimelineStep, row: TimelineRows.Row, now: Date, x: (Date) -> CGFloat) -> CGRect {
        let from = x(step.startedAt)
        let width = max(3, x(step.end(now: now)) - from)
        return CGRect(x: from, y: row.y + 2, width: width, height: row.height - 4)
    }

    private func drawTurns(in context: inout GraphicsContext, rows: TimelineRows, visibleStart: Date, visibleEnd: Date,
                           x: (Date) -> CGFloat) {
        for turn in history.turns where turn.startedAt <= visibleEnd && turn.end(now: now) >= visibleStart {
            guard let span = rows.laneSpans[turn.laneID] else { continue }
            let from = x(turn.startedAt)
            let rect = CGRect(x: from, y: span.lowerBound - 2, width: max(2, x(turn.end(now: now)) - from),
                              height: span.upperBound - span.lowerBound + 4)
            context.fill(Path(rect), with: .color(Color.accentColor.opacity(0.08)))
            context.fill(Path(CGRect(x: from, y: rect.minY, width: 1.5, height: rect.height)),
                         with: .color(Color.accentColor.opacity(0.5)))
        }
    }

    private func drawFolds(in context: inout GraphicsContext, size: CGSize, visibleRange: ClosedRange<Double>) {
        for fold in scale.folds where fold.x + fold.width >= visibleRange.lowerBound && fold.x <= visibleRange.upperBound {
            let rect = CGRect(x: fold.x - leftX, y: 0, width: fold.width, height: size.height)
            context.fill(Path(rect), with: .color(Color.secondary.opacity(0.12)))
            let quiet = Format.duration(fold.end.timeIntervalSince(fold.start))
            let dots = Text("⋯").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            let label = Text(quiet).font(.system(size: 8).monospacedDigit()).foregroundStyle(.secondary)
            context.draw(dots, at: CGPoint(x: rect.midX, y: TimelineMetrics.rulerHeight / 2 - 3), anchor: .center)
            context.draw(label, at: CGPoint(x: rect.midX, y: TimelineMetrics.rulerHeight / 2 + 6), anchor: .center)
        }
    }

    private func drawRuler(in context: inout GraphicsContext, size: CGSize) {
        let step = Self.tickInterval(pointsPerSecond: scale.pointsPerSecond)
        let baseline = TimelineMetrics.rulerHeight - 1
        context.fill(Path(CGRect(x: 0, y: baseline, width: size.width, height: 1)), with: .color(Color.secondary.opacity(0.3)))
        for segment in scale.segments where !segment.folded {
            guard segment.x + segment.width >= leftX, segment.x <= leftX + Double(size.width) else { continue }
            var tick = (segment.start.timeIntervalSince1970 / step).rounded(.up) * step
            while tick <= segment.end.timeIntervalSince1970 {
                let date = Date(timeIntervalSince1970: tick)
                let x = CGFloat(scale.x(for: date) - leftX)
                if x >= -80, x <= size.width + 40 {
                    context.fill(Path(CGRect(x: x, y: baseline - 5, width: 1, height: 5)), with: .color(Color.secondary.opacity(0.5)))
                    let text = context.resolve(Text(Self.tickLabel(date, interval: step))
                        .font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary))
                    // A label that would run into the next fold is left off: the fold says where it is.
                    let labelEnd = leftX + Double(x + 3 + text.measure(in: size).width)
                    if !scale.folds.contains(where: { $0.x < labelEnd && $0.x + $0.width > leftX + Double(x) }) {
                        context.draw(text, at: CGPoint(x: x + 3, y: 2), anchor: .topLeading)
                    }
                }
                tick += step
            }
        }
    }

    private func drawPlayhead(in context: inout GraphicsContext, size: CGSize, x: CGFloat) {
        guard x >= -2, x <= size.width + 2 else { return }
        let top = TimelineMetrics.rulerHeight - 6
        context.fill(Path(CGRect(x: x - 0.75, y: top, width: 1.5, height: size.height - top)),
                     with: .color(Color.accentColor))
        var handle = Path()
        handle.move(to: CGPoint(x: x - 5, y: TimelineMetrics.rulerHeight - 8))
        handle.addLine(to: CGPoint(x: x + 5, y: TimelineMetrics.rulerHeight - 8))
        handle.addLine(to: CGPoint(x: x, y: TimelineMetrics.rulerHeight - 2))
        handle.closeSubpath()
        context.fill(handle, with: .color(Color.accentColor))
    }

    /// A tick at least 80 points apart, on a round number of seconds.
    static func tickInterval(pointsPerSecond: Double) -> TimeInterval {
        let candidates: [TimeInterval] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1_800, 3_600, 7_200, 14_400, 21_600, 43_200, 86_400]
        return candidates.first { $0 * pointsPerSecond >= 80 } ?? 86_400
    }

    static func tickLabel(_ date: Date, interval: TimeInterval) -> String {
        let style: Date.FormatStyle = interval < 60
            ? .dateTime.hour().minute().second()
            : interval >= 86_400 ? .dateTime.month().day() : .dateTime.hour().minute()
        return date.formatted(style)
    }
}

/// Steps waiting on you, drawn as the strip draws them: an outline that pulses, on a layer of its
/// own so the tracks under it aren't redrawn.
private struct TimelineWaitingLayer: View {
    let history: TimelineHistory
    let scale: TimelineScale
    let leftX: Double
    let rows: TimelineRows
    let now: Date

    var body: some View {
        let waiting = history.steps.filter(\.waiting)
        if !waiting.isEmpty {
            // Made afresh each time something waits, so each wait pulses from the start.
            Pulsing {
                Canvas { context, _ in
                    for step in waiting {
                        guard let row = rows.row(for: step) else { continue }
                        let rect = TimelineTracks.rect(for: step, row: row, now: now) { CGFloat(scale.x(for: $0) - leftX) }
                        TurnTimelineStrip.drawWaiting(rect, in: &context)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private struct Pulsing<Content: View>: View {
        @ViewBuilder let content: Content
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var dimmed = false

        var body: some View {
            content
                .opacity(dimmed ? 0.35 : 1)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dimmed = true }
                }
        }
    }
}

/// The whole history in a thin strip above the tracks, with a box for what they show; drag it to
/// move along.
struct TimelineOverview: View {
    let history: TimelineHistory
    let scale: TimelineScale
    let now: Date
    let visible: ClosedRange<Date>
    let playhead: Date
    var onPan: (Date) -> Void

    var body: some View {
        Canvas { context, size in
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(Color.secondary.opacity(0.08)))
            for fold in scale.folds {
                context.fill(Path(CGRect(x: fold.x, y: 0, width: fold.width, height: size.height)),
                             with: .color(Color.secondary.opacity(0.12)))
            }
            // A week of steps is thousands of marks a point or two apart: one that ends inside the
            // last of its colour drawn would add nothing.
            var drawnUntil: [Color: Double] = [:]
            for step in history.steps {
                let from = scale.x(for: step.startedAt)
                let to = max(from + 1, scale.x(for: step.end(now: now)))
                let color = step.didFail ? Color.red : step.waiting ? Color.orange : step.category.timelineColor
                if let until = drawnUntil[color], to <= until { continue }
                drawnUntil[color] = to
                context.fill(Path(CGRect(x: from, y: 6, width: to - from, height: size.height - 12)), with: .color(color))
            }
            let from = scale.x(for: visible.lowerBound)
            let box = CGRect(x: from, y: 1, width: max(4, scale.x(for: visible.upperBound) - from), height: size.height - 2)
            context.stroke(Path(roundedRect: box, cornerRadius: 3), with: .color(Color.accentColor), lineWidth: 1.5)
            let head = scale.x(for: playhead)
            context.fill(Path(CGRect(x: head - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color.accentColor))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in onPan(scale.date(at: Double(value.location.x))) })
        .help("The whole history. The box is what the tracks show: drag to move along it")
        .accessibilityElement()
        .accessibilityLabel("Overview of the whole history")
        .accessibilityValue("The tracks show \(timelineClock(visible.lowerBound)) to \(timelineClock(visible.upperBound))")
    }
}

/// The key under the tracks: each kind and state, with how many of them are in view.
struct TimelineLegendRow: View {
    let counts: [TimelineLegendItem: Int]

    var body: some View {
        // Wraps onto a second line in a narrow window.
        FlowLayout(spacing: 10) {
            ForEach(TimelineLegendItem.timeline) { item in
                HStack(spacing: 5) {
                    TimelineLegendSwatch(item: item, separatesGreys: true)
                    Text(item.title)
                    if let count = counts[item], count > 0 {
                        Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .help(item.meaning)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.title): \(item.meaning)" + (counts[item].map { " \($0) in view." } ?? ""))
            }
        }
    }
}

/// The step at the playhead, and the turn it belongs to with its other steps.
struct TimelineStepPane: View {
    let history: TimelineHistory
    /// The step to show: following now, the one running or the last.
    let step: TimelineStep?
    let playhead: Date
    let now: Date
    let following: Bool
    var onSelect: (TimelineStep) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            details(step)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(12)
            Divider()
            turnSteps(turn, current: step)
        }
    }

    private var turn: TimelineTurn? {
        guard let laneID = step?.laneID ?? history.step(before: playhead)?.laneID else { return nil }
        if let turn = history.turn(in: laneID, at: playhead, now: now) { return turn }
        // Following now with the turn over, its steps stay listed until the next begins.
        guard following, let step else { return nil }
        return history.turn(in: laneID, at: step.startedAt, now: now)
    }

    @ViewBuilder private func details(_ step: TimelineStep?) -> some View {
        if let step {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    // The tool's name says what the symbol does, so VoiceOver reads it once.
                    Image(systemName: step.category.symbol).foregroundStyle(step.category.timelineColor)
                        .accessibilityHidden(true)
                    Text(step.tool).font(.headline).accessibilityAddTraits(.isHeader)
                }
                if let target = step.path ?? step.summary {
                    Text(target)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Text(agentText(step)).foregroundStyle(.secondary)
                Text(timeText(step)).monospacedDigit().foregroundStyle(.secondary)
                Text(outcomeText(step)).foregroundStyle(outcomeColor(step))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Between steps").font(.headline).accessibilityAddTraits(.isHeader)
                Text(timelineClock(playhead)).monospacedDigit().foregroundStyle(.secondary)
                if let previous = history.step(before: playhead) {
                    let quiet = Format.duration(max(0, playhead.timeIntervalSince(previous.end(now: now))))
                    Text("Quiet for \(quiet) since \(previous.tool)").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func turnSteps(_ turn: TimelineTurn?, current: TimelineStep?) -> some View {
        if let turn {
            let steps = history.steps.filter { $0.laneID == turn.laneID && $0.startedAt >= turn.startedAt && $0.startedAt <= turn.end(now: now) }
            VStack(alignment: .leading, spacing: 4) {
                Text(turn.prompt.map { "“\($0)”" } ?? "Turn")
                    .font(.headline)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .help("This turn's prompt, first line")
                Text(turnSummary(turn, steps: steps.count))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(steps) { step in
                                Button { onSelect(step) } label: {
                                    TimelineStepRow(step: step, selected: step.id == current?.id, now: now)
                                }
                                .buttonStyle(.plain)
                                .id(step.id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .onAppear {
                        if let id = current?.id { proxy.scrollTo(id, anchor: .center) }
                    }
                    .onChange(of: current?.id) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                    }
                }
            }
        } else {
            ContentUnavailableView("No Turn Here", systemImage: "text.bubble",
                                   description: Text("Move the playhead onto a turn's shaded band to list its steps."))
                .frame(maxHeight: .infinity)
        }
    }

    private func turnSummary(_ turn: TimelineTurn, steps: Int) -> String {
        let started = Format.dateTime.string(from: turn.startedAt)
        let length = Format.duration(turn.end(now: now).timeIntervalSince(turn.startedAt))
        let count = steps == 1 ? "1 step" : "\(steps) steps"
        return turn.endedAt == nil ? "Started \(started), \(length) so far · \(count)" : "Started \(started), took \(length) · \(count)"
    }

    private func agentText(_ step: TimelineStep) -> String {
        let lane = history.lanes.first { $0.id == step.laneID }
        let name = lane.map(timelineLaneTitle) ?? "Agent"
        guard let agentID = step.agentID, let index = lane?.subagents.firstIndex(of: agentID) else { return name }
        return "\(name) · subagent \(index + 1)"
    }

    private func timeText(_ step: TimelineStep) -> String {
        let from = timelineClock(step.startedAt)
        let length = step.end(now: now).timeIntervalSince(step.startedAt)
        let seconds = length < 60 ? String(format: "%.1f s", length) : Format.duration(length)
        guard let finished = step.finishedAt else { return "\(from) → now (\(seconds) so far)" }
        return "\(from) → \(timelineClock(finished)) (\(seconds))"
    }

    private func outcomeText(_ step: TimelineStep) -> String {
        if step.waiting { return "Waiting on you" }
        switch step.outcome {
        case nil: return "Running"
        case .finished: return "Finished" + quietText(step)
        case .failed: return "Failed" + quietText(step)
        case .denied: return "Denied" + quietText(step)
        case .interrupted: return "Interrupted" + quietText(step)
        }
    }

    /// " · quiet for 12s" while following now, with nothing taken up since.
    private func quietText(_ step: TimelineStep) -> String {
        let quiet = now.timeIntervalSince(step.end(now: now))
        return following && quiet >= 1 ? " · quiet for " + Format.duration(quiet) : ""
    }

    private func outcomeColor(_ step: TimelineStep) -> Color {
        if step.waiting { return .orange }
        if step.isRunning { return .accentColor }
        return step.didFail ? .red : .secondary
    }

    /// "Edit Sources/Login.swift, 10:42:29, 2.1 seconds, finished", for VoiceOver.
    static func sentence(for step: TimelineStep, now: Date) -> String {
        var parts = [step.tool + (step.path.map { " " + $0 } ?? "")]
        parts.append(timelineClock(step.startedAt))
        let seconds = Int(step.end(now: now).timeIntervalSince(step.startedAt).rounded())
        parts.append(seconds == 1 ? "1 second" : "\(seconds) seconds")
        if step.waiting {
            parts.append("waiting on you")
        } else {
            parts.append(step.outcome?.rawValue ?? "running")
        }
        return parts.joined(separator: ", ")
    }
}

/// "10:42:29": a step's times need the seconds the app's usual clock leaves off.
func timelineClock(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().second()) }

private struct TimelineStepRow: View {
    let step: TimelineStep
    let selected: Bool
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: step.category.symbol)
                .foregroundStyle(step.didFail ? Color.red : step.category.timelineColor)
                .frame(width: 14)
            Text(step.tool).fontWeight(.medium)
            Text(step.path ?? step.summary ?? "")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Text(timelineClock(step.startedAt))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TimelineStepPane.sentence(for: step, now: now))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .help("Move the playhead to this step")
    }
}
