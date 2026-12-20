import Foundation
import Network
import Testing
@testable import MimamoriCore

@Suite("Status board: posts")
struct StatusBoardPostTests {
    private func read(_ text: String) -> StatusBoardRequestReader.Outcome {
        var reader = StatusBoardRequestReader()
        return reader.read(adding: Data(text.utf8))
    }

    private func post(_ headers: String, _ body: String = "") -> String {
        "POST /b/k/answer HTTP/1.1\r\nHost: mac.tail.ts.net\r\n\(headers)\r\n\(body)"
    }

    @Test func readsAPostsBody() {
        let outcome = read(post("Content-Type: application/json\r\nContent-Length: 11\r\n", #"{"a":"bcd"}"#))
        let expected = StatusBoardRequest(method: "POST", path: "/b/k/answer",
                                          headers: ["host": "mac.tail.ts.net", "content-type": "application/json",
                                                    "content-length": "11"],
                                          body: Data(#"{"a":"bcd"}"#.utf8))
        #expect(outcome == .request(expected))
    }

    @Test func waitsForTheWholeBodyAndIgnoresWhatFollows() {
        var reader = StatusBoardRequestReader()
        #expect(reader.read(adding: Data(post("Content-Length: 4\r\n").utf8)) == .needMore)
        #expect(reader.read(adding: Data("ab".utf8)) == .needMore)
        guard case .request(let request) = reader.read(adding: Data("cdEXTRA".utf8)) else {
            Issue.record("No request")
            return
        }
        #expect(request.body == Data("abcd".utf8))
    }

    @Test func keepsNoBodyForAGet() {
        let outcome = read("GET /b/k/ HTTP/1.1\r\nContent-Length: 3\r\n\r\nabc")
        #expect(outcome == .request(StatusBoardRequest(method: "GET", path: "/b/k/", headers: ["content-length": "3"])))
    }

    @Test(arguments: ["", "Content-Length: \r\n", "Content-Length: -1\r\n", "Content-Length: +4\r\n",
                      "Content-Length: four\r\n", "Content-Length: 99999999999999999999999\r\n"])
    func refusesAPostWithoutItsLength(_ headers: String) {
        #expect(read(post(headers, "abcd")) == .invalid(.lengthRequired))
    }

    @Test(arguments: ["Transfer-Encoding: chunked\r\nContent-Length: 4\r\n", "Transfer-Encoding: gzip, chunked\r\n",
                      "Transfer-Encoding: identity\r\n"])
    func refusesABodyItCantTellTheLengthOf(_ headers: String) {
        #expect(read(post(headers, "4\r\nabcd\r\n0\r\n\r\n")) == .invalid(.badRequest))
    }

    /// As `tailscale serve` passes on a body that came over HTTP/2 without its length.
    @Test func readsAChunkedBody() {
        let chunked = "Transfer-Encoding: Chunked\r\nContent-Type: application/json\r\n"
        let body = "4\r\n{\"a\"\r\nC;name=value\r\n:\"bcdefghi\"}\r\n0\r\nX-Trailer: 1\r\n\r\nEXTRA"
        guard case .request(let request) = read(post(chunked, body)) else {
            Issue.record("No request")
            return
        }
        #expect(request.body == Data(#"{"a":"bcdefghi"}"#.utf8))
        guard case .request(let lenient) = read(post(chunked, "3\nabc\n0\n\n")) else {
            Issue.record("No request from bare newlines")
            return
        }
        #expect(lenient.body == Data("abc".utf8))
    }

    @Test func waitsForTheLastChunk() {
        var reader = StatusBoardRequestReader()
        #expect(reader.read(adding: Data(post("Transfer-Encoding: chunked\r\n").utf8)) == .needMore)
        for piece in ["1", "0\r", "\n0123456789abcdef", "\r\n", "0\r\n", "\r"] {
            #expect(reader.read(adding: Data(piece.utf8)) == .needMore, "after \(piece.debugDescription)")
        }
        guard case .request(let request) = reader.read(adding: Data("\n".utf8)) else {
            Issue.record("No request")
            return
        }
        #expect(request.body == Data("0123456789abcdef".utf8))
    }

    @Test(arguments: ["x\r\nabc\r\n0\r\n\r\n", "-3\r\nabc\r\n0\r\n\r\n", "+3\r\nabc\r\n0\r\n\r\n",
                      "3\r\nabcd\r\n0\r\n\r\n", "\r\nabc\r\n0\r\n\r\n", "123456789\r\n"])
    func refusesAChunkItCantRead(_ body: String) {
        #expect(read(post("Transfer-Encoding: chunked\r\n", body)) == .invalid(.badRequest))
    }

    @Test func refusesChunksPastTheLimit() {
        let limit = StatusBoardRequestReader.bodyLimit
        let over = String(limit + 1, radix: 16)
        #expect(read(post("Transfer-Encoding: chunked\r\n", "\(over)\r\n")) == .invalid(.contentTooLarge))
        let half = String(limit / 2 + 1, radix: 16)
        let first = "\(half)\r\n" + String(repeating: "a", count: limit / 2 + 1) + "\r\n"
        #expect(read(post("Transfer-Encoding: chunked\r\n", first + "\(half)\r\n")) == .invalid(.contentTooLarge))
        #expect(read(post("Transfer-Encoding: chunked\r\n", String(repeating: "0", count: 2000))) == .invalid(.badRequest))
    }

    @Test func refusesABodyPastTheLimitBeforeItComes() {
        let limit = StatusBoardRequestReader.bodyLimit
        #expect(read(post("Content-Length: \(limit + 1)\r\n")) == .invalid(.contentTooLarge))
        #expect(read(post("Content-Length: \(limit)\r\n")) == .needMore)
    }
}

@Suite("Status board: answer routes")
struct StatusBoardAnswerRouteTests {
    private let key = "AbCdEfGhIjKlMnOp"

    private func route(_ path: String, _ method: String = "POST") -> StatusBoardRoute {
        StatusBoardRoute(method: method, path: path, key: key)
    }

    @Test func takesAnswersByPostOnly() {
        #expect(route("/b/\(key)/challenge") == .challenge)
        #expect(route("/b/\(key)/answer") == .answer)
        #expect(route("/b/\(key)/challenge", "GET") == .methodNotAllowed(allow: "POST"))
        #expect(route("/b/\(key)/answer", "HEAD") == .methodNotAllowed(allow: "POST"))
        #expect(route("/b/\(key)/answer/") == .notFound)
        #expect(route("/b/AbCdEfGhIjKlMnOq/answer") == .notFound)
        #expect(route("/b/\(key)/answer", "GET") != .answer)
    }

    @Test func answersInJSON() throws {
        let response = StatusBoardResponse.json(StatusBoardPostResult(accepted: false, reason: "No."), status: .conflict)
        #expect(response.status == .conflict)
        #expect(response.headers.contains(StatusBoardResponse.Header("Content-Type", "application/json")))
        let sent = try JSONSerialization.jsonObject(with: response.body) as? [String: Any]
        #expect(sent?["accepted"] as? Bool == false)
        #expect(sent?["reason"] as? String == "No.")
        #expect(sent?["nonce"] == nil)
    }
}

@Suite("Status board: pairing browsers")
struct StatusBoardPairingTests {
    @Test func putsTheSecretInTheLinksFragment() throws {
        let code = StatusBoardPairingCode(id: "AbCdEfGhIjKlMnOp", secret: Data(repeating: 0xFB, count: 32))
        let link = try #require(code.link(host: "mac.tail1234.ts.net", key: "QrStUvWxYz012345"))
        #expect(link.absoluteString == "https://mac.tail1234.ts.net/b/QrStUvWxYz012345/#pair=AbCdEfGhIjKlMnOp."
            + "-_v7-_v7-_v7-_v7-_v7-_v7-_v7-_v7-_v7-_v7-_s")
        #expect(StatusBoardPairingCode(fragment: try #require(link.fragment)) == code)
        #expect(code.link(host: "mac.tail1234.ts.net", port: 443, key: "QrStUvWxYz012345") == link)
        #expect(code.link(host: "mac.tail1234.ts.net", port: 8443, key: "k")?.absoluteString.hasPrefix("https://mac.tail1234.ts.net:8443/b/k/#pair=") == true)
    }

    @Test func makesNewPairingsEachTime() {
        let one = StatusBoardPairingCode.make()
        let two = StatusBoardPairingCode.make()
        #expect(one.id != two.id)
        #expect(one.secret != two.secret)
        #expect(one.secret.count == 32)
        #expect(StatusBoardKey.isValid(one.id))
        #expect(StatusBoardPairingCode(fragment: one.fragment) == one)
    }

    @Test(arguments: ["", "pair=", "pair=AbCdEfGhIjKlMnOp", "pair=short.AAAA", "key=AbCdEfGhIjKlMnOp.AAAA",
                      "pair=AbCdEfGhIjKlMnOp.AAAA", "pair=AbCdEfGhIjKlMnOp.a.b",
                      "pair=AbCdEfGhIjKlMnOp.+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/+/"])
    func refusesWhatIsNotAPairing(_ fragment: String) {
        #expect(StatusBoardPairingCode(fragment: fragment) == nil)
    }

    @Test func keepsPairedBrowsersInAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("browsers.json")
        #expect(StatusBoardPairings.load(from: url).browsers.isEmpty)

        let pairedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let pairings = StatusBoardPairings(browsers: [.init(id: "AbCdEfGhIjKlMnOp", name: "Kitchen iPad", pairedAt: pairedAt)])
        try pairings.save(to: url)
        #expect(StatusBoardPairings.load(from: url) == pairings)
        #expect(StatusBoardPairings.load(from: url).names == ["AbCdEfGhIjKlMnOp": "Kitchen iPad"])
        // Not one secret in the file: they're in the Keychain.
        #expect(!(try String(contentsOf: url, encoding: .utf8)).contains("secret"))

        try Data("not json".utf8).write(to: url)
        #expect(StatusBoardPairings.load(from: url).browsers.isEmpty)
    }

    @Test func keepsBrowsersSecretsApartFromPhones() {
        #expect(CompanionKeychain.browsers.service != CompanionKeychain.standard.service)
        #expect(CompanionKeychain.browsers.label == "Mimamori browser pairing")
        #expect(CompanionKeychain.standard.label == "Mimamori companion pairing")
    }
}

@Suite("Status board: nonces")
struct StatusBoardNonceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func usesEachNonceOnce() {
        var nonces = StatusBoardNonces()
        let nonce = nonces.issue(now: now)
        #expect(nonce.count == 43)
        let first = nonces.redeem(nonce, now: now)
        let again = nonces.redeem(nonce, now: now)
        let unknown = nonces.redeem("never-issued", now: now)
        #expect(first)
        #expect(!again)
        #expect(!unknown)
    }

    @Test func keepsEachForAMinute() {
        var nonces = StatusBoardNonces()
        let kept = nonces.issue(now: now)
        let late = nonces.issue(now: now)
        let inTime = nonces.redeem(kept, now: now.addingTimeInterval(60))
        let tooLate = nonces.redeem(late, now: now.addingTimeInterval(61))
        #expect(inTime)
        #expect(!tooLate)
    }

    @Test func dropsTheOldestPastItsCapacity() {
        var nonces = StatusBoardNonces()
        let issued = (0...StatusBoardNonces.capacity).map { _ in nonces.issue(now: now) }
        #expect(Set(issued).count == issued.count)
        let oldest = nonces.redeem(issued[0], now: now)
        let next = nonces.redeem(issued[1], now: now)
        let newest = nonces.redeem(issued[StatusBoardNonces.capacity], now: now)
        #expect(!oldest)
        #expect(next)
        #expect(newest)
    }
}

@Suite("Status board: answers from a browser")
struct StatusBoardAnswerCheckTests {
    /// The nonces given out, held by reference so a check can use one up inside `#expect`.
    private final class Nonces {
        var store = StatusBoardNonces()

