import Foundation

/// The iPhones paired with this Mac, and the id the Mac advertises itself by. Kept in
/// `companion.json` beside the state file; the pairings' secrets are in the Keychain.
public struct CompanionPairings: Codable, Hashable, Sendable {
    public struct Phone: Codable, Hashable, Sendable, Identifiable {
        /// The pairing's id: the name its key is kept under, which the phone connects with.
        public var id: String
        public var name: String
        public var model: String?
        public var pairedAt: Date
        public var lastSeen: Date?
        /// It said, last time it connected, that it reads its records in iCloud away from home.
        public var readsCloud: Bool?
        /// The kinds of alert it said it tells you of; nil for all.
        public var cloudAlerts: [String]?
        /// Where to push its Live Activity, as it last said; kept, so pushes go on after the Mac
        /// restarts while the phone is away.
        public var liveActivity: CompanionMessage.LiveActivity?
        /// When it said so: over the connection, when the Mac heard it; through iCloud, when the
        /// phone wrote it. An iCloud record older than this is old news.
        public var liveActivitySaidAt: Date?

        /// Whether a `LiveActivity` record the phone wrote at `writtenAt` says something newer than
        /// what the Mac has.
        public func takesCloudLiveActivity(writtenAt: Date) -> Bool {
            liveActivitySaidAt.map { writtenAt > $0 } ?? true
        }

        public init(id: String, name: String, model: String? = nil, pairedAt: Date, lastSeen: Date? = nil,
                    readsCloud: Bool? = nil, cloudAlerts: [String]? = nil, liveActivity: CompanionMessage.LiveActivity? = nil) {
            self.id = id
            self.name = name
            self.model = model
            self.pairedAt = pairedAt
            self.lastSeen = lastSeen
            self.readsCloud = readsCloud
            self.cloudAlerts = cloudAlerts
            self.liveActivity = liveActivity
        }
    }

    /// Random, made once: what a phone recognizes this Mac by in its Bonjour record, whatever the
    /// Mac is called.
    public var macID: String
    public var phones: [Phone]
    /// The port the Mac listens on, kept from one launch to the next, so a phone away from the
    /// network, which can't look it up with Bonjour, finds it where it was. Made once, at random
    /// among the ports nothing registers; replaced by the one the system picks if it's ever taken.
    public var port: UInt16

    public init(macID: String = UUID().uuidString, phones: [Phone] = [], port: UInt16 = Self.newPort()) {
        self.macID = macID
        self.phones = phones
        self.port = port
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        macID = c.decode(.macID, or: UUID().uuidString)
        phones = c.decode(.phones, or: [])
        port = c.decode(.port, or: Self.newPort())
    }

    /// A port in the dynamic range (49152–65535), which nothing claims for itself.
    public static func newPort() -> UInt16 {
        UInt16.random(in: 49_152...65_535)
    }

    /// The file's pairings, or none with a new Mac id when there is no file yet or it can't be read.
    public static func load(from url: URL) -> CompanionPairings {
        guard let data = try? Data(contentsOf: url) else { return CompanionPairings() }
        return (try? decoder.decode(CompanionPairings.self, from: data)) ?? CompanionPairings()
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(self).write(to: url, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
