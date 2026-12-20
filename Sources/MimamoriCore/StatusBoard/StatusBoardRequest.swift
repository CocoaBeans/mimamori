import Foundation

/// A request to the status board: the method and path of its request line, its headers, and for
/// a POST its body.
///
/// The board serves a page to a browser on the local network, such as an old iPad that can't run
/// the companion. It answers GET and HEAD, and POST for answers from a paired browser, one request
/// per connection: a request ends at the blank line after its headers, or for a POST once its
/// `Content-Length` of body has come, and anything sent after that is ignored.
public struct StatusBoardRequest: Sendable, Equatable {
    public var method: String
    /// The path, without the query. Percent escapes stay as sent: no file the board serves needs one.
    public var path: String
    /// Header names in lowercase. A repeated header keeps its last value.
    public var headers: [String: String]
    /// A POST's body; empty for the other methods, whatever they send.
    public var body: Data

    public init(method: String, path: String, headers: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

/// An HTTP status the board answers with.
public enum StatusBoardStatus: Int, Sendable {
    case ok = 200
    case movedPermanently = 301
    case badRequest = 400
    case forbidden = 403
    case notFound = 404
    case methodNotAllowed = 405
    case conflict = 409
    case lengthRequired = 411
    case contentTooLarge = 413
    case unsupportedMediaType = 415
    case headersTooLarge = 431

    public var reason: String {
        switch self {
        case .ok: "OK"
        case .movedPermanently: "Moved Permanently"
        case .badRequest: "Bad Request"
        case .forbidden: "Forbidden"
        case .notFound: "Not Found"
        case .methodNotAllowed: "Method Not Allowed"
        case .conflict: "Conflict"
        case .lengthRequired: "Length Required"
        case .contentTooLarge: "Content Too Large"
        case .unsupportedMediaType: "Unsupported Media Type"
        case .headersTooLarge: "Request Header Fields Too Large"
        }
    }
}

/// Collects a connection's bytes as they arrive, and reads the request once its head is complete.
public struct StatusBoardRequestReader: Sendable {
    public enum Outcome: Sendable, Equatable {
        /// The head isn't complete yet.
        case needMore
        case request(StatusBoardRequest)
        /// Not a request the board can read: answer with this status and close the connection.
        case invalid(StatusBoardStatus)
    }

    /// Far more than a browser sends for a GET (about a kilobyte), so a longer head is refused
    /// rather than held.
    public static let defaultLimit = 16 * 1024
    /// The most a POST may carry. An answer is a few hundred bytes, and answers to an agent's
    /// questions a few kilobytes.
    public static let bodyLimit = 16 * 1024

    private var buffer = Data()
    private let limit: Int

    public init(limit: Int = defaultLimit) {
        self.limit = limit
    }

    /// What the bytes so far make, with `data` added. Once it is a request or invalid, the
    /// connection has nothing more to read.
    public mutating func read(adding data: Data) -> Outcome {
        buffer.append(data)
        guard let end = Self.endOfHead(in: buffer) else {
            return buffer.count > limit ? .invalid(.headersTooLarge) : .needMore
        }
        guard end <= limit else { return .invalid(.headersTooLarge) }
        let head = Self.parse(buffer.prefix(end))
        guard case .request(var request) = head, request.method == "POST" else { return head }
        // The body is as long as Content-Length says: a browser's fetch always sends one, and
        // never chunks a body it has whole.
        guard request.headers["transfer-encoding"] == nil, let text = request.headers["content-length"],
              !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }), let length = Int(text) else {
            return .invalid(.lengthRequired)
        }
        guard length <= Self.bodyLimit else { return .invalid(.contentTooLarge) }
        guard buffer.count - end >= length else { return .needMore }
        request.body = buffer.subdata(in: end..<(end + length))
        return .request(request)
    }

    /// Where the head ends: just past its blank line. Lines end in CRLF, or in LF alone from a
    /// lenient client.
    private static func endOfHead(in data: Data) -> Int? {
        var lineStart = data.startIndex
        var index = data.startIndex
        while index < data.endIndex {
            if data[index] == 0x0A {
                let line = data[lineStart..<index]
                if line.isEmpty || (line.count == 1 && line.first == 0x0D) {
                    return data.distance(from: data.startIndex, to: index) + 1
                }
                lineStart = data.index(after: index)
            }
            index = data.index(after: index)
        }
        return nil
    }

    private static func parse(_ head: Data) -> Outcome {
        guard let text = String(data: head, encoding: .utf8) else { return .invalid(.badRequest) }
        // Swift reads CRLF as one Character, a newline like LF alone.
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // The blank line, and the empty piece after its newline.
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard let requestLine = lines.first else { return .invalid(.badRequest) }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0" else { return .invalid(.badRequest) }
        let method = String(parts[0])
        guard !method.isEmpty, method.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return .invalid(.badRequest) }
        // Only the origin form, "/path?query": the board is never a proxy.
        let target = parts[1]
        guard target.hasPrefix("/") else { return .invalid(.badRequest) }
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(.badRequest) }
            let name = line[..<colon]
            guard !name.isEmpty, !name.contains(where: { $0 == " " || $0 == "\t" }) else { return .invalid(.badRequest) }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name.lowercased()] = value
        }
        return .request(StatusBoardRequest(method: method, path: String(path), headers: headers))
    }
}
