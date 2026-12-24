import AppKit
import SwiftUI
import MimamoriCore

/// The Timeline window: one worktree's agent steps along time, with a playhead to drag back to
/// any moment and the step running then.
struct TimelineWindow: View {
    static let id = "timeline"

    @Environment(AppModel.self) private var model
    let worktree: String?

    var body: some View {
        if let worktree, let session = model.sessions[worktree] {
            WorktreeTimelineView(session: session)
                .navigationTitle("Timeline — \(session.displayName)")
        } else {
            ContentUnavailableView("Worktree Not Watched", systemImage: "eye.slash",
                                   description: Text("Mimamori no longer watches this worktree, so it has no timeline to show."))
                .frame(minWidth: 620, minHeight: 420)
                .navigationTitle("Timeline")
        }
    }
}

extension OpenWindowAction {
    /// Opens the Timeline for `worktree`, or brings its window to the front.
    func timeline(for worktree: String) {
        self(id: TimelineWindow.id, value: worktree)
    }
}

/// What the tracks look like at a size: rows, the label column and the ruler.
enum TimelineMetrics {
    static let labelWidth: CGFloat = 150
    static let rulerHeight: CGFloat = 22
    static let laneHeight: CGFloat = 22
    static let subagentHeight: CGFloat = 12
    static let laneGap: CGFloat = 10
    static let snapshotHeight: CGFloat = 16
    static let overviewHeight: CGFloat = 30
    /// The most zoomed in: 200 points a second.
    static let maxPointsPerSecond = 200.0
}

struct WorktreeTimelineView: View {
    @Environment(AppModel.self) private var model
    let session: WorktreeSession

    @State private var lines: [StepLogLine] = []
    @State private var loaded = false
    @State private var history = TimelineHistory(lines: [])
    @State private var liveCalls: [TimelineLiveCall] = []
    @State private var liveTurns: [TimelineLiveTurn] = []
    /// The lines kept so far, and how many of the model's recorded lines have been looked at.
    @State private var seenLines = Set<StepLogLine>()
    @State private var takenLines = 0
    @State private var rebuildPending = false
    @State private var now = Date()
    @State private var pointsPerSecond = 2.0
    /// The moment at the tracks' left edge.
    @State private var visibleStart = Date()
    @State private var playhead = Date()
    @State private var live = true
    @State private var unfolded: Set<Date> = []
    @State private var tracksWidth: CGFloat = 800
    @State private var compare = TimelineCompare.changedHere
    @State private var baseline = TimelineBaseline.uncommittedThen

    private var worktree: String { session.id }

