import Foundation

/// What the iPhone should tell you as the agents change, worked out from two snapshots in a row,
/// as the Mac tells you: an agent needs you, finished a turn, or collides with another.
public enum CompanionAlerts {
    public enum Kind: String, Sendable {
        case needsYou, turnFinished, collision
    }

    public struct Alert: Sendable, Equatable {
        public var kind: Kind
        /// Stable per agent and kind, so a newer alert replaces an older one.
        public var id: String
        public var title: String
        public var body: String
        /// The worktree, to group its alerts.
        public var thread: String
        /// The permission request the notification's Allow and Deny answer; nil for anything the
        /// phone can't answer, such as another agent's prompt or a question.
        public var requestID: String? = nil
        /// Replaces an alert already shown, to add or drop Allow and Deny, without sounding again.
        public var quiet = false
    }

    public struct Changes: Sendable, Equatable {
        public var post: [Alert] = []
        /// Alerts to take back: an agent that no longer needs you.
        public var withdraw: [String] = []

        public init(post: [Alert] = [], withdraw: [String] = []) {
            self.post = post
            self.withdraw = withdraw
        }
    }

    public static func needsYouID(_ agentID: String) -> String { "needs:\(agentID)" }

    /// What changed from `before` to `after`. With no `before`, nothing: the first snapshot after
    /// connecting only sets the baseline, so reopening the app doesn't announce old news.
    public static func changes(from before: [AgentWidgetSnapshot.Agent]?, to after: [AgentWidgetSnapshot.Agent]) -> Changes {
        guard let before else { return Changes() }
        let previous = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let current = Set(after.map(\.id))
        var changes = Changes()
        for agent in after {
            let old = previous[agent.id]
            if agent.state == .needsYou, old?.state != .needsYou || old?.since != agent.since {
                changes.post.append(needsYou(agent))
            } else if agent.state == .needsYou, old?.permissionRequest?.id != agent.permissionRequest?.id {
                // The request to answer came after the agent started waiting, or was settled while
                // it still waits: the same alert, with or without Allow and Deny.
                var alert = needsYou(agent)
                alert.quiet = true
                changes.post.append(alert)
            } else if agent.state != .needsYou, old?.state == .needsYou {
                changes.withdraw.append(needsYouID(agent.id))
            }
            if agent.state == .ready, old?.state == .working || old?.state == .needsYou {
                changes.post.append(alert(.turnFinished, agent, title: "\(agent.agent) finished a turn", detail: agent.task))
            }
            if let collision = agent.collision, old?.collision != collision {
                changes.post.append(alert(.collision, agent, title: collision, detail: nil))
            }
        }
        // An agent that's gone no longer needs you.
        changes.withdraw += previous.keys.filter { !current.contains($0) }.sorted().map(needsYouID)
        return changes
    }

    /// "Claude Code needs permission: Bash", "Codex has a question for you", from the status line.
    private static func needsYou(_ agent: AgentWidgetSnapshot.Agent) -> Alert {
        let status = agent.status
        if let questions = agent.permissionRequest?.questions, let first = questions.first {
            // No Allow or Deny on it: a question is answered on its card, after opening the app.
            let detail = questions.count == 1 ? first.question : "\(first.question) (and \(questions.count - 1) more)"
            return alert(.needsYou, agent, title: "\(agent.agent) has a question for you", detail: detail)
        }
        if let request = agent.permissionRequest {
            var result = alert(.needsYou, agent, title: "\(agent.agent) needs permission: \(request.tool)", detail: request.detail)
            result.requestID = request.id
            if let plan = request.autoAnswer {
                let wait = max(0, Int(plan.at.timeIntervalSince(request.since).rounded()))
                result.body += "\n\(plan.allow ? "Allowing" : "Denying") in \(duration(wait)) unless you answer."
            }
            return result
        }
        if status.hasPrefix("needs permission") {
            let rest = status.dropFirst("needs permission".count).drop { $0 == " " || $0 == "·" }
            let tool = rest.split(separator: " ").first.map(String.init)
            let command = rest.dropFirst(tool?.count ?? 0).trimmingCharacters(in: .whitespaces)
            return alert(.needsYou, agent, title: tool.map { "\(agent.agent) needs permission: \($0)" } ?? "\(agent.agent) needs permission",
                         detail: command.isEmpty ? nil : command)
        }
        if status.hasPrefix("asks: ") {
            return alert(.needsYou, agent, title: "\(agent.agent) has a question for you", detail: String(status.dropFirst("asks: ".count)))
        }
        return alert(.needsYou, agent, title: "\(agent.agent) needs you", detail: status)
    }

    private static func alert(_ kind: Kind, _ agent: AgentWidgetSnapshot.Agent, title: String, detail: String?) -> Alert {
        let id = kind == .needsYou ? needsYouID(agent.id) : "\(kind.rawValue):\(agent.id)"
        let body = [detail, "\(agent.repository) › \(agent.worktree)"].compactMap { $0 }.joined(separator: " · ")
        return Alert(kind: kind, id: id, title: title, body: body, thread: agent.id)
    }

    /// "45 s", "2 min": how long the Mac waits before answering by itself.
    public static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        let minutes = seconds / 60, rest = seconds % 60
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }
}

/// How a notification shows while the app is open. The cards already show what changed, so only
/// who needs you gets a banner and its sound; with haptics on, the other kinds give a tap, as
/// their notifications buzz the iPhone when it's in the background.
public struct CompanionForegroundAlert: Sendable, Equatable {
    /// The iPhone's standard notification haptics.
    public enum Haptic: Sendable, Equatable {
        case success, warning
    }

    public var banner = false
    public var sound = false
    public var haptic: Haptic?

    public init(banner: Bool = false, sound: Bool = false, haptic: Haptic? = nil) {
        self.banner = banner
        self.sound = sound
        self.haptic = haptic
    }

    /// The kind as the notification's `kind` says; `quiet` for one that only adds or drops Allow
    /// and Deny, announced already.
    public static func make(kind: String?, quiet: Bool, haptics: Bool) -> CompanionForegroundAlert {
        if quiet { return CompanionForegroundAlert() }
        switch kind {
        // Its sound buzzes the iPhone already, as iOS's sound settings say.
        case CompanionAlerts.Kind.needsYou.rawValue, answerFailed:
            return CompanionForegroundAlert(banner: true, sound: true)
        case CompanionAlerts.Kind.turnFinished.rawValue:
            return CompanionForegroundAlert(haptic: haptics ? .success : nil)
        case CompanionAlerts.Kind.collision.rawValue:
            return CompanionForegroundAlert(haptic: haptics ? .warning : nil)
        default:
            return CompanionForegroundAlert()
        }
    }

    /// The kind of the notification that says the Mac didn't take an answer.
    public static let answerFailed = "answerFailed"

    /// Taps closer together than this are one: an alert can come both from the Mac and through
    /// iCloud, and several agents can finish at once.
    public static let hapticSpacing: TimeInterval = 2
}
