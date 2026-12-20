import SwiftUI
import MimamoriShared

// An agent's steps, its turn's timeline and diffstat bars: drawn the same in the Agents window and
// in the iPhone companion.

/// One recent tool call: what kind of step, what it acted on, and how long ago.
extension AgentToolCategory {
    /// The step's symbol and colour, as step lines and turn timelines draw it: colour for what
    /// acts (edits, commands, lookups, subagents, questions), grey for reading and searching.
    var symbol: String {
        switch self {
        case .edit: "pencil"
        case .command: "terminal"
        case .read: "doc.text"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .subagent: "person.2"
        case .question: "questionmark.bubble"
        case .other: "wrench.and.screwdriver"
        }
    }

    /// In the Timeline window, where there's room to tell them apart, reads, searches and other
    /// steps take three greys; the strip keeps one.
    var timelineColor: Color {
        switch self {
        case .read: Color(white: 0.6)
        case .search: Color(white: 0.74)
        case .other: Color(white: 0.46)
        default: color
        }
    }

    var color: Color {
        switch self {
        case .edit: .blue
        case .command: .green
        case .read, .search, .other: .secondary
        case .web: .teal
        case .subagent: .purple
        case .question: .orange
        }
    }
}

/// A turn's tool calls as marks along a thin strip, coloured by kind as the step lines are: the
/// turn's rhythm at a glance, and a long empty stretch at the end for an agent gone quiet. A call
/// waiting on you is an orange outline that pulses, so it can't be taken for a question, which is
/// solid orange; a failed one is red with a notch (`TimelineLegendItem`).
struct TurnTimelineStrip: View {
    let timeline: TurnTimeline
    var height: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2),
                         with: .style(.quaternary))
            for mark in timeline.marks where !mark.waiting {
                let rect = Self.rect(for: mark, in: size)
                let color = mark.failed ? Color.red : mark.category.color
                context.fill(mark.failed ? Self.notched(rect) : Path(roundedRect: rect, cornerRadius: min(2, size.height / 2)),
                             with: .color(mark.running ? color.opacity(0.6) : color))
            }
        }
        // The outlines pulse on a layer of their own, so the marks under them aren't redrawn.
        .overlay {
            if timeline.marks.contains(where: \.waiting) {
                WaitingOutlines(marks: timeline.marks.filter(\.waiting))
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .help(description)
        .accessibilityElement()
        .accessibilityLabel(description)
    }

    /// Wide enough to see, however short the call.
    static func rect(for mark: TurnTimeline.Mark, in size: CGSize) -> CGRect {
        let width = min(size.width, max(3, mark.length * size.width))
        return CGRect(x: min(mark.start * size.width, size.width - width), y: 0, width: width, height: size.height)
    }

    /// A mark with its top right corner cut off: how a failed step looks.
    static func notched(_ rect: CGRect) -> Path {
        let cut = min(rect.height / 2, rect.width / 2, 4)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    /// An orange outline over a faint orange fill: how a step waiting on you looks.
    static func drawWaiting(_ rect: CGRect, in context: inout GraphicsContext) {
        let line: CGFloat = 1.5
        let shape = Path(roundedRect: rect.insetBy(dx: line / 2, dy: line / 2), cornerRadius: min(2, rect.height / 2))
        context.fill(shape, with: .color(.orange.opacity(0.2)))
        context.stroke(shape, with: .color(.orange), lineWidth: line)
    }

    /// The outlines of steps waiting on you, pulsing unless Reduce Motion is on. A view of its own
    /// so the pulse starts afresh each time a step begins to wait.
    private struct WaitingOutlines: View {
        let marks: [TurnTimeline.Mark]
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var dimmed = false

        var body: some View {
            Canvas { context, size in
                for mark in marks {
                    TurnTimelineStrip.drawWaiting(TurnTimelineStrip.rect(for: mark, in: size), in: &context)
                }
            }
            .opacity(dimmed ? 0.35 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dimmed = true }
            }
        }
    }

    /// "12 steps over 4m: 6 edits, 3 commands, 3 reads. Quiet for 1m."
    private var description: String {
        let steps = timeline.marks.count
        var text = timeline.missedCalls > 0
            ? "The last \(steps) of \(steps + timeline.missedCalls) steps, over \(Format.duration(timeline.duration))"
            : "\(steps == 1 ? "1 step" : "\(steps) steps") over \(Format.duration(timeline.duration))"
        let kinds = AgentToolCategory.describe(timeline.counts)
        if !kinds.isEmpty { text += ": " + kinds }
        text += "."
        if let quiet = timeline.quietFor, quiet >= 60 { text += " Quiet for \(Format.duration(quiet))." }
        return text
    }
}

struct StepLine: View {
    let step: AgentToolCall
    let target: String?
    let now: Date
    /// The step is waiting for your permission rather than running.
    var waiting = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: step.category.symbol)
                .foregroundStyle(step.category.color)
                .frame(width: 14)
            Text(step.toolName)
                .fontWeight(.medium)
                .lineLimit(1)
                .layoutPriority(1)
            if let target, !target.isEmpty {
                Text(target)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if let finished = step.finishedAt {
                Text(step.failed ? "failed " + Format.relative(finished, to: now) : Format.relative(finished, to: now))
                    .foregroundStyle(step.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
                    .fixedSize()
            } else if waiting {
                Text("needs you")
                    .foregroundStyle(.orange)
                    .fixedSize()
            } else {
                Text("running")
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
            }
        }
        .font(.system(.caption, design: .monospaced))
    }
}

/// Five small blocks: as many lit as the change is large, green for the share of lines added and
/// red for the share removed (`DiffBlocks`).
struct DiffBar: View {
    let additions: Int
    let deletions: Int
    var block: CGFloat = 6

    var body: some View {
        let blocks = DiffBlocks(additions: additions, deletions: deletions)
        HStack(spacing: block / 4) {
            ForEach(0..<DiffBlocks.count, id: \.self) { index in
                RoundedRectangle(cornerRadius: block / 4)
                    .fill(index < blocks.added ? AnyShapeStyle(Color.green)
                          : index < blocks.added + blocks.removed ? AnyShapeStyle(Color.red) : AnyShapeStyle(.quaternary))
                    .frame(width: block, height: block)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(additions) lines added, \(deletions) removed")
    }
}

/// What kind of file a path is, at a glance (`FileSymbol`).
struct FileTypeIcon: View {
    let path: String

    var body: some View {
        Image(systemName: FileSymbol.name(for: path))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

/// Lays children out left to right, wrapping onto new lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += lineHeight + spacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + spacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
