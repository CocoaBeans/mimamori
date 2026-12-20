import Foundation

/// What a turn timeline's colours and shapes mean, in the order a key lists them: the kinds of
/// step first, then the states a step can be in. The Agents window's key, Help and the Timeline
/// window all list these, so they can't drift apart.
public enum TimelineLegendItem: Hashable, Sendable, Identifiable {
    case kind(AgentToolCategory)
    /// A step still running: its kind's colour, faded.
    case running
    /// A step waiting for your permission: an orange outline that pulses.
    case waiting
    /// A step that failed: red, with a notch cut from its corner.
    case failed

    public var id: String {
        switch self {
        case .kind(let category): "kind." + category.rawValue
        case .running: "running"
        case .waiting: "waiting"
        case .failed: "failed"
        }
    }

    /// Kinds in the order counts describe them (`AgentToolCategory.describe`), then the states.
    public static let all: [TimelineLegendItem] = [
        .kind(.edit), .kind(.command), .kind(.read), .kind(.search), .kind(.web),
        .kind(.subagent), .kind(.question), .kind(.other),
        .running, .waiting, .failed,
    ]

    public var title: String {
        switch self {
        case .kind(let category):
            switch category {
            case .edit: "Edits"
            case .command: "Commands"
            case .read: "Reads"
            case .search: "Searches"
            case .web: "Web lookups"
            case .subagent: "Subagents"
            case .question: "Questions"
            case .other: "Other steps"
            }
        case .running: "Running"
        case .waiting: "Waiting on you"
        case .failed: "Failed"
        }
    }

    /// One plain sentence, for the key's tooltips and VoiceOver.
    public var meaning: String {
        switch self {
        case .kind(let category):
            switch category {
            case .edit: "Writing, editing or deleting a file."
            case .command: "Running a command in a shell."
            case .read: "Reading a file."
            case .search: "Searching or listing files."
            case .web: "Fetching or searching the web, or using a browser."
            case .subagent: "Handing work to a subagent."
            case .question: "Asking you a question."
            case .other: "Any other tool, such as one from an MCP server."
            }
        case .running: "Still running: the kind's colour, faded."
        case .waiting: "Waiting for your permission: an orange outline that pulses."
        case .failed: "Failed, was denied or was interrupted: red, with a notch."
        }
    }

    /// How many of `timeline`'s marks this item covers. A step waiting on you or failed counts
    /// under its kind too, as the tooltip's counts do.
    public func count(in timeline: TurnTimeline) -> Int {
        switch self {
        case .kind(let category): timeline.counts[category] ?? 0
        case .running: timeline.marks.count { $0.running }
        case .waiting: timeline.marks.count { $0.waiting }
        case .failed: timeline.marks.count { $0.failed }
        }
    }
}
