import MimamoriShared
import SwiftUI

/// The Agents window's groups, in its order. Folded groups are remembered by their numbers, so
/// each keeps its own: Waiting on tasks came later.
enum AgentGroup: Int, CaseIterable, Identifiable {
    case needsYou = 0, working = 1, waitingOnTasks = 4, ready = 2, ended = 3

    init(_ agent: AgentWidgetSnapshot.Agent) {
        if agent.collision == nil, agent.card?.waitsOnBackground == true {
            self = .waitingOnTasks
            return
        }
        switch agent.state {
        case .needsYou: self = .needsYou
        case .working, .running: self = .working
        case .ready: self = .ready
        case .ended: self = .ended
        }
    }

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .waitingOnTasks: "Waiting on tasks"
        case .ready: "Ready"
        case .ended: "Ended"
        }
    }

    var tint: Color {
        switch self {
        case .needsYou: .orange
        case .working: .blue
        case .waitingOnTasks: .teal
        case .ready: .green
        case .ended: .secondary
        }
    }

    /// `agents` in their groups, keeping the Mac's order; empty groups left out.
    static func group(_ agents: [AgentWidgetSnapshot.Agent]) -> [(group: AgentGroup, agents: [AgentWidgetSnapshot.Agent])] {
        let byGroup = Dictionary(grouping: agents, by: AgentGroup.init)
        return allCases.compactMap { group in byGroup[group].map { (group, $0) } }
    }
}

/// An agent's card, as the Mac's Agents window draws it: compact, one line under its status, or
/// detailed, with its task, latest steps and the files it touched.
struct AgentCardView: View {
    let agent: AgentWidgetSnapshot.Agent
    let detailed: Bool
    let now: Date
    /// What this phone sent for the agent's permission request, if anything.
    var answer: AnswerState? = nil
    /// A row of a List, which clips it to its section's rounded shape: the card takes that shape
    /// rather than its own, so the section doesn't cut off its corners and border.
    var inList = false
    /// Allow (true) or Deny (false) for the agent's permission request.
    var onAnswer: ((CompanionReply) -> Void)? = nil

    /// A working agent this long without a tool call is probably stuck, or thinking hard.
    private static let quietAfter: TimeInterval = 3 * 60

    private var card: AgentWidgetSnapshot.Card? { agent.card }

    /// Questions to read while you answer them in the agent's own dialog on the Mac.
    private var questionsToRead: [AgentQuestion]? {
        guard agent.state == .needsYou, agent.permissionRequest == nil, let questions = card?.questions,
              !questions.isEmpty else { return nil }
        return questions
    }

    /// The turn's tool calls along its time, up to now while it runs.
    private var timeline: TurnTimeline? {
        guard let card, card.reportsSteps else { return nil }
        // With no turn start known, the strip starts at the first step it has.
        let shown = card.turnStartedAt != nil ? card.turnUnderway || !card.calls.isEmpty : !card.calls.isEmpty
        guard shown else { return nil }
        return TurnTimeline(calls: card.calls, turnStartedAt: card.turnStartedAt, end: card.turnUnderway ? now : agent.since,
                            totalCalls: card.turnUnderway ? card.callsThisTurn : nil, waitingCallID: card.waitingCallID)
    }

    /// With details on, the step list names the running tool, so the status line need not.
    private var statusText: String {
        if detailed, agent.state == .working, card?.reportsSteps == true, card?.calls.isEmpty == false { return "working" }
        // The list under it says what they are.
        if let questions = questionsToRead {
            return questions.count == 1 ? "has a question for you" : "has \(questions.count) questions for you"
        }
        return agent.status
    }

    /// "4 steps", beside the timer while the agent works.
    private var steps: String? {
        guard detailed, agent.state == .working, let count = card?.callsThisTurn, count > 0 else { return nil }
        return count == 1 ? "1 step" : "\(count) steps"
    }

