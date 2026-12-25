import Foundation
import Testing
@testable import MimamoriCore

/// The companion's iCloud records: how they're sealed, and when the Mac writes them.
@Suite("Companion iCloud")
struct CompanionCloudTests {
    typealias Agent = AgentWidgetSnapshot.Agent
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func agent(_ path: String, _ state: AgentWidgetSnapshot.State, status: String = "working · Edit",
               since: Date? = nil, request: String? = nil) -> Agent {
        Agent(worktreePath: path, repository: "mimamori", worktree: (path as NSString).lastPathComponent,
              agent: "Claude Code", state: state, status: status, since: since ?? start,
              permissionRequest: request.map { .init(id: $0, tool: "Bash", detail: "make test", since: start) })
    }

    // MARK: Sealing

    @Test func sealedRecordsOpenWithTheSameSecretAndName() throws {
        let secret = CompanionKey.newSecret()
        let name = CompanionCloud.recordName(.status, pairingID: "phone-1")
        let status = CompanionCloudStatus(writtenAt: start, agents: [agent("/r/a", .needsYou, request: "r1")])
        let sealed = try CompanionCloudSeal(secret: secret).seal(status, recordName: name)
        let opened = try CompanionCloudSeal(secret: secret).open(CompanionCloudStatus.self, from: sealed, recordName: name)
        #expect(opened == status)
    }