        func issue(now: Date) -> String { store.issue(now: now) }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let origin = "https://mac.tail1234.ts.net"
    private let pairing = "AbCdEfGhIjKlMnOp"
    private let secret = Data(repeating: 7, count: 32)
    private let other = "QrStUvWxYz012345"
    private let otherSecret = Data(repeating: 9, count: 32)

    /// The page's post: `answer` as JSON, from `origin`.
    private func post(_ answer: StatusBoardAnswer, origin: String? = nil, type: String = "application/json") throws -> StatusBoardRequest {
        var headers = ["content-type": type, "host": "mac.tail1234.ts.net"]
        headers["origin"] = origin ?? self.origin
        return StatusBoardRequest(method: "POST", path: "/b/k/answer", headers: headers, body: try JSONEncoder().encode(answer))
    }

    private func signed(_ request: String = "r1", allow: Bool = true, answers: [String: String]? = nil, nonce: String,
                        pairing: String? = nil, secret: Data? = nil) throws -> StatusBoardAnswer {
        let message = StatusBoardAnswer.Message(pairing: pairing ?? self.pairing, nonce: nonce, request: request,
                                                allow: allow, answers: answers)
        return try StatusBoardAnswer.make(message, secret: secret ?? self.secret)
    }

    private func verdict(_ request: StatusBoardRequest, nonces: Nonces, fromLoopback: Bool = true,
                         answering: Bool = true, pending: Set<String> = ["r1", "r2"],
                         questions: [String: Set<String>] = ["r2": ["Which branch?"]],
                         at time: Date? = nil) -> StatusBoardAnswerCheck.Verdict {
        let secrets = [pairing: secret, other: otherSecret]
        return StatusBoardAnswerCheck.verdict(for: request, fromLoopback: fromLoopback, origins: [origin, "http://localhost:8737"],
                                              browsers: [pairing: "Kitchen iPad", other: "Laptop"], secret: { secrets[$0] },
                                              nonces: &nonces.store, now: time ?? now, answering: answering, pending: pending,
                                              questions: questions)
    }