    /// "quiet 4m": how long a working agent has gone without a tool call, once that is a while.
    private func quiet(in timeline: TurnTimeline) -> String? {
        guard agent.state == .working, let quiet = timeline.quietFor, quiet >= Self.quietAfter else { return nil }
        return "quiet \(Format.duration(quiet))"
    }

    /// "turn 4m", "session 1h 12m": a Mac before the card's clocks sends the turn's start only.
    private var clocks: [String] {
        guard let card, card.reportsSteps else { return [] }
        return AgentClockText.parts(turnStartedAt: card.turnStartedAt, turnEndedAt: card.turnEndedAt,
                                    turnUnderway: card.turnUnderway, sessionStartedAt: card.sessionStartedAt,
                                    sessionEndedAt: agent.state == .ended ? agent.since : nil, now: now)
    }

    /// The last tool call, for an agent between turns, when the status line doesn't name it.
    private var lastCall: String? {
        guard agent.state != .working, agent.state != .needsYou, let call = card?.lastCall else { return nil }
        let target = call.summary.map { " " + $0 } ?? ""
        return "last: \(call.toolName)\(target), \(Format.relative(call.finishedAt ?? call.startedAt, to: now))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summary
                .accessibilityElement(children: .combine)
            // Outside the combined element, so VoiceOver reaches its buttons one by one.
            if let request = agent.permissionRequest, let onAnswer {
                PermissionRequestPanel(request: request, agent: agent.agent, answer: answer, onAnswer: onAnswer)
                    .padding(.leading, 38)
            } else if let questions = questionsToRead {
                AskedQuestionsList(questions: questions)
                    .padding(.leading, 38)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, detailed ? 10 : 8)
        .labelStyle(CardLabelStyle())
        .background { CardFrame(tint: tint, inList: inList) }
    }

    /// The card's colour: its state's, or the Waiting on tasks group's teal while it waits on what
    /// it started, so the card matches the group it's listed under.
    private var waitsOnTasks: Bool { AgentGroup(agent) == .waitingOnTasks }
    private var tint: Color { waitsOnTasks ? AgentGroup.waitingOnTasks.tint : agent.state.tint }

