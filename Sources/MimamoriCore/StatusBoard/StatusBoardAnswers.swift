import CryptoKit
import Foundation

/// The browsers paired to answer permission requests from the page, kept in `browsers.json`
/// beside the state file. Their secrets are in the Keychain (`CompanionKeychain.browsers`).
public struct StatusBoardPairings: Codable, Hashable, Sendable {
    public struct Browser: Codable, Hashable, Sendable, Identifiable {
        /// The pairing's id: the name its secret is kept under, which the page answers with.
        public var id: String
        /// What it was named when paired, "Kitchen iPad": the feed says an answer came from it.
        public var name: String
        public var pairedAt: Date
        public var lastAnsweredAt: Date?

        public init(id: String, name: String, pairedAt: Date, lastAnsweredAt: Date? = nil) {
            self.id = id
            self.name = name
            self.pairedAt = pairedAt
            self.lastAnsweredAt = lastAnsweredAt
        }
    }

    public var browsers: [Browser]

    public init(browsers: [Browser] = []) {
        self.browsers = browsers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        browsers = c.decode(.browsers, or: [])
    }

    /// Each paired browser's name, by its pairing's id.
    public var names: [String: String] {
        Dictionary(browsers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// The file's pairings, or none when there is no file yet or it can't be read.
    public static func load(from url: URL) -> StatusBoardPairings {
        guard let data = try? Data(contentsOf: url) else { return StatusBoardPairings() }
        return (try? decoder.decode(StatusBoardPairings.self, from: data)) ?? StatusBoardPairings()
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

extension CompanionKeychain {
    /// Paired browsers' secrets, apart from the iPhones'.
    public static let browsers = CompanionKeychain(service: "com.kevinross.Mimamori.browser", label: "Mimamori browser pairing")
}

/// A new browser pairing, and the link that hands it to the browser: the board's HTTPS link with
/// the pairing in its fragment, `…/b/<key>/#pair=<id>.<secret>`. Browsers never send a link's
/// fragment, so the secret is in no request; the page keeps it and clears the address bar.
public struct StatusBoardPairingCode: Sendable, Equatable {
    public var id: String
    public var secret: Data

    public init(id: String, secret: Data) {
        self.id = id
        self.secret = secret
    }

    /// A new id, URL-safe like the board's key, and 32 random bytes of secret.
    public static func make() -> StatusBoardPairingCode {
        StatusBoardPairingCode(id: StatusBoardKey.make(), secret: CompanionKey.newSecret())
    }

    public var key: CompanionKey { CompanionKey(identity: id, secret: secret) }

    public var fragment: String { "pair=\(id).\(Base64URL.encode(secret))" }

    /// The pairing in a link's fragment, without its "#", or nil for anything else.
    public init?(fragment: String) {
        guard fragment.hasPrefix("pair=") else { return nil }
        let parts = fragment.dropFirst("pair=".count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, StatusBoardKey.isValid(String(parts[0])),
              let secret = Base64URL.decode(String(parts[1])), secret.count == 32 else { return nil }
        self.init(id: String(parts[0]), secret: secret)
    }

    /// The link to pair with, over HTTPS on `host`, such as the Mac's name on its tailnet, with
    /// `port` only when it isn't 443.
    public func link(host: String, port: Int? = nil, key: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = port == 443 ? nil : port
        components.path = StatusBoardRoute.path(forKey: key)
        components.fragment = fragment
        return components.url
    }
}

/// Nonces for answers from paired browsers. Each answer must carry one the Mac made in the last
/// minute, and each counts once, so an answer seen on its way can't be sent again.
public struct StatusBoardNonces: Sendable {
    public static let lifetime: TimeInterval = 60
    /// Plenty for a few pages answering at once. Past it the oldest go, so asking can't fill memory.
    public static let capacity = 32

    private struct Issued: Sendable {
        var nonce: String
        var at: Date
    }

    private var issued: [Issued] = []

    public init() {}

    /// A new nonce, 32 random bytes in URL-safe Base64.
    public mutating func issue(now: Date = Date()) -> String {
        drop(before: now)
        let nonce = Base64URL.encode(CompanionProof.newNonce())
        issued.append(Issued(nonce: nonce, at: now))
        if issued.count > Self.capacity { issued.removeFirst(issued.count - Self.capacity) }
        return nonce
    }

    /// Whether `nonce` was issued in the last minute and not used yet. It can't be used again.
    public mutating func redeem(_ nonce: String, now: Date = Date()) -> Bool {
        drop(before: now)
        guard let index = issued.firstIndex(where: { $0.nonce == nonce }) else { return false }
        issued.remove(at: index)
        return true
    }

    private mutating func drop(before now: Date) {
        issued.removeAll { now.timeIntervalSince($0.at) > Self.lifetime || $0.at > now }
    }
}

/// A paired browser's answer, as the page posts it to `answer`: `message`, the JSON of a
/// `Message` as the page wrote it, and `mac`, an HMAC-SHA256 under the pairing's secret of the
/// label "mimamori-browser-answer-v1" and a newline, then `message`'s UTF-8 bytes. The Mac checks
/// the HMAC over the very text sent before reading it, so neither side need write JSON the same
/// way as the other.
public struct StatusBoardAnswer: Codable, Sendable, Equatable {
    public struct Message: Codable, Sendable, Equatable {
        /// The pairing again, under the HMAC, so an answer can't be passed off as another's.
        public var pairing: String
        /// From `challenge`: makes the answer good once, within the minute.
        public var nonce: String
        /// The permission request it answers (`AgentWidgetSnapshot.PermissionRequest.id`).
        public var request: String
        public var allow: Bool
        /// Each question's text → its answer, for a request that asks questions.
        public var answers: [String: String]?

        public init(pairing: String, nonce: String, request: String, allow: Bool, answers: [String: String]? = nil) {
            self.pairing = pairing
            self.nonce = nonce
            self.request = request
            self.allow = allow
            self.answers = answers
        }
    }

    /// Which pairing's secret to check the HMAC with.
    public var pairing: String
    public var message: String
    /// The HMAC, in URL-safe Base64.
    public var mac: String

    public init(pairing: String, message: String, mac: String) {
        self.pairing = pairing
        self.message = message
        self.mac = mac
    }

    /// Names what the HMAC is for, so it can't be taken for any other use of the secret.
    static let label = "mimamori-browser-answer-v1\n"

    static func code(for message: String, secret: Data) -> Data {
        let signed = Data((label + message).utf8)
        return Data(HMAC<SHA256>.authenticationCode(for: signed, using: SymmetricKey(data: secret)))
    }

    /// `message` signed with `secret`, as the page sends it.
    public static func make(_ message: Message, secret: Data) throws -> StatusBoardAnswer {
        let text = String(decoding: try JSONEncoder().encode(message), as: UTF8.self)
        return StatusBoardAnswer(pairing: message.pairing, message: text, mac: Base64URL.encode(code(for: text, secret: secret)))
    }

    /// Whether `mac` is `secret`'s HMAC of `message`, compared in constant time.
    func isSigned(with secret: Data) -> Bool {
        guard let code = Base64URL.decode(mac) else { return false }
        let signed = Data((Self.label + message).utf8)
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: signed, using: SymmetricKey(data: secret))
    }
}

/// Whether a post from the page may have a nonce, or settle a permission request. Allow runs a
/// command on the Mac, so on top of `CompanionAnswerCheck`'s rules a post counts only:
/// - over a loopback connection: through `tailscale serve`, which brings HTTPS, or from a browser on
///   the Mac itself. Over plain HTTP, someone on the network could rewrite the page on its way and
///   take its secret;
/// - from the board's own page, by its `Origin`, and as JSON, which another site's page can't send
///   without asking first, and the board never says yes;
/// - from a paired browser, signed with its secret, with a nonce used once.
public enum StatusBoardAnswerCheck {
    public enum Verdict: Equatable, Sendable {
        /// Settle the request, recording it as answered on the browser named `browser`.
        case answer(requestID: String, allow: Bool, browser: String, pairing: String)
        /// Answer the request's questions with `answers`.
        case answers(requestID: String, answers: [String: String], browser: String, pairing: String)
        /// Change nothing, and tell the page why, with the status to send.
        case refuse(StatusBoardStatus, String)
    }

    /// Why a post can't be taken, whatever it says, or nil if it can be read: the checks a nonce
    /// needs as much as an answer.
    /// - Parameter origins: the page's own origins, such as `https://mac.tailnet.ts.net` and
    ///   `http://localhost:8737`.
    public static func refusal(of request: StatusBoardRequest, fromLoopback: Bool,
                               origins: Set<String>) -> (status: StatusBoardStatus, reason: String)? {
        guard fromLoopback else {
            return (.forbidden, "Answer from the page over HTTPS, through Tailscale, or in a browser on the Mac itself. "
                + "Over plain HTTP, someone on the network could change what the page sends.")
        }
        let allowed = Set(origins.map { $0.lowercased() })
        guard let origin = request.headers["origin"]?.lowercased(), allowed.contains(origin) else {
            return (.forbidden, "That didn't come from Mimamori's page.")
        }
        let type = request.headers["content-type"]?.split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard type == "application/json" else { return (.unsupportedMediaType, "Send it as JSON.") }
        return nil
    }

    /// What to answer a post to `challenge`: a new nonce for the page's next answer, or why not.
    public static func challenge(_ request: StatusBoardRequest, fromLoopback: Bool, origins: Set<String>,
                                 nonces: inout StatusBoardNonces, now: Date = Date()) -> StatusBoardResponse {
        if let refused = refusal(of: request, fromLoopback: fromLoopback, origins: origins) {
            return .json(StatusBoardPostResult(accepted: false, reason: refused.reason), status: refused.status)
        }
        return .json(StatusBoardPostResult(nonce: nonces.issue(now: now)))
    }

    /// What to do with a post to `answer`.
    /// - Parameters:
    ///   - browsers: paired browsers' names, by pairing id.
    ///   - secret: a pairing's secret, from the Keychain; nil when it has none.
    ///   - nonces: the nonces given out; the one the answer carries is used up.
    ///   - answering: "Answer permission requests in Mimamori" is on.
    ///   - pending: the ids of the requests waiting for an answer now.
    ///   - questions: the questions' texts of each waiting request that asks some, by its id.
    public static func verdict(for request: StatusBoardRequest, fromLoopback: Bool, origins: Set<String>,
                               browsers: [String: String], secret: (String) -> Data?, nonces: inout StatusBoardNonces,
                               now: Date = Date(), answering: Bool, pending: Set<String>,
                               questions: [String: Set<String>] = [:]) -> Verdict {
        if let refused = refusal(of: request, fromLoopback: fromLoopback, origins: origins) {
            return .refuse(refused.status, refused.reason)
        }
        guard let answer = try? JSONDecoder().decode(StatusBoardAnswer.self, from: request.body) else {
            return .refuse(.badRequest, "Mimamori couldn't read that answer.")
        }
        guard let browser = browsers[answer.pairing], let key = secret(answer.pairing) else {
            return .refuse(.forbidden, "This browser isn't paired with the Mac any more. Pair it again in Mimamori's Settings › Browser.")
        }
        guard answer.isSigned(with: key) else {
            return .refuse(.forbidden, "This browser's pairing doesn't match the Mac's. Pair it again in Mimamori's Settings › Browser.")
        }
        guard let message = try? JSONDecoder().decode(StatusBoardAnswer.Message.self, from: Data(answer.message.utf8)),
              message.pairing == answer.pairing else {
            return .refuse(.badRequest, "Mimamori couldn't read that answer.")
        }
        guard nonces.redeem(message.nonce, now: now) else {
            return .refuse(.forbidden, "That answer was sent already, or took over a minute to arrive. Try again.")
        }
        // The page always shows a request's questions; Allow without their answers would leave
        // them to the agent's own prompt.
        if questions[message.request] != nil, message.answers == nil, message.allow {
            return .refuse(.conflict, "Answer every question, then send them again.")
        }
        let asked = CompanionMessage.Answer(requestID: message.request, allow: message.allow, answers: message.answers)
        let verdict = CompanionAnswerCheck.verdict(for: asked, pairingID: answer.pairing, phones: [answer.pairing: browser],
                                                   answering: answering, pending: pending, questions: questions)
        switch verdict {
        case .answer(let requestID, let allow, _):
            return .answer(requestID: requestID, allow: allow, browser: browser, pairing: answer.pairing)
        case .answers(let requestID, let answers, _):
            return .answers(requestID: requestID, answers: answers, browser: browser, pairing: answer.pairing)
        case .refuse(let reason):
            return .refuse(.conflict, reason)
        }
    }
}

/// How the board answers a post: a nonce, or whether an answer settled its request.
public struct StatusBoardPostResult: Codable, Sendable, Equatable {
    public var nonce: String?
    public var accepted: Bool?
    /// Why not, in a sentence for the page.
    public var reason: String?

    public init(nonce: String? = nil, accepted: Bool? = nil, reason: String? = nil) {
        self.nonce = nonce
        self.accepted = accepted
        self.reason = reason
    }
}

/// URL-safe Base64 without padding, as links and the page's JavaScript write it.
enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
