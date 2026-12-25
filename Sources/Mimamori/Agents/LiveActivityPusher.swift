import Foundation
import MimamoriCore

/// Keeps paired phones' Live Activities current by push, through Apple's push service, while their
/// app can't: iOS takes no Live Activity updates from an app in the background, even one kept
/// running. The phone sends its Live Activity's token and says when the app is in front; the Mac
/// pushes whenever it isn't, or the phone isn't connected, on `LiveActivityPushSchedule`'s rules.
///
/// It needs a push key from the developer account the iPhone app is signed by, which you add in
/// Settings; it's kept in the keychain. Without one, the phone's Live Activity is as before.
@MainActor
final class LiveActivityPusher {
    private static let keychain = CompanionKeychain(service: "com.kevinross.Mimamori.push-key")
    private static let account = "push-key"

    /// The push key's id, while there's one.
    private(set) var keyID: String?
    /// What keeps pushes from getting through, in a sentence; nil while all is well.
    var onProblem: ((String?) -> Void)?
    /// A phone's token no longer reaches its Live Activity, by pairing id: forget it until the phone
    /// sends another.
    var onTokenGone: ((String) -> Void)?
    /// Phones connected to the Mac now, by pairing id: one in front updates its Live Activity itself.
    var connected: Set<String> = [] {
        didSet { if connected != oldValue { reconsider() } }
    }

    private struct Phone {
        var liveActivity: CompanionMessage.LiveActivity
        var schedule = LiveActivityPushSchedule()
        var timer: Task<Void, Never>?
        var timerAt: Date?
        /// A push to it is on its way; the next is planned once it's answered.
        var pushing = false
        /// The Mac was pushing to it when last considered; when it starts again, the phone has
        /// updated the Live Activity meanwhile, so what the Mac last pushed isn't what's shown.
        var due = false
    }

    private var key: APNsKey?
    private var phones: [String: Phone] = [:]
    private var latest: AgentsActivityState?
    private var changes = AgentStateChanges()
    private var token: APNsProviderToken?
    /// After the key is turned down, nothing is sent until it's replaced.
    private var keyRefused = false
    private let session = URLSession(configuration: .ephemeral)

    init() {
        if let data = Self.keychain.key(for: Self.account)?.secret {
            key = try? JSONDecoder().decode(APNsKey.self, from: data)
            keyID = key?.keyID
        }
    }

    var hasKey: Bool { key != nil }

    /// Keeps `key` in the keychain, replacing any other, and pushes with it from now on.
    func setKey(_ key: APNsKey) throws {
        try Self.keychain.save(CompanionKey(identity: Self.account, secret: JSONEncoder().encode(key)))
        self.key = key
        keyID = key.keyID
        token = nil
        keyRefused = false
        onProblem?(nil)
        for id in phones.keys { phones[id]?.schedule.forget() }
        reconsider()
    }

    func removeKey() {
        Self.keychain.delete(Self.account)
        key = nil
        keyID = nil
        token = nil
        keyRefused = false
        onProblem?(nil)
        reconsider()
    }

    /// Where to push each phone's Live Activity, by pairing id, as the phones last said.
    func setPhones(_ liveActivities: [String: CompanionMessage.LiveActivity]) {
        for id in phones.keys where liveActivities[id] == nil {
            phones[id]?.timer?.cancel()
            phones[id] = nil
        }
        for (id, liveActivity) in liveActivities {
            guard var phone = phones[id] else {
                phones[id] = Phone(liveActivity: liveActivity)
                continue
            }
            // Another Live Activity: start again.
            if phone.liveActivity.token != liveActivity.token { phone.schedule.forget() }
            phone.liveActivity = liveActivity
            phones[id] = phone
        }
        reconsider()
    }

    /// The agents as they are now.
    func update(_ agents: [AgentWidgetSnapshot.Agent]) {
        changes.note(agents)
        latest = AgentsActivityState(snapshot: AgentWidgetSnapshot(agents: agents), connected: true,
                                     changedAt: changes.changedAt)
        reconsider()
    }

    func stop() {
        for id in phones.keys { phones[id]?.timer?.cancel() }
        phones.removeAll()
    }

    // MARK: Scheduling

    /// Whether the Mac pushes to `phone` now: it has a Live Activity iOS hasn't ended, and the app
    /// isn't in front with the Mac in reach, where it updates the Live Activity itself.
    private func isDue(_ id: String, _ phone: Phone, now: Date) -> Bool {
        guard key != nil, !keyRefused, phone.liveActivity.token != nil else { return false }
        if let started = phone.liveActivity.startedAt, now.timeIntervalSince(started) > LiveActivityPush.lifetime { return false }
        return !(phone.liveActivity.inFront && connected.contains(id))
    }

