import Foundation

/// What the status board's page reads: the widgets' snapshot, trimmed to what the page draws, with
/// the Mac's clock so the page counts elapsed times from it rather than from the iPad's.
///
/// It leaves out each agent's worktree path, which names the home folder, and what only the
/// companion gets (the card and the permission request). Tasks and steps come only when the
/// snapshot has them, so the setting that keeps them on the Mac holds here too.
public struct StatusBoardPayload: Codable, Sendable, Equatable {
    /// The latest steps the page lists for an agent.
    public static let maxSteps = 4

    public var serverNow: Date
    public var writtenAt: Date
    public var mimamoriRunning: Bool
    public var agents: [Agent]

    public struct Agent: Codable, Sendable, Equatable {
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

        public init(_ agent: AgentWidgetSnapshot.Agent) {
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
        }
    }

    public init(snapshot: AgentWidgetSnapshot, now: Date = Date()) {
        serverNow = now
        writtenAt = snapshot.writtenAt
        mimamoriRunning = snapshot.mimamoriRunning
        agents = snapshot.agents.map(Agent.init)
    }

    /// One line of JSON, dates in seconds since 1970 as the page reads them.
    public func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> StatusBoardPayload {
        try decoder.decode(StatusBoardPayload.self, from: data)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}