    @Test func aSealedPayloadOpensOnlyForItsOwnRecordAndPhone() throws {
        let secret = CompanionKey.newSecret()
        let seal = CompanionCloudSeal(secret: secret)
        let sealed = try seal.seal(Data("hello".utf8), recordName: CompanionCloud.recordName(.status, pairingID: "phone-1"))
        // Moved to another phone's record, or another kind of record.
        #expect(throws: (any Error).self) {
            try seal.open(sealed, recordName: CompanionCloud.recordName(.status, pairingID: "phone-2"))
        }
        #expect(throws: (any Error).self) {
            try seal.open(sealed, recordName: CompanionCloud.recordName(.snapshot, pairingID: "phone-1"))
        }
        // Another pairing's secret.
        #expect(throws: (any Error).self) {
            try CompanionCloudSeal(secret: CompanionKey.newSecret())
                .open(sealed, recordName: CompanionCloud.recordName(.status, pairingID: "phone-1"))
        }
        // Tampered with.
        var tampered = sealed
        tampered[tampered.count / 2] ^= 1
        #expect(throws: (any Error).self) {
            try seal.open(tampered, recordName: CompanionCloud.recordName(.status, pairingID: "phone-1"))
        }
    }

    @Test func theSameContentSealsDifferentlyEachTime() throws {
        let seal = CompanionCloudSeal(secret: CompanionKey.newSecret())
        let first = try seal.seal(Data("same".utf8), recordName: "Status-p")
        let second = try seal.seal(Data("same".utf8), recordName: "Status-p")
        #expect(first != second)
    }

    @Test func alertNamesAreNewEachTime() {
        let first = CompanionCloud.newAlertName(pairingID: "p")
        #expect(first.hasPrefix("Alert-p-"))
        #expect(first != CompanionCloud.newAlertName(pairingID: "p"))
    }

    @Test func anAnswerSaysWhichPhoneGaveItAndOpensOnlyForThatPhone() throws {
        let name = CompanionCloud.newAnswerName(pairingID: "phone-1")
        #expect(CompanionCloud.isAnswer(name, from: "phone-1"))
        #expect(!CompanionCloud.isAnswer(name, from: "phone"))
        #expect(!CompanionCloud.isAnswer(CompanionCloud.newAlertName(pairingID: "phone-1"), from: "phone-1"))

        let secret = CompanionKey.newSecret()
        let answer = CompanionCloudAnswer(answer: .init(requestID: "r1", allow: false), writtenAt: start)
        let sealed = try CompanionCloudSeal(secret: secret).seal(answer, recordName: name)
        #expect(try CompanionCloudSeal(secret: secret).open(CompanionCloudAnswer.self, from: sealed, recordName: name) == answer)
        // Another phone's key, or renamed as another phone's answer.
        #expect(throws: (any Error).self) {
            try CompanionCloudSeal(secret: CompanionKey.newSecret()).open(CompanionCloudAnswer.self, from: sealed, recordName: name)
        }
        let renamed = CompanionCloud.newAnswerName(pairingID: "phone-2")
        #expect(throws: (any Error).self) {
            try CompanionCloudSeal(secret: secret).open(CompanionCloudAnswer.self, from: sealed, recordName: renamed)
        }
    }

    @Test func aLiveActivityRecordSaysWhichPhoneWroteItAndOpensOnlyForThatPhone() throws {
        let name = CompanionCloud.recordName(.liveActivity, pairingID: "phone-1")
        #expect(name == "LiveActivity-phone-1")
        #expect(CompanionCloud.isLiveActivity(name, from: "phone-1"))
        #expect(!CompanionCloud.isLiveActivity(name, from: "phone"))
        #expect(!CompanionCloud.isLiveActivity(CompanionCloud.recordName(.status, pairingID: "phone-1"), from: "phone-1"))

        let secret = CompanionKey.newSecret()
        let liveActivity = CompanionMessage.LiveActivity(token: Data([0xAB, 0x01]), bundleID: "com.example.Companion",
                                                         environment: "development", teamID: "TEAM123456",
                                                         startedAt: start, inFront: false)
        let record = CompanionCloudLiveActivity(liveActivity: liveActivity, writtenAt: start)
        let sealed = try CompanionCloudSeal(secret: secret).seal(record, recordName: name)
        #expect(try CompanionCloudSeal(secret: secret).open(CompanionCloudLiveActivity.self, from: sealed, recordName: name) == record)
        // Another phone's key, or renamed as another phone's record.
        #expect(throws: (any Error).self) {
            try CompanionCloudSeal(secret: CompanionKey.newSecret()).open(CompanionCloudLiveActivity.self, from: sealed, recordName: name)
        }
        #expect(throws: (any Error).self) {
            try CompanionCloudSeal(secret: secret).open(CompanionCloudLiveActivity.self, from: sealed,
                                                        recordName: CompanionCloud.recordName(.liveActivity, pairingID: "phone-2"))
        }
    }

    @Test func aLiveActivityRecordCountsOnlyIfNewerThanWhatTheMacHas() {
        var phone = CompanionPairings.Phone(id: "phone-1", name: "iPhone", pairedAt: start)
        #expect(phone.takesCloudLiveActivity(writtenAt: start))
        phone.liveActivitySaidAt = start.addingTimeInterval(60)
        #expect(!phone.takesCloudLiveActivity(writtenAt: start))
        #expect(!phone.takesCloudLiveActivity(writtenAt: start.addingTimeInterval(60)))
        #expect(phone.takesCloudLiveActivity(writtenAt: start.addingTimeInterval(61)))
    }

    // MARK: Schedule

    @Test func theFirstUpdateWritesEverythingButAnnouncesNothing() {
        var schedule = CompanionCloudSchedule()
        let writes = schedule.update([agent("/r/a", .needsYou, request: "r1"), agent("/r/b", .working)], now: start)
        #expect(writes.status?.map(\.id) == ["/r/a"])
        #expect(writes.alerts.isEmpty)
        #expect(writes.snapshotAt == start)
    }

    @Test func anAgentStartingToNeedYouWritesTheStatusAndAnAlertAtOnce() {
        var schedule = CompanionCloudSchedule()
        _ = schedule.update([agent("/r/a", .working)], now: start)
        let later = start.addingTimeInterval(5)
        let writes = schedule.update([agent("/r/a", .needsYou, status: "needs permission · Bash", since: later, request: "r1")],
                                     now: later)
        #expect(writes.status?.map(\.id) == ["/r/a"])
        #expect(writes.alerts.map(\.title) == ["Claude Code needs permission: Bash"])
        #expect(writes.alerts.first?.requestID == "r1")
    }

    @Test func aRequestAnsweredOnTheMacUpdatesTheStatusWithoutAnAlert() {
        var schedule = CompanionCloudSchedule()
        _ = schedule.update([agent("/r/a", .needsYou, request: "r1")], now: start)
        let writes = schedule.update([agent("/r/a", .working, since: start.addingTimeInterval(3))], now: start.addingTimeInterval(3))
        #expect(writes.status == [])
        #expect(writes.alerts.isEmpty)
    }

    @Test func workAloneWaitsForTheSnapshotAndLeavesTheStatus() {
        var schedule = CompanionCloudSchedule()
        let first = [agent("/r/a", .working)]
        _ = schedule.update(first, now: start)
        schedule.wroteSnapshot(first, at: start)
        let writes = schedule.update([agent("/r/a", .working, status: "working · Bash")], now: start.addingTimeInterval(10))
        #expect(writes.status == nil)
        #expect(writes.alerts.isEmpty)
        #expect(writes.snapshotAt == start.addingTimeInterval(60))
    }

    @Test func nothingChangedNothingWritten() {
        var schedule = CompanionCloudSchedule()
        let agents = [agent("/r/a", .working)]
        _ = schedule.update(agents, now: start)
        schedule.wroteSnapshot(agents, at: start)
        #expect(schedule.update(agents, now: start.addingTimeInterval(120)) == .init())
    }

    @Test func aSnapshotLongAfterTheLastIsDueAtOnce() {
        var schedule = CompanionCloudSchedule()
        _ = schedule.update([agent("/r/a", .working)], now: start)
        schedule.wroteSnapshot([agent("/r/a", .working)], at: start)
        let later = start.addingTimeInterval(600)
        #expect(schedule.update([agent("/r/a", .ready)], now: later).snapshotAt == later)
    }

    @Test func afterAFailureTheStatusAndSnapshotAreWrittenAgainButAlertsAreNot() {
        var schedule = CompanionCloudSchedule()
        _ = schedule.update([agent("/r/a", .working)], now: start)
        let needs = [agent("/r/a", .needsYou, since: start.addingTimeInterval(1), request: "r1")]
        #expect(schedule.update(needs, now: start.addingTimeInterval(1)).alerts.count == 1)
        schedule.forgetWrites()
        let again = schedule.update(needs, now: start.addingTimeInterval(31))
        #expect(again.status?.map(\.id) == ["/r/a"])
        #expect(again.alerts.isEmpty)
        #expect(again.snapshotAt != nil)
    }

    // MARK: Reading on the phone

    @Test func aNewerStatusUpdatesTheSnapshotsUrgentAgents() {
        let snapshot = AgentWidgetSnapshot(writtenAt: start, agents: [
            agent("/r/a", .working), agent("/r/b", .needsYou, request: "old"), agent("/r/c", .ready),
        ])
        let later = start.addingTimeInterval(20)
        let status = CompanionCloudStatus(writtenAt: later, agents: [
            agent("/r/a", .needsYou, since: later, request: "r1"), agent("/r/d", .needsYou, request: "r2"),
        ])
        let shown = status.applied(to: snapshot)
        #expect(shown.agents.map(\.id) == ["/r/a", "/r/b", "/r/c", "/r/d"])
        #expect(shown.agents.map { $0.permissionRequest?.id } == ["r1", nil, nil, "r2"])
        #expect(shown.agents[0].state == .needsYou)
        #expect(shown.writtenAt == start)
    }

    @Test func anOlderStatusLeavesTheSnapshotAlone() {
        let snapshot = AgentWidgetSnapshot(writtenAt: start, agents: [agent("/r/a", .needsYou, request: "r1")])
        let status = CompanionCloudStatus(writtenAt: start.addingTimeInterval(-5), agents: [])
        #expect(status.applied(to: snapshot) == snapshot)
    }

    @Test func collisionsAndRequestsAreUrgentToo() {
        var colliding = agent("/r/a", .working)
        colliding.collision = "Codex and Claude Code both edited PLAN.md"
        #expect(CompanionCloudSchedule.isUrgent(colliding))
        #expect(CompanionCloudSchedule.isUrgent(agent("/r/b", .working, request: "r2")))
        #expect(!CompanionCloudSchedule.isUrgent(agent("/r/c", .ready)))
    }
}
