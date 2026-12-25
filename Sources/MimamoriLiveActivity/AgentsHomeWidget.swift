import MimamoriShared
import SwiftUI
import WidgetKit

// The iPhone's Home Screen widgets: the agents on your Mac at a glance, small and medium. They draw
// what the app last wrote (`AgentsWidgetState`), and say how old it is once nothing keeps it current.

struct AgentsHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AgentsWidgetState.kind, provider: AgentsHomeProvider()) { entry in
            AgentsHomeWidgetView(state: entry.state, now: entry.date)
        }
        .configurationDisplayName("Agents")
        .description("Your coding agents at a glance: who needs you, and what each is doing.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct AgentsHomeEntry: TimelineEntry {
    let date: Date
    let state: AgentsWidgetState?
}

struct AgentsHomeProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgentsHomeEntry {
        AgentsHomeEntry(date: .now, state: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (AgentsHomeEntry) -> Void) {
        let state = AgentsWidgetState.load(from: AgentsWidgetState.container())
        // The gallery shows sample agents until there are some of your own.
        completion(AgentsHomeEntry(date: .now, state: context.isPreview && state?.agents == nil ? .sample : state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AgentsHomeEntry>) -> Void) {
        let now = Date()
        let container = AgentsWidgetState.container()
        guard let container, let state = AgentsWidgetState.load(from: container) else {
            completion(Timeline(entries: [AgentsHomeEntry(date: now, state: nil)], policy: .never))
            return
        }
        var draws = AgentsWidgetDraws.load(from: container)
        draws.add(.init(writtenAt: state.writtenAt, at: now))
        try? draws.write(to: container)
        // The app asks for a new timeline when there's something new to show.
        completion(Timeline(entries: state.drawDates(from: now).map { AgentsHomeEntry(date: $0, state: state) }, policy: .never))
    }
}

struct AgentsHomeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: AgentsWidgetState?
    let now: Date

    private var isCurrent: Bool { state?.isCurrent(at: now) == true }

    /// The colour washing the background: the top agent's, while it's known to be so.
    private var mood: Color {
        guard isCurrent, let featured = state?.agents?.featured else { return .secondary }
        return featured.collision != nil ? .orange : featured.state.tint
    }

    var body: some View {
        content
            .environment(\.clocksStopped, !isCurrent)
            .containerBackground(for: .widget) {
                ZStack {
                    Color(.systemBackground)
                    LinearGradient(colors: [mood.opacity(0.22), mood.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let state, let macName = state.macName {
            if let agents = state.agents, let asOf = state.asOf {
                if let featured = agents.featured {
                    if family == .systemSmall {
                        SmallHomeView(agent: featured, more: agents.total - 1, asOf: isCurrent ? nil : asOf, now: now)
                    } else {
                        MediumHomeView(macName: macName, state: agents, asOf: isCurrent ? nil : asOf, now: now)
                    }
                } else {
                    HomeMessage(symbol: "moon.stars.fill", title: "No agents at work", detail: AsOf.text(asOf, now: now))
                }
            } else {
                HomeMessage(symbol: "eye", title: "Nothing yet", detail: "Open Mimamori to see \(macName)'s agents.")
            }
        } else {
            HomeMessage(symbol: "qrcode", title: "Pair your Mac", detail: "Open Mimamori to see its agents here.")
        }
    }
}

/// The agent on top, big and plain. Once it's old news, when it was so in place of its timer.
private struct SmallHomeView: View {
    let agent: AgentWidgetSnapshot.Agent
    let more: Int
    let asOf: Date?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                StateBadge(state: agent.state, symbol: agent.symbol, collision: agent.collision != nil, size: 32)
                Spacer()
                if more > 0 {
                    Text("+\(more)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .accessibilityLabel("and \(more) more")
                }
            }
            Spacer(minLength: 0)
            Text(agent.worktree)
                .font(.headline)
                .lineLimit(1)
            // One or the other fits; the badge has the agent's symbol already.
            Group {
                if agent.repository.isEmpty {
                    Text(agent.agent)
                } else {
                    RepositoryTag(name: agent.repository, color: agent.repositoryColor)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Group {
                if let asOf {
                    Text("\(agent.state.verb) \(AsOf.moment(asOf, now: now))")
                        .foregroundStyle(.secondary)
                } else {
                    ActivityTimer(agent: agent)
                }
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .widgetURL(agent.link)
    }
}

/// The Mac and its summary over the top agent, with what it's doing, and a line for each of the next.
private struct MediumHomeView: View {
    let macName: String
    let state: AgentsActivityState
    let asOf: Date?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if let asOf {
                        Label(AsOf.text(asOf, now: now), systemImage: "clock")
                    } else {
                        Label(macName, systemImage: "desktopcomputer")
                    }
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer(minLength: 6)
                SummaryText(state: state, more: state.total - state.agents.count)
            }
            .font(.caption.weight(.medium))
            if let featured = state.featured {
                Link(destination: featured.link) { FeaturedRow(agent: featured) }
                ForEach(state.agents.dropFirst()) { agent in
                    Link(destination: agent.link) { OneLineRow(agent: agent) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Nothing to list, and why.
private struct HomeMessage: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .widgetAccentable()
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// When what's shown was so: the time, or the day once that's past.
private enum AsOf {
    static func text(_ date: Date, now: Date) -> String {
        "As of \(day(date, now: now) ?? date.formatted(date: .omitted, time: .shortened))"
    }

    /// After a verb: "Working at 3:40 PM", "Working on Dec 24".
    static func moment(_ date: Date, now: Date) -> String {
        day(date, now: now).map { "on \($0)" } ?? "at \(date.formatted(date: .omitted, time: .shortened))"
    }

    private static func day(_ date: Date, now: Date) -> String? {
        Calendar.current.isDate(date, inSameDayAs: now) ? nil : date.formatted(.dateTime.month(.abbreviated).day())
    }
}

extension AgentsWidgetState {
    /// What the widget gallery shows before there are agents of your own.
    static var sample: AgentsWidgetState {
        let snapshot = AgentWidgetSnapshot.sample
        return AgentsWidgetState(macName: "MacBook Pro", agents: agents(in: snapshot), asOf: snapshot.writtenAt,
                                 currentUntil: .distantFuture)
    }
}
