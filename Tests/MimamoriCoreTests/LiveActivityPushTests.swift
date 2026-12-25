import CryptoKit
import Foundation
import Testing
@testable import MimamoriCore

@Suite("The Mac's Live Activity pushes")
struct LiveActivityPushTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func agent(_ state: AgentWidgetSnapshot.State, path: String = "/repo/main", task: String? = "Add a cart",
                       status: String = "working · Edit") -> AgentWidgetSnapshot.Agent {
        .init(worktreePath: path, repository: "shop", worktree: (path as NSString).lastPathComponent, agent: "Claude Code",
              state: state, status: status, since: now.addingTimeInterval(-90), task: task,
              steps: [.init(tool: "Edit", target: "Sources/Cart.swift")])
    }

    private func state(_ agents: [AgentWidgetSnapshot.Agent]) -> AgentsActivityState {
        AgentsActivityState(snapshot: AgentWidgetSnapshot(writtenAt: now, agents: agents), connected: true)
    }

    // MARK: Payload

    /// ActivityKit reads the content with a plain JSONDecoder, dates and all, so it must come back
    /// as the same state.
    @Test func payloadCarriesTheStateAsActivityKitReadsIt() throws {
        let state = state([agent(.needsYou, path: "/repo/a"), agent(.working, path: "/repo/b")])
        let data = try LiveActivityPush.payload(state, at: now)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let aps = try #require(json["aps"] as? [String: Any])
        #expect(aps["event"] as? String == "update")
        #expect(aps["timestamp"] as? Int == 1_800_000_000)
        #expect(aps["stale-date"] as? Int == 1_800_000_000 + 15 * 60)
        #expect(aps["relevance-score"] as? Int == 100)
        let content = try JSONSerialization.data(withJSONObject: try #require(aps["content-state"]))
        #expect(try JSONDecoder().decode(AgentsActivityState.self, from: content) == state)
    }

    @Test func payloadStaysWithinThePushServicesLimit() throws {
        let long = String(repeating: "very-long-folder-name/", count: 30)
        var state = state((0..<3).map { agent(.working, path: "/\(long)\($0)", task: String(repeating: "x", count: 500)) })
        // As a state from a Mac with more to say than the phone's budget.
        state.agents = state.agents.map { agent in
            var agent = agent
            agent.status = String(repeating: "s", count: 900)
            return agent
        }
        let data = try LiveActivityPush.payload(state, at: now)
        #expect(data.count <= LiveActivityPush.payloadLimit)
    }

    @Test func hostAndTopicFollowTheAppsSigning() {
        #expect(LiveActivityPush.host(environment: "development") == "api.sandbox.push.apple.com")
        #expect(LiveActivityPush.host(environment: "production") == "api.push.apple.com")
        #expect(LiveActivityPush.topic(bundleID: "com.example.App") == "com.example.App.push-type.liveactivity")
    }

    // MARK: Schedule

    @Test func handsOverAtOnceUrgentWhenSomeoneNeedsYouOrNothingWentUrgentLately() {
        var schedule = LiveActivityPushSchedule()
        #expect(schedule.plan(state([agent(.working)]), now: now) == .init(at: now, priority: .high))
        schedule.pushed(state([agent(.working)]), at: now, priority: .high)
        schedule.forget()
        let soon = now.addingTimeInterval(60)
        #expect(schedule.plan(state([agent(.working)]), now: soon) == .init(at: soon, priority: .low))
        #expect(schedule.plan(state([agent(.needsYou)]), now: soon) == .init(at: soon, priority: .high))
    }

    @Test func urgentChangesGoAfterASecondAndRoutineOnesWaitTheirTurn() {
        var schedule = LiveActivityPushSchedule()
        let working = state([agent(.working)])
        schedule.pushed(working, at: now, priority: .high)
        let later = now.addingTimeInterval(5)

        let ready = state([agent(.ready)])
        #expect(schedule.plan(ready, now: later) == .init(at: later.addingTimeInterval(1), priority: .high))
        #expect(schedule.priority(for: ready, at: later) == .high)

        let nextStep = state([agent(.working, status: "working · Bash")])
        #expect(schedule.plan(nextStep, now: later) == .init(at: now.addingTimeInterval(30), priority: .low))
        #expect(schedule.priority(for: nextStep, at: later) == .low)
        let muchLater = now.addingTimeInterval(100)
        #expect(schedule.plan(nextStep, now: muchLater) == .init(at: muchLater.addingTimeInterval(1), priority: .low))
    }

    @Test func nothingChangingIsSentAgainBeforeItGoesStale() {
        var schedule = LiveActivityPushSchedule()
        let working = state([agent(.working)])
        schedule.pushed(working, at: now, priority: .high)
        // Five minutes on, the refresh goes at high priority, so iOS can't hold it back.
        #expect(schedule.plan(working, now: now.addingTimeInterval(10)) == .init(at: now.addingTimeInterval(300), priority: .high))
        schedule.forget()
        #expect(schedule.plan(working, now: now) == .init(at: now, priority: .low))
    }

    @Test func aHighPriorityPushGoesAtLeastEveryFiveMinutes() {
        var schedule = LiveActivityPushSchedule()
        schedule.pushed(state([agent(.working)]), at: now, priority: .high)
        // Routine steps every 30 seconds go at low priority, until five minutes have passed.
        var at = now
        for step in 1...9 {
            at = now.addingTimeInterval(Double(step) * 30)
            let next = state([agent(.working, status: "working · step \(step)")])
            let plan = schedule.plan(next, now: at)
            #expect(plan.priority == .low)
            schedule.pushed(next, at: plan.at, priority: plan.priority)
        }
        at = now.addingTimeInterval(300)
        let tenth = state([agent(.working, status: "working · step 10")])
        #expect(schedule.priority(for: tenth, at: at) == .high)
        schedule.pushed(tenth, at: at, priority: .high)
        #expect(schedule.highSentAt == at)
    }

    // MARK: Provider token

    @Test func providerTokenIsAJWTSignedWithTheKey() throws {
        let key = P256.Signing.PrivateKey()
        let token = try APNsProviderToken(keyID: "ABC123DEFG", teamID: "TEAM123456", key: key, at: now)
        let parts = token.value.split(separator: ".").map(String.init)
        #expect(parts.count == 3)
        func decoded(_ part: String) throws -> Data {
            var base64 = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            return try #require(Data(base64Encoded: base64))
        }
        let header = try #require(JSONSerialization.jsonObject(with: decoded(parts[0])) as? [String: Any])
        #expect(header["alg"] as? String == "ES256")
        #expect(header["kid"] as? String == "ABC123DEFG")
        let claims = try #require(JSONSerialization.jsonObject(with: decoded(parts[1])) as? [String: Any])
        #expect(claims["iss"] as? String == "TEAM123456")
        #expect(claims["iat"] as? Int == 1_800_000_000)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decoded(parts[2]))
        #expect(key.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
    }

    @Test func providerTokenIsUsedForFiftyMinutesWithTheSameKeyAndTeam() throws {
        let token = try APNsProviderToken(keyID: "ABC123DEFG", teamID: "TEAM123456", key: P256.Signing.PrivateKey(), at: now)
        #expect(token.isFresh(at: now.addingTimeInterval(49 * 60), keyID: "ABC123DEFG", teamID: "TEAM123456"))
        #expect(!token.isFresh(at: now.addingTimeInterval(51 * 60), keyID: "ABC123DEFG", teamID: "TEAM123456"))
        #expect(!token.isFresh(at: now, keyID: "OTHERKEY12", teamID: "TEAM123456"))
        #expect(!token.isFresh(at: now, keyID: "ABC123DEFG", teamID: "OTHERTEAM1"))
    }

    // MARK: Key

    @Test func keyIDComesFromTheFilesName() {
        #expect(APNsKey.keyID(fromFileName: "AuthKey_ABC123DEFG.p8") == "ABC123DEFG")
        #expect(APNsKey.keyID(fromFileName: "AuthKey_abc123defg.p8") == "ABC123DEFG")
        #expect(APNsKey.keyID(fromFileName: "MyKey.p8") == nil)
        #expect(APNsKey.keyID(fromFileName: "AuthKey_SHORT.p8") == nil)
    }

    @Test func keyMustBeAPrivateKeyThatSigns() throws {
        let pem = P256.Signing.PrivateKey().pemRepresentation
        let key = try APNsKey(fileName: "AuthKey_ABC123DEFG.p8", data: Data(pem.utf8))
        #expect(key.keyID == "ABC123DEFG")
        _ = try key.privateKey()
        #expect(throws: APNsKey.Problem.notAKey) { try APNsKey(fileName: "AuthKey_ABC123DEFG.p8", data: Data("hello".utf8)) }
        #expect(throws: APNsKey.Problem.noKeyID) { try APNsKey(fileName: "key.p8", data: Data(pem.utf8)) }
    }

    // MARK: Answers

    @Test func pushServiceAnswersSayWhatToDoNext() {
        #expect(APNsOutcome(status: 200, reason: nil) == .sent)
        guard case .tokenGone = APNsOutcome(status: 410, reason: "Unregistered") else { Issue.record("410"); return }
        guard case .tokenGone = APNsOutcome(status: 400, reason: "BadDeviceToken") else { Issue.record("bad token"); return }
        guard case .tokenGone = APNsOutcome(status: 400, reason: "DeviceTokenNotForTopic") else { Issue.record("topic"); return }
        #expect(APNsOutcome(status: 403, reason: "ExpiredProviderToken") == .renewToken)
        guard case .keyProblem = APNsOutcome(status: 403, reason: "InvalidProviderToken") else { Issue.record("key"); return }
        #expect(APNsOutcome(status: 429, reason: "TooManyRequests") == .later(60))
        #expect(APNsOutcome(status: 503, reason: nil, retryAfter: 12) == .later(12))
        guard case .failed = APNsOutcome(status: 400, reason: "PayloadTooLarge") else { Issue.record("too large"); return }
    }

    // MARK: Phone side

    /// A profile is signed data with its plist as plain text inside.
    @Test func readsThePushEnvironmentAndTeamFromAProfile() throws {
        let plist: [String: Any] = ["TeamIdentifier": ["TEAM123456"], "Entitlements": ["aps-environment": "development"]]
        let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let profile = Data([0x30, 0x82, 0x01, 0x02]) + xml + Data([0xA0, 0x00, 0x31])
        #expect(CompanionProvisioning.apsEnvironment(in: profile) == "development")
        #expect(CompanionProvisioning.teamID(in: profile) == "TEAM123456")
        #expect(CompanionProvisioning.apsEnvironment(in: nil) == "production")
        #expect(CompanionProvisioning.teamID(in: Data("nothing here".utf8)) == nil)
    }

    @Test func liveActivityMessageRoundTripsAndNamesItsToken() throws {
        let liveActivity = CompanionMessage.LiveActivity(token: Data([0x0A, 0xFF, 0x01]), bundleID: "com.example.App",
                                                         environment: "development", teamID: "TEAM123456",
                                                         startedAt: now, inFront: false)
        #expect(liveActivity.tokenHex == "0aff01")
        let message = CompanionMessage(liveActivity: liveActivity, pushesLiveActivity: true)
        let decoded = try CompanionMessage(line: message.line().dropLast())
        #expect(decoded.liveActivity == liveActivity)
        #expect(decoded.pushesLiveActivity == true)
    }

    @Test func pairingsKeepAPhonesLiveActivityAndReadFilesFromBefore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("companion.json")
        let liveActivity = CompanionMessage.LiveActivity(token: Data([1, 2]), bundleID: "com.example.App",
                                                         environment: "production", teamID: nil, startedAt: now, inFront: true)
        let pairings = CompanionPairings(phones: [.init(id: "p", name: "iPhone", pairedAt: now, liveActivity: liveActivity)])
        try pairings.save(to: url)
        #expect(CompanionPairings.load(from: url).phones.first?.liveActivity == liveActivity)

        try Data(#"{"macID":"m","port":50000,"phones":[{"id":"p","name":"iPhone","pairedAt":"2027-01-15T08:00:00Z"}]}"#.utf8)
            .write(to: url)
        let old = CompanionPairings.load(from: url)
        #expect(old.phones.count == 1)
        #expect(old.phones.first?.liveActivity == nil)
    }
}
