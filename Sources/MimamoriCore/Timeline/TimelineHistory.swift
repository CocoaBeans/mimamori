import Foundation

/// One step on the Timeline window's tracks: a call from the step log, or one still open.
public struct TimelineStep: Sendable, Hashable, Identifiable {
    /// Its lane's and its call's: an agent's call ids may come from its model, and two sessions'
    /// can be the same.
    public var id: String { laneID + " " + callID }
    public var callID: String
    public var laneID: String
    /// The subagent that took it; nil for the agent itself.
    public var agentID: String?
    public var tool: String
    public var summary: String?
    public var path: String?
    public var startedAt: Date
    /// Nil while it runs.
    public var finishedAt: Date?
    /// Nil while it runs.
    public var outcome: StepOutcome?
    /// Waiting for your permission.
    public var waiting: Bool

    public var category: AgentToolCategory { AgentToolCategory(toolName: tool) }
    public var isRunning: Bool { finishedAt == nil }
    /// Failed, denied or interrupted: drawn red, as the key says.
    public var didFail: Bool { outcome.map { $0 != .finished } ?? false }

    /// Where it ends on the tracks: now, for one still running.
    public func end(now: Date) -> Date { finishedAt ?? max(now, startedAt) }
}

/// A turn: from its prompt to its end, or still going.
public struct TimelineTurn: Sendable, Hashable, Identifiable {
    public var laneID: String
    public var startedAt: Date
    public var endedAt: Date?
    public var prompt: String?
    public var id: String { laneID + "@" + String(startedAt.timeIntervalSince1970) }

    public func end(now: Date) -> Date { endedAt ?? max(now, startedAt) }
}

/// One agent session's lane, with its subagents' rows under it.
public struct TimelineLane: Sendable, Hashable, Identifiable {
    public var id: String
    /// The agent's `AgentKind` id.
    public var agent: String
    public var sessionID: String?
    /// Subagents in the order they first took a step.
    public var subagents: [String]

    /// A session's lane, or the agent's when its hooks name no session.
    public static func id(session: String?, agent: String) -> String {
        session.map { "session:" + $0 } ?? "agent:" + agent
    }
}

/// A call still open, as an agent's status holds it: not in the step log until it ends.
public struct TimelineLiveCall: Sendable, Hashable {
    public var sessionID: String?
    public var agent: String
    public var call: AgentToolCall
    public var waiting: Bool

    public init(sessionID: String?, agent: String, call: AgentToolCall, waiting: Bool) {
        self.sessionID = sessionID
        self.agent = agent
        self.call = call
        self.waiting = waiting
    }
}

/// The turn a session is in now, as its status holds it. The step log may have no start of it: an
/// agent that carries on after a stop hook, or that Mimamori joined midway, sends no prompt.
public struct TimelineLiveTurn: Sendable, Hashable {
    public var sessionID: String?
    public var agent: String
    public var startedAt: Date
    public var prompt: String?

    public init(sessionID: String?, agent: String, startedAt: Date, prompt: String? = nil) {
        self.sessionID = sessionID
        self.agent = agent
        self.startedAt = startedAt
        self.prompt = TurnRecord.firstLine(of: prompt)
    }
}

/// A worktree's agent history for the Timeline window: lanes, steps and turns, from the step log
/// and the calls and turns still open, and its snapshots.
public struct TimelineHistory: Sendable, Equatable {
    /// In the order their first step or turn came.
    public private(set) var lanes: [TimelineLane] = []
    /// Oldest first.
    public private(set) var steps: [TimelineStep] = []
    /// Oldest first.
    public private(set) var turns: [TimelineTurn] = []
    /// Oldest first, the start marker among them.
    public private(set) var snapshots: [SnapshotRecord] = []
    /// When finished steps ran and snapshots were taken, with quiets too short to fold already
    /// joined: a week of steps makes a few dozen stretches, not thousands to merge on every redraw.
    private(set) var settledBusy: [ClosedRange<Date>] = []
    /// Steps still running, whose ends move with now.
    private(set) var runningSteps: [TimelineStep] = []
    /// The longest a finished step ran, which bounds how far back one can still cover a moment.
    private(set) var longestSettled: TimeInterval = 0

