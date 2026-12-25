import Foundation
import MimamoriCore
import Observation

/// The iPhone companion on the Mac: whether it's on, the paired phones, and pairing a new one.
/// Off, nothing listens or advertises. On, `CompanionPublisher` accepts the paired phones' keys,
/// plus the key of a pairing code while one is shown.
@MainActor @Observable
final class CompanionController {
    private(set) var pairings: CompanionPairings
    private(set) var isOn = false
    /// The code shown while you pair a phone; nil otherwise.
    private(set) var pairingCode: CompanionPairingCode?
    /// The phone that paired with the code shown, so the sheet can say so.
    private(set) var justPaired: CompanionPairings.Phone?
    /// When the code shown was made, so the sheet can say what to check if no phone comes.
    private(set) var pairingStartedAt: Date?
    /// Phones connected now, by pairing id. Their alerts come over the connection, not iCloud.
    private(set) var connected: Set<String> = [] {
        didSet {
            cloud.connected = connected
            pusher.connected = connected
        }
    }
    /// What's keeping phones from connecting, in a sentence; nil while all is well.
    private(set) var problem: String?
    /// What's keeping the records for phones away from home from reaching iCloud; nil while all is well.
    private(set) var cloudProblem: String?
    /// The push key's id, while the Mac has one to update phones' Live Activities with.
    private(set) var pushKeyID: String?
    /// What's keeping Live Activity pushes from getting through; nil while all is well.
    private(set) var pushProblem: String?
    /// Write iCloud records for every paired phone, not only those that read them: for trying the
    /// Mac's side before a phone does. Set by AppModel from MIMAMORI_DEBUG_FLAGS=companion:cloud.
    @ObservationIgnored var cloudForEveryPhone = false {
        didSet { updateCloudPhones() }
    }

    /// Whether Mimamori answers permission requests, the ids of those waiting now, and the
    /// questions' texts of those that ask some: what an answer from a phone is checked against.
    /// Set by AppModel.
    @ObservationIgnored var permissionRequests: () -> (answering: Bool, pending: Set<String>, questions: [String: Set<String>])
        = { (false, [], [:]) }
    /// Settles a request a paired phone answered, with the phone's name; set by AppModel.
    @ObservationIgnored var onAnswer: (_ requestID: String, _ allow: Bool, _ phone: String) -> Void = { _, _, _ in }
    /// Answers a request's questions with a paired phone's answers, with the phone's name; set by AppModel.
    @ObservationIgnored var onAnswerQuestions: (_ requestID: String, _ answers: [String: String], _ phone: String) -> Void
        = { _, _, _ in }

    @ObservationIgnored private var pendingUpdate: Task<Void, Never>?
    @ObservationIgnored private let publisher = CompanionPublisher()
    @ObservationIgnored private let cloud = CompanionCloudPublisher()
    @ObservationIgnored private let pusher = LiveActivityPusher()
    @ObservationIgnored private let url: URL
    @ObservationIgnored private let keychain: CompanionKeychain

    init(url: URL = Persistence.companionURL, keychain: CompanionKeychain = Persistence.companionKeychain) {
        self.url = url
        self.keychain = keychain
        pairings = CompanionPairings.load(from: url)
        publisher.onHello = { [weak self] hello in self?.said(hello) }
        publisher.secret = { [weak self] pairingID in self?.secret(for: pairingID) }
        publisher.onAnswer = { [weak self] answer, pairingID in
            self?.answered(answer, pairingID: pairingID)
                ?? CompanionMessage.AnswerResult(requestID: answer.requestID, accepted: false)
        }
        publisher.onGoodbye = { [weak self] id in self?.left(id) }
        publisher.onProblem = { [weak self] problem in self?.problem = problem }
        publisher.onPort = { [weak self] port in self?.listening(on: port) }
        publisher.reach = { [weak self] in self?.reach }
        cloud.onProblem = { [weak self] problem in self?.cloudProblem = problem }
        pushKeyID = pusher.keyID
        pusher.onProblem = { [weak self] problem in self?.pushProblem = problem }
        pusher.onTokenGone = { [weak self] id in self?.liveActivityTokenGone(id) }
        publisher.onLiveActivity = { [weak self] liveActivity, pairingID in
            self?.said(liveActivity, pairingID: pairingID, at: Date())
        }
        cloud.onLiveActivity = { [weak self] record, pairingID in self?.saidThroughCloud(record, pairingID: pairingID) }
        cloud.readsLiveActivities = pusher.hasKey
        publisher.pushesLiveActivity = { [weak self] in self?.pushKeyID != nil }
        cloud.onAnswer = { [weak self] answer, pairingID in
            guard let result = self?.answered(answer, pairingID: pairingID) else { return }
            if !result.accepted {
                Log.companion.notice("Turned down an answer from iCloud: \(result.reason ?? "-", privacy: .public)")
            }
        }
    }