    var body: some View {
        Group {
            if loaded && history.isEmpty {
                ContentUnavailableView("Nothing on the Timeline Yet", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                       description: Text("Steps appear here as agents with hooks work in this worktree, and snapshots as Mimamori takes them. Steps are kept as long as the activity feed."))
            } else {
                VSplitView {
                    // No taller than its lanes need, so the step and files below get the rest.
                    tracksArea
                        .frame(minHeight: min(tracksHeight, 160) + 90, idealHeight: tracksHeight + 90,
                               maxHeight: max(tracksHeight + 110, 300))
                    HSplitView {
                        TimelineStepPane(history: history, step: currentStep, playhead: playhead, now: now, following: live, onSelect: { step in
                            live = false
                            playhead = step.startedAt
                            keepInView(step.startedAt)
                        })
                        .frame(minWidth: 240, idealWidth: 300, maxWidth: 420, maxHeight: .infinity, alignment: .top)
                        TimelineFilesPane(session: session, history: history, files: files,
                                          following: live, compare: $compare, baseline: $baseline)
                            .frame(minWidth: 420, maxHeight: .infinity, alignment: .top)
                    }
                    // The rest of the window, whatever the panes show: "No Turn Here" alone has
                    // no height of its own to stretch, and the split would shrink to its ideal.
                    .frame(minHeight: 220, idealHeight: 320, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 560)
        .toolbar { toolbar }
        .task { await load() }
        .task { await tick() }
        .onChange(of: model.timelineLines[worktree]?.count) { _, _ in
            takeNewLines()
            requestRebuild()
        }
        .onChange(of: session.snapshots) { _, _ in requestRebuild() }
        .onChange(of: model.timelineFocus[worktree]) { _, focus in
            if let focus { show(focus) }
        }
        .onDisappear { model.timelineClosed(worktree) }
    }

    /// The overview, the tracks and the key.
    private var tracksArea: some View {
        VStack(spacing: 0) {
            TimelineOverview(history: history, scale: overviewScale, now: now, visible: visibleRange, playhead: playhead,
                             onPan: { date in
                                 pan(toCenter: date)
                                 pauseIfNowIsOutOfView()
                             })
                .frame(height: TimelineMetrics.overviewHeight)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            Divider().padding(.top, 8)
            // Many sessions make many lanes: past the space there is, they scroll up and down.
            GeometryReader { proxy in
                let overflows = tracksHeight > proxy.size.height
                ScrollView(.vertical) {
                    TimelineTracks(history: history, scale: scale, now: now, leftX: leftX, playhead: playhead,
                                   currentStep: currentStep, currentSnapshot: files?.snapshot.id,
                                   scrollsVertically: overflows,
                                   onScrub: { date in scrub(to: date) },
                                   onUnfold: { start in unfolded.insert(start) },
                                   onPan: { delta in panBy(delta) },
                                   onZoom: { factor, x in zoom(by: factor, around: x) },
                                   onStep: { forward in stepPlayhead(forward: forward) },
                                   onTurn: { forward in turnPlayhead(forward: forward) },
                                   onSnapshot: { forward in snapshotPlayhead(forward: forward) })
                        .frame(height: max(tracksHeight, proxy.size.height))
                }
                .scrollDisabled(!overflows)
                .onAppear { tracksWidth = proxy.size.width - TimelineMetrics.labelWidth }
                .onChange(of: proxy.size.width) { _, width in tracksWidth = width - TimelineMetrics.labelWidth }
            }
            Divider()
            TimelineLegendRow(counts: history.counts(in: visibleRange, now: now))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
    }

    /// The step at the playhead. Following now, which mostly falls between steps, it's the one
    /// running or the last.
    private var currentStep: TimelineStep? {
        live ? history.followedStep : history.step(at: playhead, now: now)
    }

    /// The snapshot whose files go with the playhead: following now, the latest.
    private var files: TimelineFiles? {
        live ? history.followedFiles : history.files(at: playhead, now: now)
    }

    // MARK: Scale

    private var tracksHeight: CGFloat { TimelineRows(history: history).height }

    private var historyStart: Date { history.start ?? now.addingTimeInterval(-60) }

    private var scale: TimelineScale {
        TimelineScale(start: historyStart, end: now, busy: history.busy(now: now), pointsPerSecond: pointsPerSecond, unfolded: unfolded)
    }

    /// The whole history squeezed into the overview's width, with long quiets folded.
    private var overviewScale: TimelineScale {
        let folded = TimelineScale(start: historyStart, end: now, busy: history.busy(now: now), pointsPerSecond: 1)
        let foldWidth = Double(folded.folds.count) * TimelineScale.foldWidth
        let seconds = max(1, (folded.totalWidth - foldWidth))
        let width = max(100, Double(tracksWidth + TimelineMetrics.labelWidth - 24) - foldWidth)
        return TimelineScale(start: historyStart, end: now, busy: history.busy(now: now), pointsPerSecond: width / seconds)
    }

    private var leftX: Double { scale.x(for: visibleStart) }

    private var visibleRange: ClosedRange<Date> {
        let scale = scale
        let end = scale.date(at: leftX + Double(tracksWidth))
        return visibleStart...max(end, visibleStart)
    }

    // MARK: Loading and time

    private func load() async {
        model.timelineOpened(worktree)
        baseline = TimelineBaseline(matching: session.baseline)
        let disk = await model.loadTimelineLines(for: worktree)
        lines = merged(disk, model.timelineLines[worktree] ?? [])
        liveCalls = model.agentHub.liveCalls(in: worktree)
        now = Date()
        rebuild()
        loaded = true
        if let focus = model.timelineFocus[worktree] {
            show(focus)
        } else {
            fitLatestTurn()
        }
        #if DEBUG
        if let flag = model.debugFlags.first(where: { $0.hasPrefix("timeline-at:") }),
           let date = Self.today(at: String(flag.dropFirst("timeline-at:".count))) {
            live = false
            playhead = date
            keepInView(date)
        }
        #endif
    }

    /// Steps and turns in order, each once.
    private func merged(_ first: [StepLogLine], _ second: [StepLogLine]) -> [StepLogLine] {
        var seen = Set<StepLogLine>()
        let lines = (first + second).filter { seen.insert($0).inserted }
        seenLines = seen
        takenLines = second.count
        return lines
    }

    /// The lines recorded since the last look, each once: the model only appends to them.
    private func takeNewLines() {
        let recorded = model.timelineLines[worktree] ?? []
        if recorded.count < takenLines { takenLines = 0 }
        guard recorded.count > takenLines else { return }
        lines += recorded[takenLines...].filter { seenLines.insert($0).inserted }
        takenLines = recorded.count
    }

    /// Rebuilds soon, once for however many steps come in meanwhile: an agent's quick calls come
    /// several a second, and each rebuild goes through the whole history.
    private func requestRebuild() {
        guard !rebuildPending else { return }
        rebuildPending = true
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            rebuildPending = false
            rebuild()
        }
    }

    private func rebuild() {
        // All fresh, so a turn that just began isn't taken for one left open, one that just ended
        // has its end, and a call that just began shows with the one before it.
        takeNewLines()
        liveCalls = model.agentHub.liveCalls(in: worktree)
        liveTurns = model.agentHub.liveTurns(in: worktree)
        history = TimelineHistory(lines: lines, live: liveCalls, snapshots: session.snapshots, inTurn: liveTurns)
        // What just came in may be dated after the clock, which moves on only now and then.
        now = max(now, Date())
        if live { followNow() }
    }

    /// Once a second: the calls still open, the clock, and the playhead while it follows now.
    /// Scrubbed back with nothing running, nothing on screen moves, so the clock (and with it the
    /// whole window) moves on only every half minute.
    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if model.agentHub.liveCalls(in: worktree) != liveCalls || model.agentHub.liveTurns(in: worktree) != liveTurns {
                rebuild()
            }
            if live || !liveCalls.isEmpty || Date().timeIntervalSince(now) >= 30 {
                now = Date()
            }
            if live { followNow() }
        }
    }

    // MARK: Moving around

    private func scrub(to date: Date) {
        live = false
        playhead = min(history.snap(date, within: 4 / pointsPerSecond), now)
    }

    private func stepPlayhead(forward: Bool) {
        let step = forward ? history.step(after: playhead) : history.step(before: playhead)
        guard let step else {
            if forward { goLive() }
            return
        }
        live = false
        playhead = step.startedAt
        keepInView(step.startedAt)
    }

    private func turnPlayhead(forward: Bool) {
        let turn = forward ? history.turn(after: playhead) : history.turn(before: playhead)
        guard let turn else { return }
        live = false
        playhead = turn.startedAt
        fit(turn.startedAt, turn.end(now: now))
    }

    private func snapshotPlayhead(forward: Bool) {
        let snapshot = forward ? history.snapshot(after: playhead) : history.snapshot(before: playhead)
        guard let snapshot else { return }
        live = false
        playhead = snapshot.date
        keepInView(snapshot.date)
    }

    private func goLive() {
        live = true
        followNow()
    }

    /// Puts the playhead at now, and now in view.
    private func followNow() {
        playhead = now
        guard !nowIsInView else { return }
        let scale = scale
        visibleStart = scale.date(at: max(0, scale.x(for: now) - Double(tracksWidth) * 0.8))
    }

    private var nowIsInView: Bool {
        let scale = scale
        let x = scale.x(for: now) - scale.x(for: visibleStart)
        return x >= 0 && x <= Double(tracksWidth) - 20
    }

    /// Scrolling away from now stops following it, or the next second would scroll back.
    private func pauseIfNowIsOutOfView() {
        if live && !nowIsInView { live = false }
    }

    private func keepInView(_ date: Date) {
        let scale = scale
        let x = scale.x(for: date)
        if x < leftX + 20 || x > leftX + Double(tracksWidth) - 20 {
            visibleStart = scale.date(at: max(0, x - Double(tracksWidth) / 2))
        }
    }

    private func panBy(_ delta: Double) {
        let scale = scale
        let maxLeft = max(0, scale.totalWidth - Double(tracksWidth) + 40)
        let x = min(max(0, leftX + delta), maxLeft)
        visibleStart = scale.date(at: x)
        pauseIfNowIsOutOfView()
    }

    private func pan(toCenter date: Date) {
        let scale = scale
        visibleStart = scale.date(at: max(0, scale.x(for: date) - Double(tracksWidth) / 2))
    }

    /// Zooms by `factor` keeping the moment under `x` (points from the tracks' left edge) in place,
    /// or now while following it.
    private func zoom(by factor: Double, around x: Double) {
        let x = live ? scale.x(for: now) - leftX : x
        let anchor = live ? now : scale.date(at: leftX + x)
        // Out no further than a little past the whole history.
        let fitAll = Double(tracksWidth) / max(1, now.timeIntervalSince(historyStart))
        let least = min(fitAll, 0.5) * 0.8
        pointsPerSecond = min(TimelineMetrics.maxPointsPerSecond, max(least, pointsPerSecond * factor))
        let scale = scale
        visibleStart = scale.date(at: max(0, scale.x(for: anchor) - x))
    }

    private func fit(_ from: Date, _ to: Date) {
        let seconds = max(10, to.timeIntervalSince(from))
        pointsPerSecond = min(TimelineMetrics.maxPointsPerSecond, Double(tracksWidth) / (seconds * 1.08))
        let scale = scale
        visibleStart = scale.date(at: max(0, scale.x(for: from) - Double(tracksWidth) * 0.04))
    }

    private func fitLatestTurn() {
        if let turn = history.latestTurn {
            fit(turn.startedAt, turn.end(now: now))
        } else {
            fit(max(historyStart, now.addingTimeInterval(-600)), now)
        }
        goLive()
    }

    /// Shows the turn at `date`, as opening from an agent's card asks: following now if it runs.
    private func show(_ date: Date) {
        model.timelineFocus[worktree] = nil
        guard let turn = history.turns.last(where: { $0.startedAt <= date.addingTimeInterval(1) }) ?? history.latestTurn else {
            fitLatestTurn()
            return
        }
        fit(turn.startedAt, turn.end(now: now))
        if turn.endedAt == nil {
            goLive()
        } else {
            live = false
            playhead = turn.end(now: now)
        }
    }

    private func zoomIn() { zoom(by: 1.6, around: Double(tracksWidth) / 2) }
    private func zoomOut() { zoom(by: 1 / 1.6, around: Double(tracksWidth) / 2) }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { stepPlayhead(forward: false) } label: { Label("Previous Step", systemImage: "chevron.left") }
                .help("Previous step (←); previous turn with ⇧←, previous snapshot with ⌥←")
                .accessibilityLabel("Previous step")
            Button { stepPlayhead(forward: true) } label: { Label("Next Step", systemImage: "chevron.right") }
                .help("Next step (→); next turn with ⇧→, next snapshot with ⌥→")
                .accessibilityLabel("Next step")
        }
        ToolbarItemGroup {
            Button { zoomOut() } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
                .help("Zoom out (⌘−)")
                .accessibilityLabel("Zoom out")
            Button { zoomIn() } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command)
                .help("Zoom in (⌘+)")
                .accessibilityLabel("Zoom in")
            Button { fitLatestTurn() } label: { Label("Fit Latest Turn", systemImage: "arrow.left.and.right.square") }
                .keyboardShortcut("0", modifiers: .command)
                .help("Show the latest turn, following now (⌘0)")
                .accessibilityLabel("Fit latest turn")
        }
        ToolbarItem {
            Toggle(isOn: Binding(get: { live }, set: { $0 ? goLive() : (live = false) })) {
                // In words: an icon alone said neither what it does nor that it's off.
                Label(live ? "Live" : "Go Live", systemImage: live ? "circle.fill" : "forward.end.fill")
                    .labelStyle(.titleAndIcon)
                    .imageScale(.small)
            }
            .keyboardShortcut(.end, modifiers: [])
            .help(live ? "Following the agents as they work: moving the playhead or scrolling away stops it"
                       : "Follow the agents as they work (End, or fn→)")
            .accessibilityLabel("Follow now")
        }
    }

    #if DEBUG
    /// Today at "HH:MM:SS", for the timeline-at debug flag.
    static func today(at text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: parts.count > 2 ? parts[2] : 0, of: Date())
    }
    #endif
}