    /// `inTurn`: the turns sessions are in now. A turn left open in any other lane, its end never
    /// told (Mimamori quit before it came), ends at the lane's last step.
    public init(lines: [StepLogLine], live: [TimelineLiveCall] = [], snapshots: [SnapshotRecord] = [],
                inTurn: [TimelineLiveTurn] = []) {
        self.snapshots = snapshots.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        var seenSteps = Set<String>()
        var laneOrder: [String] = []
        var lanesByID: [String: TimelineLane] = [:]
        var firstSeen: [String: Date] = [:]

        func lane(session: String?, agent: String, at date: Date) -> String {
            let id = TimelineLane.id(session: session, agent: agent)
            if lanesByID[id] == nil {
                lanesByID[id] = TimelineLane(id: id, agent: agent, sessionID: session, subagents: [])
                laneOrder.append(id)
            }
            firstSeen[id] = min(firstSeen[id] ?? date, date)
            return id
        }

        var turnRecords: [TurnRecord] = []
        for line in lines {
            if let step = line.step,
               seenSteps.insert(TimelineLane.id(session: step.sessionID, agent: step.agent) + " " + step.callID).inserted {
                let laneID = lane(session: step.sessionID, agent: step.agent, at: step.startedAt)
                steps.append(TimelineStep(callID: step.callID, laneID: laneID, agentID: step.agentID, tool: step.tool,
                                          summary: step.summary, path: step.path, startedAt: step.startedAt,
                                          finishedAt: step.finishedAt, outcome: step.outcome, waiting: false))
            }
            if let turn = line.turn {
                _ = lane(session: turn.sessionID, agent: turn.agent, at: turn.startedAt)
                turnRecords.append(turn)
            }
        }
        // A call still open has no line yet; one that has ended since takes its line.
        for open in live
        where seenSteps.insert(TimelineLane.id(session: open.sessionID, agent: open.agent) + " " + open.call.id).inserted {
            let laneID = lane(session: open.sessionID, agent: open.agent, at: open.call.startedAt)
            steps.append(TimelineStep(callID: open.call.id, laneID: laneID, agentID: open.call.agentID, tool: open.call.toolName,
                                      summary: open.call.summary, path: open.call.filePath, startedAt: open.call.startedAt,
                                      finishedAt: nil, outcome: nil, waiting: open.waiting))
        }
        steps.sort { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
        for step in steps {
            guard let agentID = step.agentID, var lane = lanesByID[step.laneID], !lane.subagents.contains(agentID) else { continue }
            lane.subagents.append(agentID)
            lanesByID[step.laneID] = lane
        }
        runningSteps = steps.filter(\.isRunning)
        longestSettled = steps.reduce(0) { longest, step in
            max(longest, step.finishedAt.map { $0.timeIntervalSince(step.startedAt) } ?? 0)
        }
        let settled = steps.compactMap { step in step.finishedAt.map { step.startedAt...max($0, step.startedAt) } }
        settledBusy = TimelineScale.merge(settled + self.snapshots.map { $0.date...$0.date }, within: TimelineScale.foldAfter)
        turns = Self.mergeTurns(turnRecords)
        // A lane with a call still open is in a turn, whatever its status says.
        var busyLanes = Set(runningSteps.map(\.laneID))
        for current in inTurn {
            let laneID = lane(session: current.sessionID, agent: current.agent, at: current.startedAt)
            busyLanes.insert(laneID)
            // One the log has open already is this one, begun at its prompt.
            guard !turns.contains(where: { $0.laneID == laneID && $0.endedAt == nil }) else { continue }
            turns.append(TimelineTurn(laneID: laneID, startedAt: current.startedAt, endedAt: nil, prompt: current.prompt))
        }
        turns.sort { ($0.startedAt, $0.laneID) < ($1.startedAt, $1.laneID) }
        for index in turns.indices where turns[index].endedAt == nil && !busyLanes.contains(turns[index].laneID) {
            let turn = turns[index]
            let lastStep = steps.last { $0.laneID == turn.laneID && $0.startedAt >= turn.startedAt }
            turns[index].endedAt = max(turn.startedAt, lastStep?.finishedAt ?? turn.startedAt)
        }
        lanes = laneOrder.compactMap { lanesByID[$0] }
            .sorted { (firstSeen[$0.id] ?? .distantFuture) < (firstSeen[$1.id] ?? .distantFuture) }
    }

    /// Each turn once: a turn's end replaces its start in its lane, and one whose end never came
    /// ends where the lane's next turn begins.
    static func mergeTurns(_ records: [TurnRecord]) -> [TimelineTurn] {
        var byLane: [String: [TimelineTurn]] = [:]
        // Starts before ends at the same moment, so an end finds its start.
        let ordered = records.sorted { a, b in
            let at = a.endedAt ?? a.startedAt, bt = b.endedAt ?? b.startedAt
            return at != bt ? at < bt : (a.endedAt == nil && b.endedAt != nil)
        }
        for record in ordered {
            let laneID = TimelineLane.id(session: record.sessionID, agent: record.agent)
            var lane = byLane[laneID] ?? []
            if let ended = record.endedAt {
                // The end names the turn's start, which hooks may have moved back since it began.
                if let index = lane.lastIndex(where: { $0.endedAt == nil && $0.startedAt <= ended }) {
                    lane[index].endedAt = ended
                    lane[index].startedAt = min(lane[index].startedAt, record.startedAt)
                    if lane[index].prompt == nil { lane[index].prompt = record.prompt }
                } else {
                    lane.append(TimelineTurn(laneID: laneID, startedAt: record.startedAt, endedAt: ended, prompt: record.prompt))
                }
            } else {
                if let last = lane.indices.last, lane[last].endedAt == nil {
                    lane[last].endedAt = record.startedAt
                }
                lane.append(TimelineTurn(laneID: laneID, startedAt: record.startedAt, endedAt: nil, prompt: record.prompt))
            }
            byLane[laneID] = lane
        }
        return byLane.values.flatMap { $0 }.sorted { ($0.startedAt, $0.laneID) < ($1.startedAt, $1.laneID) }
    }

    public var isEmpty: Bool { steps.isEmpty && turns.isEmpty && snapshots.isEmpty }

    /// When the history begins: its first step, turn or snapshot.
    public var start: Date? {
        [steps.first?.startedAt, turns.first?.startedAt, snapshots.first?.date].compactMap { $0 }.min()
    }

    /// The latest turn, for opening zoomed to it.
    public var latestTurn: TimelineTurn? { turns.max { $0.startedAt < $1.startedAt } }

    /// The turn of `laneID` that `date` falls in.
    public func turn(in laneID: String, at date: Date, now: Date) -> TimelineTurn? {
        turns.last { $0.laneID == laneID && $0.startedAt <= date && date <= $0.end(now: now) }
    }

    /// The stretches when a step ran, and the moments of snapshots, for folding the gaps between.
    public func busy(now: Date) -> [ClosedRange<Date>] {
        settledBusy + runningSteps.map { $0.startedAt...$0.end(now: now) }
    }
}
