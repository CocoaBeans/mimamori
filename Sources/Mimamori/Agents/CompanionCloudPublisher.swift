import CloudKit
import Foundation
import MimamoriCore
import Security

/// Writes paired phones' records in iCloud (`CompanionCloud`), for a phone away from home: each
/// phone's status and alerts as soon as `CompanionCloudSchedule` says, and its snapshot when it's
/// due, all sealed with that phone's secret, in one request for every phone. While a request
/// waits, it also looks for the phones' answers every few seconds, and while the Mac pushes Live
/// Activities and a phone isn't connected, for where that phone says to push, every half minute.
///
/// A copy of Mimamori that isn't signed for the container, as one signed ad hoc, never touches
/// CloudKit, which would stop the app.
@MainActor
final class CompanionCloudPublisher {
    /// A phone's alerts kept in iCloud; older ones are deleted as new ones come.
    private static let alertsKept = 10
    /// An alert that couldn't be written in this long is old news, and is dropped.
    private static let alertsExpireAfter: TimeInterval = 10 * 60
    private static let retryAfter: TimeInterval = 30
    /// How often to look for answers while a request waits: well inside Claude Code's 590 s.
    private static let answersEvery: TimeInterval = 2
    /// An answer older than this was for a request long gone, as Claude Code waits 590 s at most.
    private static let answersExpireAfter: TimeInterval = 10 * 60
    /// How often to look for a phone's Live Activity record while it's away: a Live Activity it
    /// starts there shows what iCloud had until the Mac's first push.
    private static let liveActivitiesEvery: TimeInterval = 30

