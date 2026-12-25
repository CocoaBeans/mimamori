import CryptoKit
import Foundation

/// The companion's way to a phone away from home: records in the private iCloud database of the
/// account the Mac and the phone share, sealed with the phone's pairing secret, so Apple stores
/// only ciphertext and each phone can read only its own records.
///
/// Per paired phone, the Mac keeps a `Status` (the agents that need you, and their requests) and a
/// `Snapshot` (every agent, as the cards draw them), overwritten as they change, and makes an
/// `Alert` each time the phone should tell you something. The phone's push fires on new alerts
/// only, so a request answered on the Mac changes the status without a sound. The phone makes an
/// `Answer` for each Allow, Deny or set of answers it gives away from home, which the Mac acts on
/// and deletes, and keeps a `LiveActivity`, overwritten, saying where the Mac should push its Live
/// Activity while it can't tell the Mac directly.
public enum CompanionCloud {
    public static let containerID = "iCloud.com.kevinross.Mimamori"
    public static let zoneName = "Mimamori"

    /// Whether `bundle` was signed with the container's entitlements, which `Scripts/add-icloud.sh`
    /// notes in its Info.plist as it signs it: CloudKit stops code that asks for a container it
    /// isn't entitled to, and iOS gives an app no way to read its own entitlements.
    public static func isSigned(_ bundle: Bundle = .main) -> Bool {
        bundle.object(forInfoDictionaryKey: "MimamoriICloudContainer") as? String == containerID
    }

    public enum Kind: String, Sendable, CaseIterable {
        case status = "Status"
        case snapshot = "Snapshot"
        case alert = "Alert"
        case answer = "Answer"
        case liveActivity = "LiveActivity"
    }

    /// The records' fields. The payload is sealed; the rest is there to find records by.
    public enum Field {
        public static let payload = "payload"
        public static let writtenAt = "writtenAt"
        /// The pairing a record is for, so a phone can subscribe to its own alerts.
        public static let phone = "phone"
    }

    /// "Status-<pairing id>", "Snapshot-<pairing id>", "LiveActivity-<pairing id>": one each per
    /// phone, overwritten.
    public static func recordName(_ kind: Kind, pairingID: String) -> String {
        "\(kind.rawValue)-\(pairingID)"
    }

    /// A new alert's name, unique, so that saving it creates a record, which is what the phone's
    /// subscription fires on.
    public static func newAlertName(pairingID: String) -> String {
        "\(Kind.alert.rawValue)-\(pairingID)-\(UUID().uuidString)"
    }

    /// A new answer's name: "Answer-<pairing id>-<uuid>", so the record says whose it is.
    public static func newAnswerName(pairingID: String) -> String {
        "\(Kind.answer.rawValue)-\(pairingID)-\(UUID().uuidString)"
    }

    /// Whether `recordName` is an answer from `pairingID`'s phone.
    public static func isAnswer(_ recordName: String, from pairingID: String) -> Bool {
        let prefix = "\(Kind.answer.rawValue)-\(pairingID)-"
        return recordName.hasPrefix(prefix) && UUID(uuidString: String(recordName.dropFirst(prefix.count))) != nil
    }

    /// Whether `recordName` is `pairingID`'s phone's Live Activity record.
    public static func isLiveActivity(_ recordName: String, from pairingID: String) -> Bool {
        recordName == Self.recordName(.liveActivity, pairingID: pairingID)
    }
}

/// Seals and opens a phone's records: AES-GCM under a key derived from its pairing secret, with
/// the record's name authenticated alongside, so a sealed payload can't be moved to another
/// record, or another phone's, and still open.
public struct CompanionCloudSeal: Sendable {
    /// Names what the key is for, so it can't be mistaken for any other use of the secret.
    static let salt = Data("mimamori-companion-cloud-v1".utf8)
    private let key: SymmetricKey

