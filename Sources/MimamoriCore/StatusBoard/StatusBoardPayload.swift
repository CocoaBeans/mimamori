import Foundation

/// What the status board's page reads: the agents' snapshot, trimmed to what the page draws, with
/// the Mac's clock so the page counts elapsed times from it rather than from the iPad's.
///
/// It leaves out each agent's worktree path, which names the home folder, and names the agent by
/// an id made from it instead (`StatusBoardAgentID`). Cards and the waiting request come when the
/// snapshot has them, as the iPhone's does while a page is open. Tasks, steps and what cards show
/// of them come only when the snapshot has them, so the setting that keeps them on the Mac holds
/// here too.
public struct StatusBoardPayload: Codable, Sendable, Equatable {
    /// The latest steps the page lists for an agent.
    public static let maxSteps = 4

    public var serverNow: Date
    public var writtenAt: Date
    public var mimamoriRunning: Bool
    public var agents: [Agent]

    public struct Agent: Codable, Sendable, Equatable {
        /// Names the agent in `actions/<id>`.
        public var id: String
        public var repository: String
        public var repositoryColor: RepositoryColor?
        public var worktree: String
        public var agent: String
        public var state: AgentWidgetSnapshot.State
        public var status: String
        public var since: Date
        public var task: String?
        public var steps: [AgentWidgetSnapshot.Step]
        public var others: Int
        public var collision: String?
        /// What the iPhone's card adds; nil when the snapshot has none.
        public var card: AgentWidgetSnapshot.Card?
        /// The request waiting for an answer, which the page shows; nil while none waits, or
        /// Mimamori doesn't answer requests.
        public var permissionRequest: AgentWidgetSnapshot.PermissionRequest?

        public init(_ agent: AgentWidgetSnapshot.Agent, key: String) {
            id = StatusBoardAgentID.make(for: agent.worktreePath, key: key)
            repository = agent.repository
            repositoryColor = agent.repositoryColor
            worktree = agent.worktree
            self.agent = agent.agent
            state = agent.state
            status = agent.status
            since = agent.since
            task = agent.task
            steps = Array(agent.steps.prefix(StatusBoardPayload.maxSteps))
            others = agent.others
            collision = agent.collision
            card = agent.card
            permissionRequest = agent.permissionRequest
        }
    }

    /// The page's view of `snapshot`, its agents named under the board's `key`.
    public init(snapshot: AgentWidgetSnapshot, key: String, now: Date = Date()) {
        serverNow = now
        writtenAt = snapshot.writtenAt
        mimamoriRunning = snapshot.mimamoriRunning
        agents = snapshot.agents.map { Agent($0, key: key) }
    }

    /// One line of JSON, dates in seconds since 1970 as the page reads them.
    public func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> StatusBoardPayload {
        try decoder.decode(StatusBoardPayload.self, from: data)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}

/// An agent's list of actions, for the page: `AgentActions` as the iPhone gets them, named by the
/// agent's id rather than its worktree path.
public struct StatusBoardActions: Codable, Sendable, Equatable {
    public var id: String
    public var agent: String
    /// Newest first, each turn's steps newest first.
    public var turns: [AgentActions.Turn]
    public var waitingCallID: String?
    public var subagentTitles: [String: String]?

    public init(_ actions: AgentActions, key: String) {
        id = StatusBoardAgentID.make(for: actions.worktreePath, key: key)
        agent = actions.agent
        turns = actions.turns
        waitingCallID = actions.waitingCallID
        subagentTitles = actions.subagentTitles
    }

    /// One line of JSON, dates in seconds since 1970, as the payload's.
    public func encoded() throws -> Data {
        try StatusBoardPayload.encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> StatusBoardActions {
        try StatusBoardPayload.decoder.decode(StatusBoardActions.self, from: data)
    }
}
