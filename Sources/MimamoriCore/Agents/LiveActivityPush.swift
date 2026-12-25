import CryptoKit
import Foundation

/// The Mac's side of the phone's Live Activity, sent by push through Apple's push service (APNs).
/// iOS takes no Live Activity updates from an app in the background, even one kept running, so
/// while the phone's app isn't in front the Mac sends them instead: what's pushed, when, how it's
/// signed, and what the service's answers mean.
public enum LiveActivityPush {
    /// The push service's limit for a Live Activity's payload.
    public static let payloadLimit = 4 * 1024
    /// As the phone sets it: unupdated this long, the Live Activity says so.
    public static let staleAfter: TimeInterval = 15 * 60
    /// iOS ends a Live Activity after 8 hours; pushes to one older do nothing.
    public static let lifetime: TimeInterval = 8 * 60 * 60

    /// The push service's address for `environment`'s tokens.
    public static func host(environment: String) -> String {
        environment == CompanionProvisioning.production ? "api.push.apple.com" : "api.sandbox.push.apple.com"
    }

    /// A Live Activity's pushes go to its app's bundle id with this ending.
    public static func topic(bundleID: String) -> String {
        "\(bundleID).push-type.liveactivity"
    }

    /// The push's JSON: `state` as the Live Activity's content, stamped `now`. ActivityKit reads the
    /// content with a plain `JSONDecoder`, so it's written with a plain `JSONEncoder`, dates and
    /// all. A state too big for the service drops tasks and steps, then rows.
    public static func payload(_ state: AgentsActivityState, at now: Date) throws -> Data {
        var state = state
        var data = try encode(state, at: now)
        var budget = AgentsActivityState.byteBudget
        while data.count > payloadLimit, budget > 0 {
            budget -= 512
            state.fit(budget: budget)
            data = try encode(state, at: now)
        }
        return data
    }

    private static func encode(_ state: AgentsActivityState, at now: Date) throws -> Data {
        let content = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state))
        let aps: [String: Any] = [
            "timestamp": Int(now.timeIntervalSince1970),
            "event": "update",
            "content-state": content,
            "stale-date": Int(now.addingTimeInterval(staleAfter).timeIntervalSince1970),
            // As the phone ranks it: who needs you above other apps' Live Activities.
            "relevance-score": state.needingYou > 0 ? 100 : 50,
        ]
        return try JSONSerialization.data(withJSONObject: ["aps": aps], options: [.sortedKeys])
    }
}

/// When the Mac pushes one phone's Live Activity, on the phone's own rules: a change in who needs
/// you, the agents shown or their states after a second, so a burst goes as one; a step or a task
/// moving on at most every 30 s; and nothing changing, again every 5 minutes, so it doesn't go
/// stale. iOS budgets high-priority pushes, so only the urgent ones are.
public struct LiveActivityPushSchedule: Sendable, Equatable {
    public static let coalesce: TimeInterval = 1
    public static let routineEvery: TimeInterval = 30
    public static let refreshEvery: TimeInterval = 5 * 60

    /// The push service's apns-priority: 10 is delivered at once and budgeted, 5 when it suits
    /// the phone.
    public enum Priority: Int, Sendable {
        case low = 5
        case high = 10
    }

    public struct Plan: Sendable, Equatable {
        public var at: Date
        public var priority: Priority

        public init(at: Date, priority: Priority) {
            self.at = at
            self.priority = priority
        }
    }

    public private(set) var sent: AgentsActivityState?
    public private(set) var sentAt: Date?
    /// When a push last went at high priority. iOS holds low-priority ones back as it likes, at
    /// times past the stale date (2026-12-24: stale four times in an afternoon while the Mac pushed
    /// every five minutes), so one goes at high priority at least this often.
    public private(set) var highSentAt: Date?

    public init() {}

    /// When to push `state` next. The first push, as the phone hands the Live Activity over, goes
    /// at once.
    public func plan(_ state: AgentsActivityState, now: Date) -> Plan {
        guard let sent, let sentAt else {
            return Plan(at: now, priority: priority(for: state, at: now))
        }
        let at: Date
        if state == sent {
            at = sentAt.addingTimeInterval(Self.refreshEvery)
        } else if state.isUrgent(comparedTo: sent) {
            at = now.addingTimeInterval(Self.coalesce)
        } else {
            at = max(now.addingTimeInterval(Self.coalesce), sentAt.addingTimeInterval(Self.routineEvery))
        }
        return Plan(at: at, priority: priority(for: state, at: at))
    }

    /// The priority to push `state` with at `date`: high when someone needs you anew, and when no
    /// push has gone at high priority for `refreshEvery`, so a fresh one is sure to arrive before
    /// the Live Activity goes stale.
    public func priority(for state: AgentsActivityState, at date: Date) -> Priority {
        if let sent {
            if state != sent, state.isUrgent(comparedTo: sent) { return .high }
        } else if state.needingYou > 0 {
            return .high
        }
        guard let highSentAt else { return .high }
        return date.timeIntervalSince(highSentAt) >= Self.refreshEvery ? .high : .low
    }