    public init(secret: Data) {
        key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Self.salt,
                                     info: Data("records".utf8), outputByteCount: 32)
    }

    public func seal(_ plaintext: Data, recordName: String) throws -> Data {
        // `combined` is nil only for a nonce of a non-standard size; the default one is standard.
        try AES.GCM.seal(plaintext, using: key, authenticating: Data(recordName.utf8)).combined!
    }

    public func open(_ sealed: Data, recordName: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(recordName.utf8))
    }

    /// `value` as JSON, compressed, then sealed: snapshots repeat themselves, and the smaller the
    /// record, the less iCloud and the radio do.
    public func seal<Value: Encodable>(_ value: Value, recordName: String) throws -> Data {
        let json = try Self.encoder.encode(value)
        let compressed = try (json as NSData).compressed(using: .lzfse) as Data
        return try seal(compressed, recordName: recordName)
    }

    public func open<Value: Decodable>(_ type: Value.Type, from sealed: Data, recordName: String) throws -> Value {
        let compressed = try open(sealed, recordName: recordName)
        let json = try (compressed as NSData).decompressed(using: .lzfse) as Data
        return try Self.decoder.decode(type, from: json)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// What a `Status` record holds: the agents that need you or collide, with their requests.
public struct CompanionCloudStatus: Codable, Sendable, Hashable {
    public var writtenAt: Date
    public var agents: [AgentWidgetSnapshot.Agent]

    public init(writtenAt: Date, agents: [AgentWidgetSnapshot.Agent]) {
        self.writtenAt = writtenAt
        self.agents = agents
    }
}

/// What an `Alert` record holds: a notification as the phone would post it on the network
/// (`CompanionAlerts`), for its notification service to show away from home.
public struct CompanionCloudAlert: Codable, Sendable, Hashable {
    public var kind: String
    /// Stable per agent and kind, so a newer alert replaces an older one on the phone.
    public var id: String
    public var title: String
    public var body: String
    public var thread: String
    public var requestID: String?
    public var postedAt: Date

    public init(_ alert: CompanionAlerts.Alert, postedAt: Date) {
        kind = alert.kind.rawValue
        id = alert.id
        title = alert.title
        body = alert.body
        thread = alert.thread
        requestID = alert.requestID
        self.postedAt = postedAt
    }
}

/// What an `Answer` record holds: a phone's answer to a request, as it would send it on the network.
/// Sealed with the phone's key under the record's name, which names the phone, so it proves which
/// paired phone gave it, as the connection's challenge does.
public struct CompanionCloudAnswer: Codable, Sendable, Equatable {
    public var answer: CompanionMessage.Answer
    public var writtenAt: Date

    public init(answer: CompanionMessage.Answer, writtenAt: Date) {
        self.answer = answer
        self.writtenAt = writtenAt
    }
}

/// What a `LiveActivity` record holds: where the Mac should push the phone's Live Activity, as the
/// phone would say on the network. Sealed with the phone's key under the record's name, so it
/// proves which paired phone wrote it; `writtenAt` lets the Mac prefer what the phone said since.
public struct CompanionCloudLiveActivity: Codable, Sendable, Equatable {
    public var liveActivity: CompanionMessage.LiveActivity
    public var writtenAt: Date

    public init(liveActivity: CompanionMessage.LiveActivity, writtenAt: Date) {
        self.liveActivity = liveActivity
        self.writtenAt = writtenAt
    }
}

public extension CompanionCloudStatus {
    /// `snapshot` brought up to date with this status, when the status is the newer: the Mac
    /// writes the status at once and the snapshot at most once a minute, so who needs you and the
    /// requests come from the status. An agent the snapshot shows with a request the status no
    /// longer has was answered meanwhile, and loses its Allow and Deny.
    func applied(to snapshot: AgentWidgetSnapshot) -> AgentWidgetSnapshot {
        guard writtenAt > snapshot.writtenAt else { return snapshot }
        let current = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = snapshot
        result.agents = snapshot.agents.map { agent in
            if let newer = current[agent.id] { return newer }
            var settled = agent
            settled.permissionRequest = nil
            return settled
        }
        let shown = Set(snapshot.agents.map(\.id))
        result.agents += agents.filter { !shown.contains($0.id) }
        return result
    }
}
