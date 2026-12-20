import SwiftUI
import MimamoriShared

/// The key to a turn timeline: each kind's swatch, symbol and name, then the states a step can be
/// in, drawn as `TurnTimelineStrip` draws them. With `timeline`, each line counts its marks there.
struct TimelineLegendView: View {
    var timeline: TurnTimeline? = nil
    /// Each line's meaning under its name, for Help; the popover keeps them in tooltips.
    var showsMeanings = false
    var items: [TimelineLegendItem] = TimelineLegendItem.all

    var body: some View {
        VStack(alignment: .leading, spacing: showsMeanings ? 6 : 4) {
            ForEach(items) { item in
                HStack(alignment: showsMeanings ? .firstTextBaseline : .center, spacing: 8) {
                    TimelineLegendSwatch(item: item)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    symbol(for: item)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                        if showsMeanings {
                            Text(item.meaning)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let timeline {
                        Spacer(minLength: 12)
                        Text("\(item.count(in: timeline))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .help(item.meaning)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityText(for: item))
            }
        }
    }

    @ViewBuilder private func symbol(for item: TimelineLegendItem) -> some View {
        switch item {
        case .kind(let category):
            Image(systemName: category.symbol).foregroundStyle(category.color)
        case .running, .waiting, .failed, .turn, .foldedGap:
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private func accessibilityText(for item: TimelineLegendItem) -> String {
        var text = "\(item.title). \(item.meaning)"
        if let timeline { text += " \(item.count(in: timeline)) in this turn." }
        return text
    }
}

/// One item's mark, as the strip draws it.
struct TimelineLegendSwatch: View {
    let item: TimelineLegendItem
    /// The Timeline window's three greys, rather than the strip's one.
    var separatesGreys = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            switch item {
            case .kind(let category):
                let color = separatesGreys ? category.timelineColor : category.color
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
            case .running:
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(AgentToolCategory.edit.color.opacity(0.6)))
            case .waiting:
                TurnTimelineStrip.drawWaiting(rect, in: &context)
            case .failed:
                context.fill(TurnTimelineStrip.notched(rect), with: .color(.red))
            case .turn:
                context.fill(Path(rect), with: .color(Color.accentColor.opacity(0.14)))
                context.fill(Path(CGRect(x: 0, y: 0, width: 1.5, height: size.height)), with: .color(Color.accentColor.opacity(0.6)))
            case .foldedGap:
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Color.secondary.opacity(0.18)))
                context.draw(Text("⋯").font(.system(size: 8, weight: .bold)), at: CGPoint(x: rect.midX, y: rect.midY))
            }
        }
        .frame(width: 18, height: 8)
        .accessibilityHidden(true)
    }
}