    public mutating func pushed(_ state: AgentsActivityState, at date: Date, priority: Priority = .low) {
        sent = state
        sentAt = date
        if priority == .high { highSentAt = date }
    }

    /// The phone updated the Live Activity itself meanwhile, or it's a new one: start again.
    /// When a high-priority push last went stays: handing over again needn't spend another.
    public mutating func forget() {
        sent = nil
        sentAt = nil
    }
}

/// The signed token the push service takes in place of a certificate: a JWT signed with a push key
/// (a .p8 file from the developer account) under its Key ID and team. The service turns down one
/// older than an hour, and one made again within 20 minutes, so each is used for 50.
public struct APNsProviderToken: Sendable, Equatable {
    public static let reuseFor: TimeInterval = 50 * 60

    public let value: String
    public let madeAt: Date
    public let keyID: String
    public let teamID: String

    public init(keyID: String, teamID: String, key: P256.Signing.PrivateKey, at date: Date) throws {
        let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID], options: [.sortedKeys])
        let claims = try JSONSerialization.data(withJSONObject: ["iss": teamID, "iat": Int(date.timeIntervalSince1970)],
                                                options: [.sortedKeys])
        let signed = Self.base64URL(header) + "." + Self.base64URL(claims)
        let signature = try key.signature(for: Data(signed.utf8))
        value = signed + "." + Self.base64URL(signature.rawRepresentation)
        madeAt = date
        self.keyID = keyID
        self.teamID = teamID
    }

    /// Whether it can still be used at `date` for `keyID` and `teamID`.
    public func isFresh(at date: Date, keyID: String, teamID: String) -> Bool {
        self.keyID == keyID && self.teamID == teamID && date.timeIntervalSince(madeAt) < Self.reuseFor
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A push key, as the developer account gives it: a .p8 file, named AuthKey_<Key ID>.p8.
public struct APNsKey: Codable, Sendable, Equatable {
    public var keyID: String
    /// The file's text: a PEM private key.
    public var pem: String

    public init(keyID: String, pem: String) {
        self.keyID = keyID
        self.pem = pem
    }

    public enum Problem: Error, LocalizedError, Equatable {
        case notAKey
        case noKeyID

        public var errorDescription: String? {
            switch self {
            case .notAKey: "That file isn't a push key. Download one from your Apple Developer account: Keys, with Apple Push Notifications service on."
            case .noKeyID: "Its Key ID isn't in the file's name. Keep the name the developer account gave it, AuthKey_ and the Key ID."
            }
        }
    }

    /// The key in `data`, from a file called `fileName`, checked that it signs.
    public init(fileName: String, data: Data) throws {
        guard let keyID = Self.keyID(fromFileName: fileName) else { throw Problem.noKeyID }
        guard let pem = String(data: data, encoding: .utf8), (try? P256.Signing.PrivateKey(pemRepresentation: pem)) != nil
        else { throw Problem.notAKey }
        self.init(keyID: keyID, pem: pem)
    }

    public func privateKey() throws -> P256.Signing.PrivateKey {
        try P256.Signing.PrivateKey(pemRepresentation: pem)
    }

    /// "AuthKey_ABC123DEFG.p8" → "ABC123DEFG": ten letters and digits.
    public static func keyID(fromFileName name: String) -> String? {
        let stem = (name as NSString).deletingPathExtension
        guard stem.hasPrefix("AuthKey_") else { return nil }
        let id = String(stem.dropFirst("AuthKey_".count))
        guard id.count == 10, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return id.uppercased()
    }
}

/// What the push service's answer to one push means for the next.
public enum APNsOutcome: Sendable, Equatable {
    case sent
    /// The token no longer reaches a Live Activity, or never did here: stop pushing to it.
    case tokenGone(String)
    /// The provider token is too old: make a new one and send again.
    case renewToken
    /// The key itself is turned down: nothing gets through until it's replaced.
    case keyProblem(String)
    /// Try again after this long.
    case later(TimeInterval)
    case failed(String)

    /// From the response's status, its JSON body's "reason", and its Retry-After header.
    public init(status: Int, reason: String?, retryAfter: TimeInterval? = nil) {
        switch (status, reason) {
        case (200, _):
            self = .sent
        case (410, _), (400, "BadDeviceToken"), (400, "ExpiredToken"):
            self = .tokenGone("The Live Activity is gone, or its token isn't for this push service (\(reason ?? "Unregistered")).")
        case (400, "DeviceTokenNotForTopic"), (400, "TopicDisallowed"), (400, "BadTopic"):
            self = .tokenGone("The push key's team can't push to this app (\(reason ?? "")): use a key from the team the iPhone app is signed by.")
        case (403, "ExpiredProviderToken"):
            self = .renewToken
        case (403, let reason):
            self = .keyProblem("Apple turned down the push key (\(reason ?? "Forbidden")). Check that it's a key with Apple Push Notifications service on, from the team the iPhone app is signed by.")
        case (429, _):
            self = .later(retryAfter ?? 60)
        case (500..., _):
            self = .later(retryAfter ?? 30)
        default:
            self = .failed("The push service said \(status)\(reason.map { " (\($0))" } ?? "").")
        }
    }
}