    /// Whether this copy is signed with the container's entitlement, so CloudKit may be used.
    static let isAvailable: Bool = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil)
        else { return false }
        return (value as? [String])?.contains(CompanionCloud.containerID) == true
    }()

    /// What keeps the records from being written, in a sentence; nil once a write succeeds.
    var onProblem: ((String?) -> Void)?
    /// Phones connected to the Mac now, by pairing id: they hear of changes over the connection,
    /// so no alert is made for them, which would tell you twice, and say where to push there.
    var connected: Set<String> = [] {
        didSet { if connected != oldValue { poll() } }
    }
    /// Whether the Mac pushes Live Activities, so a phone away from home's record is worth reading.
    var readsLiveActivities = false {
        didSet { if readsLiveActivities != oldValue { poll() } }
    }
    /// Where a phone away from home said to push its Live Activity, with the pairing whose key
    /// sealed it.
    var onLiveActivity: ((CompanionCloudLiveActivity, _ pairingID: String) -> Void)?
    /// A phone's answer from iCloud, with the pairing whose key sealed it; for the controller to
    /// check and settle, as an answer over the connection.
    var onAnswer: ((CompanionMessage.Answer, _ pairingID: String) -> Void)?

    private struct Phone {
        let seal: CompanionCloudSeal
        /// The kinds of alert it tells you of; nil for all.
        var alertKinds: Set<String>?
        var schedule = CompanionCloudSchedule()
        /// Its alerts' names, oldest first.
        var alerts: [String] = []
    }

    private var phones: [String: Phone] = [:]
    /// The agents last heard of; nil until the first update, so a phone added at launch doesn't
    /// get an empty snapshot before the agents are known.
    private var latest: [AgentWidgetSnapshot.Agent]?
    private var saving: [String: Pending] = [:]
    private var deleting: Set<String> = []
    private var writing = false
    private var zoneReady = false
    private var snapshotDue: Date?
    private var snapshotTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var accountObserver: NSObjectProtocol?
    private var answerPoll: Task<Void, Never>?
    /// How often `answerPoll` looks now, and whether a request waits for an answer.
    private var pollEvery: TimeInterval?
    private var answersWaiting = false
    /// Where the last look at the zone left off, archived, so the next sees only what's new.
    private var zoneToken: Data?

    init() {
        guard Self.isAvailable else { return }
        // Signed in to another account, or out and back: the zone may be gone, and everything is
        // written again.
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.accountChanged() }
        }
    }

    /// The phones to write for, with their secrets. A phone that joins gets everything at once.
    func setPhones(_ keys: [CompanionKey], alertKinds: [String: Set<String>] = [:]) {
        guard Self.isAvailable else { return }
        let ids = Set(keys.map(\.identity))
        phones = phones.filter { ids.contains($0.key) }
        for key in keys {
            if phones[key.identity] == nil {
                phones[key.identity] = Phone(seal: CompanionCloudSeal(secret: key.secret))
            }
            phones[key.identity]?.alertKinds = alertKinds[key.identity]
        }
        if phones.isEmpty {
            stop()
        } else if let latest {
            update(latest)
        }
        poll()
    }

    /// The agents as they are now.
    func update(_ agents: [AgentWidgetSnapshot.Agent]) {
        latest = agents
        guard !phones.isEmpty else { return }
        let now = Date()
        var due: Date?
        for id in phones.keys.sorted() {
            guard var phone = phones[id] else { continue }
            let writes = phone.schedule.update(agents, now: now)
            if let status = writes.status {
                queue(.status, CompanionCloud.recordName(.status, pairingID: id), CompanionCloudStatus(writtenAt: now, agents: status),
                      phone: id, seal: phone.seal)
            }
            for alert in writes.alerts where !connected.contains(id) && phone.alertKinds?.contains(alert.kind.rawValue) != false {
                let name = CompanionCloud.newAlertName(pairingID: id)
                queue(.alert, name, CompanionCloudAlert(alert, postedAt: now), phone: id, seal: phone.seal)
                phone.alerts.append(name)
            }
            if phone.alerts.count > Self.alertsKept {
                deleting.formUnion(phone.alerts.prefix(phone.alerts.count - Self.alertsKept))
                phone.alerts.removeFirst(phone.alerts.count - Self.alertsKept)
            }
            if let at = writes.snapshotAt { due = min(due ?? at, at) }
            phones[id] = phone
        }
        write()
        if let due { scheduleSnapshot(at: due) }
        lookForAnswers(agents.contains { $0.permissionRequest != nil })
    }

    /// A phone was unpaired: its records go, so nothing of it stays in iCloud.
    func forget(_ pairingID: String) {
        guard Self.isAvailable else { return }
        let alerts = phones.removeValue(forKey: pairingID)?.alerts ?? []
        saving = saving.filter { $0.value.phone != pairingID }
        deleting.formUnion(alerts)
        deleting.insert(CompanionCloud.recordName(.status, pairingID: pairingID))
        deleting.insert(CompanionCloud.recordName(.snapshot, pairingID: pairingID))
        deleting.insert(CompanionCloud.recordName(.liveActivity, pairingID: pairingID))
        write()
    }

    /// The companion is off: nothing more is written. What's there stays, with its time, so a
    /// phone can say how old it is.
    func stop() {
        phones.removeAll()
        saving.removeAll()
        snapshotTask?.cancel()
        snapshotTask = nil
        snapshotDue = nil
        retryTask?.cancel()
        retryTask = nil
        lookForAnswers(false)
    }

    // MARK: Answers and Live Activities

    /// Looks for answers every few seconds while `waiting`, for a request to answer.
    private func lookForAnswers(_ waiting: Bool) {
        answersWaiting = waiting
        poll()
    }

    /// Looks at the zone every few seconds while a request waits, every half minute while a phone
    /// away may say where to push its Live Activity, and not at all otherwise.
    private func poll() {
        let away = readsLiveActivities && phones.keys.contains { !connected.contains($0) }
        let every: TimeInterval? = phones.isEmpty ? nil
            : answersWaiting ? Self.answersEvery
            : away ? Self.liveActivitiesEvery
            : nil
        guard every != pollEvery else { return }
        pollEvery = every
        answerPoll?.cancel()
        answerPoll = nil
        guard let every else { return }
        answerPoll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.readZone()
                try? await Task.sleep(for: .seconds(every))
            }
        }
    }

    private func readZone() async {
        let changes = await Self.fetchRecords(since: zoneToken)
        guard !Task.isCancelled else { return }
        switch changes {
        case .found(let records, let token):
            zoneToken = token
            let now = Date()
            for found in records where found.kind == .liveActivity {
                // Overwritten by the phone as it changes, so it stays.
                guard CompanionCloud.isLiveActivity(found.name, from: found.phone), let seal = phones[found.phone]?.seal,
                      let opened = try? seal.open(CompanionCloudLiveActivity.self, from: found.payload, recordName: found.name) else {
                    Log.companion.notice("Ignored an iCloud Live Activity record that isn't a paired phone's")
                    continue
                }
                onLiveActivity?(opened, found.phone)
            }
            let answers = records.filter { $0.kind == .answer }
            for found in answers {
                // Done with, taken or not: an answer counts once.
                deleting.insert(found.name)
                guard CompanionCloud.isAnswer(found.name, from: found.phone), let seal = phones[found.phone]?.seal,
                      let opened = try? seal.open(CompanionCloudAnswer.self, from: found.payload, recordName: found.name),
                      now.timeIntervalSince(opened.writtenAt) < Self.answersExpireAfter else {
                    Log.companion.notice("Ignored an iCloud answer that isn't a paired phone's, or is old")
                    continue
                }
                onAnswer?(opened.answer, found.phone)
            }
            if !answers.isEmpty { write() }
        case .startOver:
            zoneToken = nil
        case .failed:
            break
        }
    }

    // MARK: Writing

    /// A record waiting to be written, sealed already.
    fileprivate struct Pending: Sendable {
        var kind: CompanionCloud.Kind
        var name: String
        var payload: Data
        var phone: String
        var queuedAt: Date
    }

    private func queue(_ kind: CompanionCloud.Kind, _ name: String, _ value: some Encodable, phone: String, seal: CompanionCloudSeal) {
        do {
            let payload = try seal.seal(value, recordName: name)
            saving[name] = Pending(kind: kind, name: name, payload: payload, phone: phone, queuedAt: Date())
        } catch {
            Log.companion.error("Could not seal an iCloud record: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func scheduleSnapshot(at date: Date) {
        if let snapshotDue, snapshotDue <= date { return }
        snapshotDue = date
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
            guard let self, !Task.isCancelled else { return }
            self.snapshotDue = nil
            self.snapshotTask = nil
            self.writeSnapshots()
        }
    }

    private func writeSnapshots() {
        let now = Date()
        guard let latest else { return }
        let snapshot = AgentWidgetSnapshot(writtenAt: now, agents: latest)
        for id in phones.keys.sorted() {
            guard var phone = phones[id] else { continue }
            queue(.snapshot, CompanionCloud.recordName(.snapshot, pairingID: id), snapshot, phone: id, seal: phone.seal)
            phone.schedule.wroteSnapshot(latest, at: now)
            phones[id] = phone
        }
        write()
    }

    /// Sends what's queued, one request at a time; what comes meanwhile goes in the next.
    private func write() {
        guard !writing, !saving.isEmpty || !deleting.isEmpty else { return }
        writing = true
        let records = Array(saving.values)
        let deletions = Array(deleting)
        saving.removeAll()
        deleting.removeAll()
        let makeZone = !zoneReady
        Task { [weak self] in
            let result = await Self.send(records, deleting: deletions, makeZone: makeZone)
            guard let self else { return }
            self.writing = false
            self.handle(result, records: records)
            self.write()
        }
    }

    private func handle(_ result: SendResult, records: [Pending]) {
        if result.madeZone { zoneReady = true }
        switch result.outcome {
        case .written:
            onProblem?(nil)
        case .signedOut:
            // Nothing is written until the account changes; then everything is.
            forgetWrites()
            onProblem?("Sign in to iCloud on this Mac to reach your iPhone away from home.")
        case .zoneMissing:
            // Deleted, with iCloud's data for Mimamori: made again with everything in it.
            zoneReady = false
            forgetWrites()
            retry(after: 0)
        case .later(let wait, let failed):
            // Statuses and snapshots are written again from the agents as they are by then; alerts
            // only while they're news.
            let now = Date()
            for record in records where failed.contains(record.name) && record.kind == .alert
                && now.timeIntervalSince(record.queuedAt) < Self.alertsExpireAfter && saving[record.name] == nil {
                saving[record.name] = record
            }
            forgetWrites()
            retry(after: wait ?? Self.retryAfter)
        case .failed(let message):
            forgetWrites()
            Log.companion.error("Could not write the iCloud records: \(message, privacy: .public)")
            onProblem?("Couldn't write to iCloud: \(message)")
        }
    }

    private func forgetWrites() {
        for id in phones.keys { phones[id]?.schedule.forgetWrites() }
    }

    private func retry(after wait: TimeInterval) {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            if let latest = self.latest { self.update(latest) }
            self.write()
        }
    }

    private func accountChanged() {
        zoneReady = false
        forgetWrites()
        if let latest { update(latest) }
    }

    // MARK: CloudKit

    fileprivate struct FoundRecord: Sendable {
        var kind: CompanionCloud.Kind
        var name: String
        var phone: String
        var payload: Data
    }

    fileprivate enum ZoneChanges: Sendable {
        case found([FoundRecord], token: Data?)
        /// The token is too old for iCloud: look at the whole zone again.
        case startOver
        case failed
    }

    /// The answers and Live Activity records made since `tokenData`, kept apart from the main
    /// actor like `send`.
    nonisolated private static func fetchRecords(since tokenData: Data?) async -> ZoneChanges {
        let database = CKContainer(identifier: CompanionCloud.containerID).privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: CompanionCloud.zoneName)
        var token = tokenData.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        var found: [FoundRecord] = []
        do {
            var more = true
            while more {
                let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
                for result in changes.modificationResultsByID.values {
                    guard case .success(let modification) = result,
                          let kind = CompanionCloud.Kind(rawValue: modification.record.recordType),
                          kind == .answer || kind == .liveActivity,
                          let phone = modification.record[CompanionCloud.Field.phone] as? String,
                          let payload = modification.record[CompanionCloud.Field.payload] as? Data else { continue }
                    found.append(FoundRecord(kind: kind, name: modification.record.recordID.recordName, phone: phone, payload: payload))
                }
                token = changes.changeToken
                more = changes.moreComing
            }
            let data = token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
            return .found(found, token: data)
        } catch let error as CKError where error.code == .changeTokenExpired {
            return .startOver
        } catch {
            // No zone yet, signed out, offline: the next look tries again.
            return .failed
        }
    }

    fileprivate struct SendResult: Sendable {
        enum Outcome: Sendable {
            case written
            case signedOut
            case zoneMissing
            /// Worth trying again, after the wait iCloud asked for, if it did; `failed` names the
            /// records not written.
            case later(TimeInterval?, failed: Set<String>)
            case failed(String)
        }
        var outcome: Outcome
        var madeZone = false
    }

    /// One request to iCloud, kept apart from the main actor: only plain values go in and come out.
    nonisolated private static func send(_ records: [Pending], deleting: [String], makeZone: Bool) async -> SendResult {
        let database = CKContainer(identifier: CompanionCloud.containerID).privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: CompanionCloud.zoneName)
        var madeZone = false
        do {
            if makeZone {
                _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
                madeZone = true
            }
            let saving = records.map { pending in
                let record = CKRecord(recordType: pending.kind.rawValue, recordID: CKRecord.ID(recordName: pending.name, zoneID: zoneID))
                record[CompanionCloud.Field.payload] = pending.payload as NSData
                record[CompanionCloud.Field.writtenAt] = Date() as NSDate
                record[CompanionCloud.Field.phone] = pending.phone as NSString
                return record
            }
            let ids = deleting.map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
            // The Mac is the only writer, so its record replaces iCloud's without comparing them.
            let result = try await database.modifyRecords(saving: saving, deleting: ids, savePolicy: .allKeys, atomically: false)
            var failed: Set<String> = []
            var errors: [CKError] = []
            for (id, saved) in result.saveResults {
                if case .failure(let error) = saved {
                    failed.insert(id.recordName)
                    if let error = error as? CKError { errors.append(error) }
                }
            }
            // A deletion that finds nothing is as good as done.
            guard let error = errors.first else { return SendResult(outcome: .written, madeZone: madeZone) }
            return SendResult(outcome: outcome(for: error, failed: failed), madeZone: madeZone)
        } catch let error as CKError {
            return SendResult(outcome: outcome(for: error, failed: Set(records.map(\.name))), madeZone: madeZone)
        } catch {
            return SendResult(outcome: .failed(error.localizedDescription), madeZone: madeZone)
        }
    }

    nonisolated private static func outcome(for error: CKError, failed: Set<String>) -> SendResult.Outcome {
        switch error.code {
        case .notAuthenticated, .accountTemporarilyUnavailable:
            return .signedOut
        case .zoneNotFound, .userDeletedZone:
            return .zoneMissing
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .partialFailure:
            if error.code == .partialFailure, let inner = error.partialErrorsByItemID?.values.first as? CKError {
                return outcome(for: inner, failed: failed)
            }
            return .later(error.retryAfterSeconds, failed: failed)
        default:
            return .failed(error.localizedDescription)
        }
    }
}