    private var summary: some View {
        HStack(alignment: .top, spacing: 10) {
            StateBadge(state: agent.state, symbol: agent.symbol, collision: agent.collision != nil, size: 28,
                       tint: waitsOnTasks ? tint : nil)
            VStack(alignment: .leading, spacing: detailed ? 5 : 3) {
                header
                Text("\(agent.agent) · \(statusText)")
                    .font(.subheadline)
                    .foregroundStyle(agent.state == .needsYou ? agent.state.tint : .primary)
                    .lineLimit(2)
                if let timeline {
                    HStack(spacing: 8) {
                        TurnTimelineStrip(timeline: timeline)
                        if let quiet = quiet(in: timeline) {
                            Label(quiet, systemImage: "hourglass")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .padding(.vertical, 2)
                }
                if let collision = agent.collision {
                    Label(collision, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if detailed {
                    details
                } else {
                    compactFooter
                }
                if detailed, let subagents = card?.subagents, !subagents.isEmpty {
                    CardSubagents(subagents: subagents, now: now)
                }
                if detailed, let commands = card?.commands, !commands.isEmpty {
                    CardCommands(commands: commands, now: now)
                }
                if let others = card?.others, !others.isEmpty {
                    OtherAgents(others: others)
                }
            }
        }
    }

    /// The project and how long it has been at it, then the worktree on a line of its own: a
    /// phone is too narrow for both names beside the timer.
    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let color = agent.repositoryColor {
                    Circle()
                        .fill(color.color)
                        .frame(width: 9, height: 9)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                }
                Text(agent.repository)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let steps {
                    Text(steps)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                StateTimer(agent: agent, tint: waitsOnTasks ? tint : nil, now: now)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.16), in: Capsule())
                    .fixedSize()
            }
            HStack(spacing: 4) {
                Text(agent.worktree)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if agent.others > 0 {
                    Text("+\(agent.others)")
                        .font(.caption2.weight(.bold))
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    /// One line when it fits. Otherwise what the agent is doing gets a line of its own and the
    /// clocks and changes go below it: squeezed beside them, "26 tool calls this turn" wrapped a
    /// word to a line.
    private var compactFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                footerActivity
                Spacer(minLength: 6)
                footerStatus
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) { footerActivity }
                ClocksAndChanges(clocks: clocks, changes: card?.changes, packedRight: true)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// The last call or the turn's count, and subagents and commands still running; one line each.
    @ViewBuilder private var footerActivity: some View {
        if let lastCall {
            Text(lastCall)
                .lineLimit(1)
                .truncationMode(.middle)
        } else if let count = card?.callsThisTurn, card?.reportsSteps == true, count > 0 {
            Text(count == 1 ? "1 tool call this turn" : "\(count) tool calls this turn")
                .lineLimit(1)
        }
        if let running = card?.subagents?.filter({ $0.finishedAt == nil }).count, running > 0 {
            Label(running == 1 ? "1 subagent" : "\(running) subagents", systemImage: AgentToolCategory.subagent.symbol)
                .foregroundStyle(AgentToolCategory.subagent.color)
                .lineLimit(1)
        }
        if let running = card?.commands?.filter({ $0.finishedAt == nil }).count, running > 0 {
            Label("\(running) in the background", systemImage: AgentToolCategory.command.symbol)
                .foregroundStyle(AgentToolCategory.command.color)
                .lineLimit(1)
        }
    }

    /// How long the turn and session have run, and what changed in the worktree.
    @ViewBuilder private var footerStatus: some View {
        AgentClocksLine(parts: clocks)
        if let changes = card?.changes { WorktreeChangeSummary(changes: changes, shrinks: false) }
    }

    @ViewBuilder private var details: some View {
        if let task = agent.task, !task.isEmpty {
            Label {
                Text(task)
                    .lineLimit(2)
            } icon: {
                Image(systemName: "text.bubble")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        if let card {
            let steps = Array(card.calls.suffix(3).reversed())
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(steps) { step in
                        StepLine(step: step, target: step.summary, now: now, waiting: step.id == card.waitingCallID)
                    }
                }
                .padding(.top, 1)
            }
            if !card.files.isEmpty {
                TouchedFileChips(files: card.files)
            }
            ClocksAndChanges(clocks: clocks, changes: card.changes)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
    }
}

/// The card's tinted fill and border: rounded on its own, or the shape of the List section it sits in.
private struct CardFrame: View {
    let tint: Color
    let inList: Bool

    var body: some View {
        if inList {
            ContainerRelativeShape().fill(tint.opacity(0.08))
                .overlay(ContainerRelativeShape().strokeBorder(tint.opacity(0.22)))
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.22)))
        }
    }
}

/// Icon then title, the same wherever the card or a step's row is. In a List (the agent's actions), the automatic
/// style lays labels out as list rows, with a wide icon column and a row's height: the quiet label
/// beside the timeline grew tall, padding the card, and lost its text.
struct CardLabelStyle: LabelStyle {
    var spacing: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            configuration.icon
            configuration.title
        }
    }
}

