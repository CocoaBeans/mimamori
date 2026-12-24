import Foundation

/// How a tool call ended.
public enum StepOutcome: String, Codable, Sendable, Hashable {
    /// Its own end event said it finished.
    case finished
    /// It failed: a command exiting non-zero, or the agent said so.
    case failed
    /// You, or a rule, turned it down.
    case denied
    /// Something else ended it first: its turn or session ended, or you interrupted the agent.
    case interrupted
}

/// One finished tool call, as the Timeline window draws it: what kind, on what, when, for how
/// long and how it ended, and which agent session took it. Kept in `steps.jsonl`.
public struct StepRecord: Codable, Sendable, Hashable {
    /// The worktree's path. The status machine leaves it empty; the app fills it in.
    public var worktree: String
    public var sessionID: String?
    /// The agent's `AgentKind` id, such as "claude".
    public var agent: String
    /// The subagent that took it (Claude Code's `agent_id`); nil for the agent itself.
    public var agentID: String?
    public var callID: String
    public var tool: String
    public var summary: String?
    /// The file it acted on: relative to the worktree once the app has seen it, when inside it.
    public var path: String?
    public var startedAt: Date
    public var finishedAt: Date
    public var outcome: StepOutcome

    /// Long commands are cut, since the log only needs enough to recognize a step.
    public static let maxSummary = 500

    public init(worktree: String = "", sessionID: String?, agent: String, agentID: String?, callID: String, tool: String,
                summary: String?, path: String?, startedAt: Date, finishedAt: Date, outcome: StepOutcome) {
        self.worktree = worktree
        self.sessionID = sessionID
        self.agent = agent
        self.agentID = agentID
        self.callID = callID
        self.tool = tool
        self.summary = summary.map { $0.count > Self.maxSummary ? String($0.prefix(Self.maxSummary)) + "…" : $0 }
        self.path = path
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.outcome = outcome
    }

    public var category: AgentToolCategory { AgentToolCategory(toolName: tool) }

    /// `path` relative to `worktree` when inside it, as steps keep it.
    public static func path(_ path: String, in worktree: String) -> String {
        path.hasPrefix(worktree + "/") ? String(path.dropFirst(worktree.count + 1)) : path
    }
}

/// A turn: when it started and ended, and the first line of its prompt. Written when it starts,
/// with no end, and again when it ends; a reader takes the later one.
public struct TurnRecord: Codable, Sendable, Hashable {
    public var worktree: String
    public var sessionID: String?
    public var agent: String
    public var startedAt: Date
    public var endedAt: Date?
    public var prompt: String?

    public static let maxPrompt = 200

    public init(worktree: String = "", sessionID: String?, agent: String, startedAt: Date, endedAt: Date?, prompt: String?) {
        self.worktree = worktree
        self.sessionID = sessionID
        self.agent = agent
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.prompt = Self.firstLine(of: prompt)
    }

    /// The prompt's first non-empty line, cut to `maxPrompt` characters.
    static func firstLine(of text: String?) -> String? {
        guard let line = text?.split(whereSeparator: \.isNewline).lazy
            .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        return line.count > maxPrompt ? String(line.prefix(maxPrompt)) + "…" : line
    }
}

/// One line of `steps.jsonl`: a step or a turn.
public struct StepLogLine: LoggedRecord, Hashable {
    public var step: StepRecord?
    public var turn: TurnRecord?

    public init(step: StepRecord) { self.step = step }
    public init(turn: TurnRecord) { self.turn = turn }

    public var worktree: String { step?.worktree ?? turn?.worktree ?? "" }

    public var loggedAt: Date { step?.finishedAt ?? turn?.endedAt ?? turn?.startedAt ?? .distantPast }
}

/// The timeline's steps and turns on disk, beside the activity feed.
public typealias StepLog = RecordLog<StepLogLine>