    private func status(_ verdict: StatusBoardAnswerCheck.Verdict) -> StatusBoardStatus? {
        if case .refuse(let status, _) = verdict { return status }
        return nil
    }

    // Answers that count

    @Test func allowsAndDeniesForAPairedBrowser() throws {
        let nonces = Nonces()
        let allow = try post(signed(nonce: nonces.issue(now: now)))
        #expect(verdict(allow, nonces: nonces) == .answer(requestID: "r1", allow: true, browser: "Kitchen iPad", pairing: pairing))
        let deny = try post(signed(allow: false, nonce: nonces.issue(now: now)))
        #expect(verdict(deny, nonces: nonces) == .answer(requestID: "r1", allow: false, browser: "Kitchen iPad", pairing: pairing))
    }

    @Test func answersQuestions() throws {
        let nonces = Nonces()
        let answers = ["Which branch?": "main"]
        let request = try post(signed("r2", answers: answers, nonce: nonces.issue(now: now)))
        #expect(verdict(request, nonces: nonces) == .answers(requestID: "r2", answers: answers, browser: "Kitchen iPad", pairing: pairing))
    }

    @Test func takesTheMacsOwnBrowserAndAnyCaseOfOrigin() throws {
        let nonces = Nonces()
        let local = try post(signed(nonce: nonces.issue(now: now)), origin: "http://localhost:8737")
        #expect(status(verdict(local, nonces: nonces)) == nil)
        let shouting = try post(signed(nonce: nonces.issue(now: now)), origin: origin.uppercased(),
                                type: "Application/JSON; charset=utf-8")
        #expect(status(verdict(shouting, nonces: nonces)) == nil)
    }