/// The files touched this turn, flagged ones tinted, with their diffstat bars.
private struct TouchedFileChips: View {
    let files: [AgentWidgetSnapshot.Card.File]
    private static let limit = 6

    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(files.prefix(Self.limit)) { file in
                HStack(spacing: 4) {
                    FileTypeIcon(path: file.path)
                        .imageScale(.small)
                    Text(file.name)
                    if let additions = file.additions, let deletions = file.deletions {
                        DiffBar(additions: additions, deletions: deletions, block: 5)
                    }
                }
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(file.flagged ? AnyShapeStyle(Color.orange.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.6)),
                            in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(file.flagged ? Color.orange : Color.primary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(file.additions.map { "\(file.path), \($0) added, \(file.deletions ?? 0) removed" } ?? file.path)
            }
            if files.count > Self.limit {
                Text("+\(files.count - Self.limit) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
        }
    }
}

/// The clocks and the worktree's changes, on one line when they fit, if need be with the first
/// clock only. Otherwise the changes go on a line of their own, so a long summary can't push the
/// card past the screen's edge.
///
/// Only the last choice shrinks its parts. A line that fits has them whole, and a `ViewThatFits`
/// inside each choice of another multiplied the measuring until it held up scrolling.
private struct ClocksAndChanges: View {
    let clocks: [String]
    let changes: AgentWidgetSnapshot.Card.Changes?
    /// Both on the right, as under a compact card's activity, rather than spread across the line.
    var packedRight = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(clocks)
            line(Array(clocks.prefix(1)))
            VStack(alignment: .leading, spacing: 4) {
                AgentClocks(parts: clocks)
                    .frame(maxWidth: .infinity, alignment: packedRight ? .trailing : .leading)
                if let changes {
                    WorktreeChangeSummary(changes: changes)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder private func line(_ clocks: [String]) -> some View {
        if packedRight {
            HStack(spacing: 8) {
                AgentClocksLine(parts: clocks)
                if let changes { WorktreeChangeSummary(changes: changes, shrinks: false) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            HStack {
                AgentClocksLine(parts: clocks)
                Spacer(minLength: 6)
                if let changes { WorktreeChangeSummary(changes: changes, shrinks: false) }
            }
        }
    }
}

/// "9 changed · 4 to review" plus the flagged count, for the worktree. Where that is too wide it
/// drops the count to review, then the diff bar.
private struct WorktreeChangeSummary: View {
    let changes: AgentWidgetSnapshot.Card.Changes
    /// False in a layout that already chooses what fits: the full summary only.
    var shrinks = true

    private var counts: String {
        changes.toReview < changes.files ? "\(changes.files) changed · \(changes.toReview) to review" : "\(changes.files) changed"
    }

    var body: some View {
        if changes.files == 0 {
            Text("clean")
                .fixedSize()
        } else {
            Group {
                if shrinks {
                    ViewThatFits(in: .horizontal) {
                        summary(counts, bar: true)
                        summary("\(changes.files) changed", bar: true)
                        summary("\(changes.files) changed", bar: false)
                    }
                } else {
                    summary(counts, bar: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private func summary(_ counts: String, bar: Bool) -> some View {
        HStack(spacing: 6) {
            if bar { DiffBar(additions: changes.additions, deletions: changes.deletions) }
            Text(counts)
            if changes.flagged > 0 {
                Label("\(changes.flagged)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .monospacedDigit()
        .fixedSize()
    }

    /// The whole summary, whichever form is shown.
    private var accessibilityText: String {
        var text = "\(counts), \(changes.additions) lines added, \(changes.deletions) removed"
        if changes.flagged > 0 { text += ", \(changes.flagged) flagged" }
        return text
    }
}

/// The other agents in the worktree, one line each.
private struct OtherAgents: View {
    let others: [AgentWidgetSnapshot.Card.Other]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Also here")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(others.enumerated()), id: \.offset) { _, other in
                HStack(spacing: 6) {
                    Image(systemName: other.symbol ?? other.state.symbol)
                        .foregroundStyle(other.state.tint)
                        .frame(width: 14)
                    Text(other.agent)
                        .fontWeight(.medium)
                    Text("·").foregroundStyle(.tertiary)
                    Text(other.status)
                        .foregroundStyle(other.state == .needsYou ? other.state.tint : .secondary)
                        .lineLimit(1)
                }
                .font(.caption)
            }
        }
    }
}

/// "Needs you 2" on a tab of the group's colour; tap it to fold the group away.
struct AgentGroupHeader: View {
    let group: AgentGroup
    let agents: [AgentWidgetSnapshot.Agent]
    let collapsed: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                Text(group.title)
                    .font(.subheadline.weight(.semibold))
                Text("\(agents.count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(group.tint.opacity(0.2), in: Capsule())
                Spacer(minLength: 6)
                if collapsed {
                    HStack(spacing: 3) {
                        ForEach(agents.prefix(8)) { agent in
                            StateBadge(state: agent.state, symbol: agent.symbol, collision: agent.collision != nil, size: 18)
                        }
                    }
                }
            }
            .foregroundStyle(group.tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(group.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(collapsed ? "Show these agents" : "Fold these agents away")
        .accessibilityLabel("\(group.title), \(agents.count == 1 ? "1 agent" : "\(agents.count) agents")")
        .accessibilityValue(collapsed ? "collapsed" : "expanded")
        .accessibilityAddTraits(.isHeader)
    }
}

/// The agent's subagents on its card: kind, task, steps and time, and while one runs its latest step.
private struct CardSubagents: View {
    let subagents: [AgentWidgetSnapshot.Card.Subagent]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(subagents.count == 1 ? "Subagent" : "Subagents")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(subagents) { subagent in
                let running = subagent.finishedAt == nil
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Image(systemName: running ? AgentToolCategory.subagent.symbol : "checkmark.circle")
                            .foregroundStyle(running ? AgentToolCategory.subagent.color : Color.secondary)
                            .frame(width: 14)
                        Text(subagent.title)
                            .fontWeight(.medium)
                        if let description = subagent.description {
                            Text(description)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(subagent.steps == 1 ? "1 step" : "\(subagent.steps) steps")
                            .foregroundStyle(.tertiary)
                        Text(subagent.finishedAt.map { "done in \(Format.duration($0.timeIntervalSince(subagent.startedAt)))" }
                             ?? Format.duration(since: subagent.startedAt, to: now))
                            .foregroundStyle(running ? AnyShapeStyle(AgentToolCategory.subagent.color) : AnyShapeStyle(.tertiary))
                            .monospacedDigit()
                    }
                    if let worktree = subagent.worktree {
                        Label("in its own worktree, \(worktree)", systemImage: "arrow.triangle.branch")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 20)
                    }
                    if running, let step = subagent.lastStep {
                        Text(step)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.leading, 20)
                    }
                }
                .font(.caption)
                .opacity(running ? 1 : 0.6)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The commands the agent runs in the background: what each is for, its time or how it ended.
private struct CardCommands: View {
    let commands: [AgentWidgetSnapshot.Card.Command]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("In the background")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(commands) { command in
                let running = command.finishedAt == nil
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Image(systemName: running ? AgentToolCategory.command.symbol : command.failed ? "xmark.circle" : "checkmark.circle")
                            .foregroundStyle(running ? AgentToolCategory.command.color : command.failed ? Color.red : Color.secondary)
                            .frame(width: 14)
                        Text(command.description ?? command.command ?? "Command")
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(command.outcome ?? Format.duration(since: command.startedAt, to: now))
                            .foregroundStyle(running ? AnyShapeStyle(AgentToolCategory.command.color)
                                             : command.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
                            .monospacedDigit()
                    }
                    if let line = command.command, command.description != nil {
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.leading, 20)
                    }
                }
                .font(.caption)
                .opacity(running ? 1 : 0.6)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// An agent's questions, to read while you answer them in its own dialog on the Mac: each one's
/// text and the options it offers, marked round where one is chosen and square where several may be.
struct AskedQuestionsList: View {
    let questions: [AgentQuestion]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(questions.enumerated()), id: \.offset) { _, question in
                VStack(alignment: .leading, spacing: 3) {
                    if let header = question.header {
                        Text(header)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(question.question)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: question.multiSelect ? "square" : "circle")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.label)
                                    .font(.subheadline)
                                if let description = option.description {
                                    Text(description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(option.description.map { "Option: \(option.label), \($0)" } ?? "Option: \(option.label)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Question: \(question.question)")
            }
            Text("Answer it on the Mac, in the agent's own dialog")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
