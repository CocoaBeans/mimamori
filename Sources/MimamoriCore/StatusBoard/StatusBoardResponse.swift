import Foundation

/// A response from the status board, as bytes for the connection. Each closes its connection
/// when sent, except the event stream, which stays open.
public struct StatusBoardResponse: Sendable, Equatable {
    public struct Header: Sendable, Equatable {
        public var name: String
        public var value: String

        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    /// On every response. The key is in the page's address, so nothing may send the address
    /// elsewhere, and the page loads only its own files.
    public static let securityHeaders: [Header] = [
        Header("Cache-Control", "no-store"),
        Header("X-Content-Type-Options", "nosniff"),
        Header("Referrer-Policy", "no-referrer"),
        Header("Content-Security-Policy",
               "default-src 'self'; img-src 'self'; style-src 'self'; script-src 'self'; connect-src 'self'; "
               + "frame-ancestors 'none'; base-uri 'none'; form-action 'none'"),
    ]

    public var status: StatusBoardStatus
    public var headers: [Header]
    public var body: Data

    public init(status: StatusBoardStatus, headers: [Header] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func content(_ body: Data, type: String) -> StatusBoardResponse {
        StatusBoardResponse(status: .ok, headers: [Header("Content-Type", type)], body: body)
    }

    /// A status with its reason as plain text, for every answer that isn't content.
    public static func plain(_ status: StatusBoardStatus) -> StatusBoardResponse {
        let body = Data((status.reason + "\n").utf8)
        var headers = [Header("Content-Type", "text/plain; charset=utf-8")]
        if status == .methodNotAllowed { headers.append(Header("Allow", StatusBoardRoute.readMethods)) }
        return StatusBoardResponse(status: status, headers: headers, body: body)
    }

    /// 405, naming the methods the path does take.
    public static func methodNotAllowed(allow: String) -> StatusBoardResponse {
        var response = plain(.methodNotAllowed)
        response.headers = response.headers.map { $0.name == "Allow" ? Header("Allow", allow) : $0 }
        return response
    }

    /// `value` as JSON, for what the page posts: a nonce, or how its answer went.
    public static func json<Value: Encodable>(_ value: Value, status: StatusBoardStatus = .ok) -> StatusBoardResponse {
        let body = (try? StatusBoardPayload.encoder.encode(value)) ?? Data("{}".utf8)
        return StatusBoardResponse(status: status, headers: [Header("Content-Type", "application/json")], body: body)
    }

    public static func redirect(to location: String) -> StatusBoardResponse {
        var response = plain(.movedPermanently)
        response.headers.append(Header("Location", location))
        return response
    }

    /// The bytes to send: the head, then the body unless the request was HEAD.
    public func data(includingBody: Bool = true) -> Data {
        var all = headers
        all.append(Header("Content-Length", String(body.count)))
        all.append(Header("Connection", "close"))
        all.append(contentsOf: Self.securityHeaders)
        var data = Self.head(status: status, headers: all)
        if includingBody { data.append(body) }
        return data
    }

    static func head(status: StatusBoardStatus, headers: [Header]) -> Data {
        var text = "HTTP/1.1 \(status.rawValue) \(status.reason)\r\n"
        for header in headers {
            text += "\(header.name): \(header.value)\r\n"
        }
        text += "\r\n"
        return Data(text.utf8)
    }
}

/// The agents as server-sent events, which Safari's `EventSource` reads: the page hears of a change
/// at once instead of asking every few seconds.
public enum StatusBoardEventStream {
    /// How long a browser waits before connecting again after the stream drops, in milliseconds.
    public static let retry = 3000
    /// How often to send a comment while nothing changes, so a dropped connection is noticed.
    public static let heartbeatInterval: TimeInterval = 25

    /// The head that opens the stream, and how soon to reconnect. Without a length, the stream
    /// runs until the connection closes.
    public static func opening() -> Data {
        var headers = [StatusBoardResponse.Header("Content-Type", "text/event-stream; charset=utf-8")]
        headers.append(contentsOf: StatusBoardResponse.securityHeaders)
        var data = StatusBoardResponse.head(status: .ok, headers: headers)
        data.append(Data("retry: \(retry)\n\n".utf8))
        return data
    }

    /// One event carrying `payload`. Each of its lines goes in a `data:` field, and the browser
    /// joins them back with newlines.
    public static func event(_ payload: Data) -> Data {
        let text = String(decoding: payload, as: UTF8.self)
        var event = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            event += "data: \(line)\n"
        }
        event += "\n"
        return Data(event.utf8)
    }

    /// A comment, which the browser ignores.
    public static let heartbeat = Data(":\n\n".utf8)
}