    @Test func givesANonceOnlyToThePageOverLoopback() throws {
        var store = StatusBoardNonces()
        let ask = StatusBoardRequest(method: "POST", path: "/b/k/challenge",
                                     headers: ["origin": origin, "content-type": "application/json"], body: Data("{}".utf8))
        let given = StatusBoardAnswerCheck.challenge(ask, fromLoopback: true, origins: [origin], nonces: &store, now: now)
        #expect(given.status == .ok)
        let nonce = try #require(try JSONDecoder().decode(StatusBoardPostResult.self, from: given.body).nonce)
        let issued = store.redeem(nonce, now: now)
        #expect(issued)

        let overTheNetwork = StatusBoardAnswerCheck.challenge(ask, fromLoopback: false, origins: [origin], nonces: &store, now: now)
        #expect(overTheNetwork.status == .forbidden)
        let refused = try JSONDecoder().decode(StatusBoardPostResult.self, from: overTheNetwork.body)
        #expect(refused.nonce == nil)
        #expect(refused.accepted == false)
        #expect(refused.reason?.contains("HTTPS") == true)
        let elsewhere = StatusBoardAnswerCheck.challenge(ask, fromLoopback: true, origins: ["https://other.ts.net"],
                                                         nonces: &store, now: now)
        #expect(elsewhere.status == .forbidden)
    }

