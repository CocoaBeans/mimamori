import CryptoKit
import Foundation

/// A file of the status board's page, served from the app's resources.
public enum StatusBoardFile: String, CaseIterable, Sendable {
    case page = "index.html"
    case style = "board.css"
    case script = "board.js"
    /// What the page works out apart from drawing, which Core's tests run too.
    case core = "board-core.js"
    /// The Agents view's cards.
    case cards = "cards.js"
    /// Answering from a paired browser: its pairing, and signing its answers.
    case answers = "answers.js"
    /// The icon an iPad shows for the board on its Home Screen.
    case icon = "icon-180.png"

    public var contentType: String {
        switch self {
        case .page: "text/html; charset=utf-8"
        case .style: "text/css; charset=utf-8"
        case .script, .core, .cards, .answers: "text/javascript; charset=utf-8"
        case .icon: "image/png"
        }
    }
}

/// What a request to the status board asks for. Everything lives under `/b/<key>/`, so only a
/// browser given the board's link can read it.
public enum StatusBoardRoute: Sendable, Equatable {
    case file(StatusBoardFile)
    /// The agents, as `StatusBoardPayload`.
    case agents
    /// The agents as server-sent events, sent again each time they change.
    case events
    /// One agent's list of actions, as `StatusBoardActions`, by its id (`StatusBoardAgentID`).
    case actions(id: String)
    /// A nonce for a paired browser's next answer, by POST (`StatusBoardNonces`).
    case challenge
    /// A paired browser's answer to a request waiting for you, by POST (`StatusBoardAnswer`).
    case answer
    /// `/b/<key>` without its slash: the page's relative links need it.
    case redirect(to: String)
    case notFound
    /// The path is there, but not for this method; `allow` lists the methods it takes.
    case methodNotAllowed(allow: String)

    /// What the page reads takes GET and HEAD; what it sends, POST.
    public static let readMethods = "GET, HEAD"
    public static let sendMethods = "POST"

    /// The board's path for `key`, which its link ends with.
    public static func path(forKey key: String) -> String {
        "/b/\(key)/"
    }

    /// The board's link on `host`, such as the Mac's Bonjour name `name.local`, which stays the
    /// same when the Mac's address changes.
    public static func link(host: String, port: Int, key: String) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = path(forKey: key)
        return components.url
    }

    /// The route for a request, given the board's key. A wrong key is the same not-found as any
    /// other path, whatever the method, so a guess learns nothing.
    public init(method: String, path: String, key: String) {
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count >= 3, segments[0].isEmpty, segments[1] == "b",
              StatusBoardKey.matches(String(segments[2]), key) else {
            self = .notFound
            return
        }
        let target = Self.target(segments.dropFirst(3), key: key)
        switch target {
        case .notFound:
            self = .notFound
        case .challenge, .answer:
            self = method == "POST" ? target : .methodNotAllowed(allow: Self.sendMethods)
        default:
            self = method == "GET" || method == "HEAD" ? target : .methodNotAllowed(allow: Self.readMethods)
        }
    }

    /// What the path after `/b/<key>` names, whatever the method.
    private static func target(_ rest: ArraySlice<Substring>, key: String) -> StatusBoardRoute {
        let rest = Array(rest)
        if rest.isEmpty { return .redirect(to: path(forKey: key)) }
        if rest.count == 2, rest[0] == "actions", StatusBoardAgentID.isValid(String(rest[1])) {
            return .actions(id: String(rest[1]))
        }
        guard rest.count == 1 else { return .notFound }
        switch rest[0] {
        case "": return .file(.page)
        case "agents.json": return .agents
        case "events": return .events
        case "challenge": return .challenge
        case "answer": return .answer
        default: return StatusBoardFile(rawValue: String(rest[0])).map(StatusBoardRoute.file) ?? .notFound
        }
    }
}

/// The key in the board's link: the only thing that keeps others on the network from reading it.
public enum StatusBoardKey {
    /// URL-safe without escaping, so the link reads as typed.
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
    /// 16 characters of 64 make 96 bits: far past guessing over a network.
    public static let length = 16

    /// A new key, from the system's secure random numbers.
    public static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet[Int(generator.next(upperBound: UInt8(alphabet.count)))] })
    }

    /// Whether a stored key can be used as it is, or a new one is needed.
    public static func isValid(_ key: String) -> Bool {
        key.count >= length && key.allSatisfy { alphabet.contains($0) }
    }

    /// Compares a key from a request with the board's, taking as long whichever character differs.
    public static func matches(_ candidate: String, _ key: String) -> Bool {
        let a = Array(candidate.utf8)
        let b = Array(key.utf8)
        guard !b.isEmpty, a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices {
            difference |= a[index] ^ b[index]
        }
        return difference == 0
    }
}

/// Names an agent to the page without its worktree path, which names the home folder: an HMAC of
/// the path under the board's key. It stays the same while the link does, and a new link makes new
/// ones.
public enum StatusBoardAgentID {
    /// 64 bits, in hex: enough that two worktrees never share one.
    public static let length = 16

    public static func make(for worktreePath: String, key: String) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(worktreePath.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return code.prefix(length / 2).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether `id` could be one: the route turns anything else away before looking it up.
    public static func isValid(_ id: String) -> Bool {
        id.count == length && id.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}