    /// Sets each phone's timer for its next push, or stops it.
    private func reconsider() {
        let now = Date()
        for id in phones.keys.sorted() {
            guard var phone = phones[id], !phone.pushing else { continue }
            let due = isDue(id, phone, now: now)
            if due, !phone.due { phone.schedule.forget() }
            phone.due = due
            guard let latest, due else {
                phone.timer?.cancel()
                phone.timer = nil
                phone.timerAt = nil
                phones[id] = phone
                continue
            }
            let plan = phone.schedule.plan(latest, now: now)
            // A sooner push replaces a later one; a later one waits for the push already set.
            if let at = phone.timerAt, at <= plan.at {
                phones[id] = phone
                continue
            }
            phone.timer?.cancel()
            phone.timerAt = plan.at
            phone.timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, plan.at.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                await self?.push(to: id)
            }
            phones[id] = phone
        }
    }

    // MARK: Pushing

    private func push(to id: String) async {
        phones[id]?.timer = nil
        phones[id]?.timerAt = nil
        let now = Date()
        guard let phone = phones[id], let latest, isDue(id, phone, now: now), let key,
              let tokenHex = phone.liveActivity.tokenHex else { return }
        guard let teamID = phone.liveActivity.teamID else {
            onProblem?("The iPhone app didn't say which team signed it, so the Mac can't push to it.")
            return
        }
        let priority = phone.schedule.priority(for: latest, at: now)
        phones[id]?.pushing = true
        let outcome: APNsOutcome
        do {
            let payload = try LiveActivityPush.payload(latest, at: now)
            outcome = await send(payload, to: tokenHex, phone.liveActivity, key: key, teamID: teamID, priority: priority)
        } catch {
            outcome = .failed("Couldn't make the push: \(error.localizedDescription)")
        }
        phones[id]?.pushing = false
        guard phones[id] != nil else { return }
        handle(outcome, phone: id, state: latest, at: now, priority: priority)
    }

    /// Sends one push, with a provider token made anew if the service says the one it had is old.
    private func send(_ payload: Data, to tokenHex: String, _ liveActivity: CompanionMessage.LiveActivity, key: APNsKey,
                      teamID: String, priority: LiveActivityPushSchedule.Priority) async -> APNsOutcome {
        var outcome = APNsOutcome.renewToken
        for attempt in 0..<2 where outcome == .renewToken {
            let now = Date()
            if attempt > 0 || token?.isFresh(at: now, keyID: key.keyID, teamID: teamID) != true {
                do {
                    token = try APNsProviderToken(keyID: key.keyID, teamID: teamID, key: key.privateKey(), at: now)
                } catch {
                    return .keyProblem("The push key couldn't sign: \(error.localizedDescription)")
                }
            }
            guard let jwt = token?.value else { break }
            outcome = await Self.post(payload, tokenHex: tokenHex, host: LiveActivityPush.host(environment: liveActivity.environment),
                                      topic: LiveActivityPush.topic(bundleID: liveActivity.bundleID), jwt: jwt,
                                      priority: priority.rawValue, session: session)
        }
        return outcome
    }

    private func handle(_ outcome: APNsOutcome, phone id: String, state: AgentsActivityState, at date: Date,
                        priority: LiveActivityPushSchedule.Priority) {
        switch outcome {
        case .sent:
            phones[id]?.schedule.pushed(state, at: date, priority: priority)
            onProblem?(nil)
        case .tokenGone(let reason):
            // Until the phone sends a new token.
            Log.companion.notice("Stopped pushing a Live Activity: \(reason, privacy: .public)")
            phones[id]?.liveActivity.token = nil
            onTokenGone?(id)
        case .keyProblem(let reason):
            keyRefused = true
            onProblem?(reason)
        case .later(let wait):
            phones[id]?.timer?.cancel()
            phones[id]?.timerAt = date.addingTimeInterval(wait)
            phones[id]?.timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                await self?.push(to: id)
            }
            return
        case .renewToken, .failed:
            if case .failed(let reason) = outcome { onProblem?(reason) }
            // Counted as pushed, so it waits its turn rather than trying again at once.
            phones[id]?.schedule.pushed(state, at: date)
        }
        if case .sent = outcome {} else {
            Log.companion.error("Live Activity push: \(String(describing: outcome), privacy: .public)")
        }
        reconsider()
    }

    /// One push, kept apart from the main actor: only plain values go in and come out.
    nonisolated private static func post(_ payload: Data, tokenHex: String, host: String, topic: String, jwt: String,
                                         priority: Int, session: URLSession) async -> APNsOutcome {
        guard let url = URL(string: "https://\(host)/3/device/\(tokenHex)") else { return .failed("Bad token") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
        request.setValue("liveactivity", forHTTPHeaderField: "apns-push-type")
        request.setValue(topic, forHTTPHeaderField: "apns-topic")
        request.setValue(String(priority), forHTTPHeaderField: "apns-priority")
        // Once stale, it's old news: the service needn't keep it for a phone that's off.
        let expiration = Int(Date().addingTimeInterval(LiveActivityPush.staleAfter).timeIntervalSince1970)
        request.setValue(String(expiration), forHTTPHeaderField: "apns-expiration")
        request.timeoutInterval = 20
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .later(30) }
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["reason"] as? String
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            return APNsOutcome(status: http.statusCode, reason: reason, retryAfter: retryAfter)
        } catch {
            // Offline, or the service out of reach: try again shortly.
            return .later(30)
        }
    }
}