    // Where it comes from, and how

    @Test func refusesAnythingNotOnLoopback() throws {
        let nonces = Nonces()
        let request = try post(signed(nonce: nonces.issue(now: now)))
        #expect(status(verdict(request, nonces: nonces, fromLoopback: false)) == .forbidden)
        #expect(StatusBoardAnswerCheck.refusal(of: request, fromLoopback: false, origins: [origin])?.status == .forbidden)
        #expect(StatusBoardAnswerCheck.refusal(of: request, fromLoopback: true, origins: [origin]) == nil)
    }

    @Test(arguments: ["https://evil.example", "http://mac.tail1234.ts.net", "https://mac.tail1234.ts.net:8443", "null", ""])
    func refusesAnotherOrigin(_ origin: String) throws {
        let nonces = Nonces()
        let request = try post(signed(nonce: nonces.issue(now: now)), origin: origin)
        #expect(status(verdict(request, nonces: nonces)) == .forbidden)
    }

    @Test func refusesAPostWithNoOrigin() throws {
        let nonces = Nonces()
        var request = try post(signed(nonce: nonces.issue(now: now)))
        request.headers["origin"] = nil
        #expect(status(verdict(request, nonces: nonces)) == .forbidden)
    }

    @Test(arguments: ["text/plain", "application/x-www-form-urlencoded", "multipart/form-data", ""])
    func refusesWhatIsNotJSON(_ type: String) throws {
        let nonces = Nonces()
        let request = try post(signed(nonce: nonces.issue(now: now)), type: type)
        #expect(status(verdict(request, nonces: nonces)) == .unsupportedMediaType)
    }

    @Test func refusesABodyItCantRead() {
        let nonces = Nonces()
        let request = StatusBoardRequest(method: "POST", path: "/b/k/answer",
                                         headers: ["origin": origin, "content-type": "application/json"], body: Data("{".utf8))
        #expect(status(verdict(request, nonces: nonces)) == .badRequest)
    }

    // Who sends it

    @Test func refusesABrowserThatIsntPaired() throws {
        let nonces = Nonces()
        let stranger = try post(signed(nonce: nonces.issue(now: now), pairing: "ZzZzZzZzZzZzZzZz"))
        #expect(status(verdict(stranger, nonces: nonces)) == .forbidden)
    }