    /// Where a paired phone can reach this Mac away from its network: its tailnet addresses, read
    /// when asked, since Tailscale can come and go, and the port it keeps.
    var reach: CompanionReach? {
        let hosts = CompanionReach.currentTailnetAddresses()
        return hosts.isEmpty ? nil : CompanionReach(hosts: hosts, port: pairings.port)
    }

    /// The listener is up: keep its port, so phones away from home find it there next time too.
    /// Saved each time, which is rare, so a file from before the port gets it too.
    private func listening(on port: UInt16) {
        pairings.port = port
        save()
    }

    /// An agent's list of actions, by worktree, for a phone showing it.
    var actionsFor: ((String) -> AgentActions?)? {
        get { publisher.actionsFor }
        set { publisher.actionsFor = newValue }
    }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        if on {
            restart()
        } else {
            publisher.stop()
            pusher.stop()
            endPairing()
            connected.removeAll()
            problem = nil
            cloudProblem = nil
        }
        updateCloudPhones()
        updatePushPhones()
    }

    /// The agents as they are now, for the phones.
    func update(_ agents: [AgentWidgetSnapshot.Agent]) {
        guard isOn else { return }
        publisher.update(agents)
        cloud.update(agents)
        pusher.update(agents)
    }

    /// The agents once the change under way is done: a request coming or going changes the
    /// agents' state in more than one step, and the phone should get the end of it.
    func updateSoon(_ agents: @escaping @MainActor () -> [AgentWidgetSnapshot.Agent]) {
        guard isOn, pendingUpdate == nil else { return }
        pendingUpdate = Task { [weak self] in
            guard let self else { return }
            self.pendingUpdate = nil
            self.update(agents())
        }
    }

    // MARK: Pairing

    /// Makes a code for a new phone, and listens for it.
    func startPairing() {
        let key = CompanionKey(identity: UUID().uuidString, secret: CompanionKey.newSecret())
        do {
            try keychain.save(key)
            // The Mac's id is in the code, so it must outlast this launch.
            try pairings.save(to: url)
        } catch {
            problem = "Couldn't make a pairing code: \(error.localizedDescription)"
            return
        }
        if let old = pairingCode { forget(unusedCode: old) }
        pairingCode = CompanionPairingCode(macID: pairings.macID, macName: Host.current().localizedName ?? "Mac", key: key,
                                           reach: reach)
        pairingStartedAt = Date()
        justPaired = nil
        restart()
    }

    /// The pairing sheet closed: a code no phone used stops working.
    func endPairing() {
        guard let code = pairingCode else { return }
        pairingCode = nil
        pairingStartedAt = nil
        justPaired = nil
        if forget(unusedCode: code) { restart() }
    }

    /// Forgets `code`'s key unless a phone paired with it; true if it did.
    @discardableResult
    private func forget(unusedCode code: CompanionPairingCode) -> Bool {
        guard !pairings.phones.contains(where: { $0.id == code.key.identity }) else { return false }
        keychain.delete(code.key.identity)
        return true
    }

    /// Unpairs `phone`: its key is deleted, and it is cut off at once.
    func remove(_ phone: CompanionPairings.Phone) {
        pairings.phones.removeAll { $0.id == phone.id }
        cloud.forget(phone.id)
        updatePushPhones()
        keychain.delete(phone.id)
        connected.remove(phone.id)
        save()
        restart()
    }

    /// Every pairing's secret, the push key and the list, as Uninstall removes them.
    func removeAll() {
        for phone in pairings.phones { cloud.forget(phone.id) }
        setOn(false)
        keychain.deleteAll()
        removePushKey()
        pairings.phones.removeAll()
    }

    // MARK: Phones

    private var keys: [CompanionKey] {
        var keys = pairings.phones.compactMap { keychain.key(for: $0.id) }
        if let code = pairingCode, !keys.contains(code.key) { keys.append(code.key) }
        return keys
    }

    private func restart() {
        guard isOn else { return }
        connected.removeAll()
        publisher.start(macID: pairings.macID, keys: keys, port: pairings.port)
    }

    /// The phones whose records go to iCloud: those that read them, while the companion is on.
    private func updateCloudPhones() {
        guard isOn else {
            cloud.setPhones([])
            return
        }
        let reading = pairings.phones.filter { cloudForEveryPhone || $0.readsCloud == true }
        let kinds = reading.reduce(into: [String: Set<String>]()) { kinds, phone in
            if let wanted = phone.cloudAlerts { kinds[phone.id] = Set(wanted) }
        }
        cloud.setPhones(reading.compactMap { keychain.key(for: $0.id) }, alertKinds: kinds)
    }

    // MARK: Live Activity pushes

    /// Keeps the push key from a .p8 file the developer account gave, and pushes with it.
    func addPushKey(fileName: String, data: Data) throws {
        try pusher.setKey(APNsKey(fileName: fileName, data: data))
        pushKeyID = pusher.keyID
        cloud.readsLiveActivities = true
        publisher.tellPushesLiveActivity(true)
    }

    func removePushKey() {
        pusher.removeKey()
        pushKeyID = nil
        cloud.readsLiveActivities = false
        publisher.tellPushesLiveActivity(false)
    }

    /// The phones' Live Activities to push to: those that said where, while the companion is on.
    private func updatePushPhones() {
        guard isOn else {
            pusher.stop()
            return
        }
        let liveActivities = pairings.phones.reduce(into: [String: CompanionMessage.LiveActivity]()) { all, phone in
            if let liveActivity = phone.liveActivity { all[phone.id] = liveActivity }
        }
        pusher.setPhones(liveActivities)
    }

    private func said(_ liveActivity: CompanionMessage.LiveActivity, pairingID: String, at date: Date) {
        guard let index = pairings.phones.firstIndex(where: { $0.id == pairingID }),
              pairings.phones[index].liveActivity != liveActivity else { return }
        pairings.phones[index].liveActivity = liveActivity
        pairings.phones[index].liveActivitySaidAt = date
        save()
        updatePushPhones()
    }

    /// Where a phone away from home said to push its Live Activity, through iCloud: taken while it
    /// isn't connected, which says so directly, and if it's newer than what the Mac has.
    private func saidThroughCloud(_ record: CompanionCloudLiveActivity, pairingID: String) {
        guard !connected.contains(pairingID),
              let phone = pairings.phones.first(where: { $0.id == pairingID }),
              phone.takesCloudLiveActivity(writtenAt: record.writtenAt) else { return }
        Log.companion.notice("A phone away from home said through iCloud where to push its Live Activity")
        said(record.liveActivity, pairingID: pairingID, at: record.writtenAt)
    }

    private func liveActivityTokenGone(_ pairingID: String) {
        guard let index = pairings.phones.firstIndex(where: { $0.id == pairingID }) else { return }
        pairings.phones[index].liveActivity?.token = nil
        save()
    }

    private func said(_ hello: CompanionMessage.Hello) {
        let now = Date()
        if let index = pairings.phones.firstIndex(where: { $0.id == hello.pairingID }) {
            pairings.phones[index].name = hello.deviceName
            pairings.phones[index].model = hello.model
            pairings.phones[index].lastSeen = now
            pairings.phones[index].readsCloud = hello.readsCloud
            pairings.phones[index].cloudAlerts = hello.cloudAlerts
        } else if pairingCode?.key.identity == hello.pairingID {
            let phone = CompanionPairings.Phone(id: hello.pairingID, name: hello.deviceName, model: hello.model,
                                                pairedAt: now, lastSeen: now, readsCloud: hello.readsCloud,
                                                cloudAlerts: hello.cloudAlerts)
            pairings.phones.append(phone)
            justPaired = phone
        } else {
            // TLS let it in, so it holds a paired key, but it names another pairing.
            return
        }
        connected.insert(hello.pairingID)
        save()
        updateCloudPhones()
    }

    /// The secret a phone proves `pairingID` with: a paired phone's, or the code's on show. Nil for
    /// any other id, such as a phone removed here whose key is gone.
    private func secret(for pairingID: String) -> Data? {
        let paired = pairings.phones.contains { $0.id == pairingID }
        guard paired || pairingCode?.key.identity == pairingID else { return nil }
        return keychain.key(for: pairingID)?.secret
    }

    /// A phone's Allow or Deny, or its answers to a request's questions: settled only if it comes
    /// from a phone that proved it's paired, for a request that still waits (`CompanionAnswerCheck`).
    private func answered(_ answer: CompanionMessage.Answer, pairingID: String?) -> CompanionMessage.AnswerResult {
        let requests = permissionRequests()
        let phones = Dictionary(pairings.phones.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let verdict = CompanionAnswerCheck.verdict(for: answer, pairingID: pairingID, phones: phones,
                                                   answering: requests.answering, pending: requests.pending,
                                                   questions: requests.questions)
        switch verdict {
        case .answer(let id, let allow, let phone):
            onAnswer(id, allow, phone)
            return CompanionMessage.AnswerResult(requestID: id, accepted: true)
        case .answers(let id, let answers, let phone):
            onAnswerQuestions(id, answers, phone)
            return CompanionMessage.AnswerResult(requestID: id, accepted: true)
        case .refuse(let reason):
            Log.companion.notice("Turned down an answer from an iPhone: \(reason, privacy: .public)")
            return CompanionMessage.AnswerResult(requestID: answer.requestID, accepted: false, reason: reason)
        }
    }

    private func left(_ id: String) {
        connected.remove(id)
        guard let index = pairings.phones.firstIndex(where: { $0.id == id }) else { return }
        pairings.phones[index].lastSeen = Date()
        save()
    }

    private func save() {
        do {
            try pairings.save(to: url)
        } catch {
            Log.companion.error("Could not save the companion's pairings: \(error.localizedDescription, privacy: .public)")
        }
    }
}