    @Test func refusesAPairingWhoseSecretIsGone() throws {
        let nonces = Nonces()
        let request = try post(signed(nonce: nonces.issue(now: now)))
        let verdict = StatusBoardAnswerCheck.verdict(for: request, fromLoopback: true, origins: [origin],
                                                     browsers: [pairing: "Kitchen iPad"], secret: { _ in nil },
                                                     nonces: &nonces.store, now: now, answering: true, pending: ["r1"])
        #expect(status(verdict) == .forbidden)
    }

    @Test func refusesAnAnswerSignedWithAnotherSecret() throws {
        let nonces = Nonces()
        let forged = try post(signed(nonce: nonces.issue(now: now), secret: otherSecret))
        #expect(status(verdict(forged, nonces: nonces)) == .forbidden)
    }

    @Test func refusesAnAnswerChangedAfterItWasSigned() throws {
        let nonces = Nonces()
        var answer = try signed(allow: false, nonce: nonces.issue(now: now))
        answer.message = answer.message.replacingOccurrences(of: #""allow":false"#, with: #""allow":true"#)
        #expect(answer.message.contains(#""allow":true"#))
        #expect(status(verdict(try post(answer), nonces: nonces)) == .forbidden)
    }

    @Test func refusesOneBrowsersAnswerPassedOffAsAnothers() throws {
        let nonces = Nonces()
        // Signed by the laptop, naming the iPad inside: the envelope says the laptop.
        var answer = try signed(nonce: nonces.issue(now: now), pairing: pairing, secret: otherSecret)
        answer.pairing = other
        #expect(status(verdict(try post(answer), nonces: nonces)) == .badRequest)
    }

    @Test func refusesABadSignatureWithoutUsingUpTheNonce() throws {
        let nonces = Nonces()
        let nonce = nonces.issue(now: now)
        #expect(status(verdict(try post(signed(nonce: nonce, secret: otherSecret)), nonces: nonces)) == .forbidden)
        #expect(status(verdict(try post(signed(nonce: nonce)), nonces: nonces)) == nil)
    }

    // When

    @Test func refusesTheSameAnswerTwice() throws {
        let nonces = Nonces()
        let request = try post(signed(nonce: nonces.issue(now: now)))
        #expect(status(verdict(request, nonces: nonces)) == nil)
        #expect(status(verdict(request, nonces: nonces)) == .forbidden)
    }

    @Test func refusesANonceTheMacDidntGiveOrThatIsStale() throws {
        let nonces = Nonces()
        let made = try post(signed(nonce: Base64URL.encode(CompanionProof.newNonce())))
        #expect(status(verdict(made, nonces: nonces)) == .forbidden)
        let stale = try post(signed(nonce: nonces.issue(now: now)))
        #expect(status(verdict(stale, nonces: nonces, at: now.addingTimeInterval(61))) == .forbidden)
    }

    // What it answers

    @Test func refusesWhileMimamoriDoesntAnswerRequests() throws {
        let nonces = Nonces()
        let request = try post(signed(nonce: nonces.issue(now: now)))
        #expect(status(verdict(request, nonces: nonces, answering: false)) == .conflict)
    }

    @Test func refusesARequestThatNoLongerWaits() throws {
        let nonces = Nonces()
        let request = try post(signed("r9", nonce: nonces.issue(now: now)))
        guard case .refuse(.conflict, let reason) = verdict(request, nonces: nonces) else {
            Issue.record("Not refused")
            return
        }
        #expect(reason.contains("no longer waits"))
    }

    @Test func refusesAllowWithoutTheQuestionsAnswers() throws {
        let nonces = Nonces()
        let bare = try post(signed("r2", nonce: nonces.issue(now: now)))
        #expect(verdict(bare, nonces: nonces) == .refuse(.conflict, "Answer every question, then send them again."))
        let partial = try post(signed("r2", answers: ["Another?": "x"], nonce: nonces.issue(now: now)))
        #expect(status(verdict(partial, nonces: nonces)) == .conflict)
        let blank = try post(signed("r2", answers: ["Which branch?": "  "], nonce: nonces.issue(now: now)))
        #expect(status(verdict(blank, nonces: nonces)) == .conflict)
        // Deny needs no answers.
        let deny = try post(signed("r2", allow: false, nonce: nonces.issue(now: now)))
        #expect(verdict(deny, nonces: nonces) == .answer(requestID: "r2", allow: false, browser: "Kitchen iPad", pairing: pairing))
    }

    @Test func refusesAnswersToARequestWithoutQuestions() throws {
        let nonces = Nonces()
        let request = try post(signed("r1", answers: ["Which branch?": "main"], nonce: nonces.issue(now: now)))
        #expect(status(verdict(request, nonces: nonces)) == .conflict)
    }
}

@Suite("Status board: Tailscale")
struct StatusBoardTailscaleTests {
    @Test func findsTheMacsNameInTailscalesStatus() {
        let status = #"{"BackendState": "Running", "Self": {"HostName": "Studio", "DNSName": "Studio.tail1234.ts.net."}, "Peer": {}}"#
        #expect(StatusBoardTailscale.name(fromStatus: Data(status.utf8)) == "studio.tail1234.ts.net")
    }

    @Test(arguments: [#"{"BackendState": "NeedsLogin", "Self": {"DNSName": ""}}"#, #"{"Self": {}}"#, "{}", "[]", "not JSON"])
    func findsNoNameWithoutOne(status: String) {
        #expect(StatusBoardTailscale.name(fromStatus: Data(status.utf8)) == nil)
    }

    @Test(arguments: [
        ("studio.tail1234.ts.net", "studio.tail1234.ts.net"),
        ("  Studio.Tail1234.TS.net.\n", "studio.tail1234.ts.net"),
        ("https://studio.tail1234.ts.net/", "studio.tail1234.ts.net"),
        ("http://my-mac.example.ts.net", "my-mac.example.ts.net"),
    ])
    func readsANameAsTypedOrCopied(typed: String, name: String) {
        #expect(StatusBoardTailscale.normalizedName(typed) == name)
    }

    @Test(arguments: ["", " ", "studio tail.ts.net", "studio..ts.net", "-studio.ts.net", "studio.ts.net:443",
                      "https://studio.ts.net/b/key/", "studio_1.ts.net", "stüdio.ts.net", "evil.ts.net\"onload"])
    func refusesWhatIsntAHostName(typed: String) {
        #expect(StatusBoardTailscale.normalizedName(typed) == nil)
    }

    @Test func writesTheServeCommand() {
        #expect(StatusBoardTailscale.serveCommand(port: 8737) == "tailscale serve --bg 8737")
        let tool = StatusBoardTailscale.toolPaths[0]
        #expect(StatusBoardTailscale.serveCommand(tool: tool, port: 8737)
                == "/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 8737")
    }

    @Test func takesPostsFromThePageOnTheTailnetAndOnTheMac() {
        let origins = StatusBoardTailscale.origins(tailnetName: "Studio.tail1234.ts.net.", port: 8737)
        #expect(origins == ["https://studio.tail1234.ts.net", "http://localhost:8737", "http://127.0.0.1:8737",
                            "http://[::1]:8737"])
        #expect(StatusBoardTailscale.origins(tailnetName: "", port: 50123)
                == ["http://localhost:50123", "http://127.0.0.1:50123", "http://[::1]:50123"])
    }

    @Test(arguments: ["127.0.0.1", "127.8.9.10", "::1", "::ffff:127.0.0.1"])
    func countsTheMacsOwnAddressesAsLoopback(address: String) {
        #expect(StatusBoardTailscale.isLoopback(.hostPort(host: NWEndpoint.Host(address), port: 50000)))
    }

    @Test(arguments: ["192.168.1.20", "100.101.102.103", "fd7a:115c:a1e0::1", "::ffff:192.168.1.20", "fe80::1", "0.0.0.0"])
    func countsOtherAddressesAsTheNetwork(address: String) {
        #expect(!StatusBoardTailscale.isLoopback(.hostPort(host: NWEndpoint.Host(address), port: 50000)))
    }
}
