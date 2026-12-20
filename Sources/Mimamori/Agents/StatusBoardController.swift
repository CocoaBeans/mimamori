import Foundation
import MimamoriCore
import Observation
import SystemConfiguration

/// The status board, for Settings and the app: whether it's on, where it can be reached, what
/// went wrong, and the browsers paired to answer from it. `StatusBoardServer` does the serving.
@Observable
@MainActor
final class StatusBoardController {
    private(set) var isOn = false
    /// The port it listens on, once listening.
    private(set) var port: Int?
    /// Why the board can't be reached, in a sentence; nil while all is well.
    private(set) var problem: String?
    /// The port changed from the one asked for, because that one was taken: it is kept, so the
    /// link stays the same at the next launch.
    @ObservationIgnored var onPortChange: ((Int) -> Void)?
    /// The agents with their cards, as the iPhone gets them, for a page that opens while none was.
    @ObservationIgnored var agentsWithCards: (() -> [AgentWidgetSnapshot.Agent])? {
        didSet { server.agentsWithCards = agentsWithCards }
    }
    /// An agent's list of actions, by worktree, for a page showing it.
    @ObservationIgnored var actionsFor: ((String) -> AgentActions?)? {
        didSet { server.actionsFor = actionsFor }
    }

    /// The browsers paired to answer permission requests.
    private(set) var browsers: [StatusBoardPairings.Browser] = []
    /// The Mac's name on its tailnet, where `tailscale serve` gives the page HTTPS; empty without.
    var tailnetName = ""
    /// Whether Mimamori answers requests, which wait now, and the questions each asks, as for the
    /// iPhone.
    @ObservationIgnored var permissionRequests: () -> (answering: Bool, pending: Set<String>, questions: [String: Set<String>])
        = { (false, [], [:]) }
    /// A paired browser allowed or denied a request; the last is its name.
    @ObservationIgnored var onAnswer: (_ requestID: String, _ allow: Bool, _ browser: String) -> Void = { _, _, _ in }
    /// A paired browser answered a request's questions.
    @ObservationIgnored var onAnswerQuestions: (_ requestID: String, _ answers: [String: String], _ browser: String) -> Void
        = { _, _, _ in }

    @ObservationIgnored private let server = StatusBoardServer()
    @ObservationIgnored private var started: (key: String, port: Int)?
    @ObservationIgnored private let pairingsURL: URL
    @ObservationIgnored private let keychain: CompanionKeychain
    @ObservationIgnored private var nonces = StatusBoardNonces()

    init(pairingsURL: URL = Persistence.statusBoardBrowsersURL, keychain: CompanionKeychain = Persistence.browserKeychain) {
        self.pairingsURL = pairingsURL
        self.keychain = keychain
        browsers = StatusBoardPairings.load(from: pairingsURL).browsers
        server.onProblem = { [weak self] problem in self?.problem = problem }
        server.onPort = { [weak self] port in self?.listening(on: Int(port)) }
        server.onPost = { [weak self] route, request, fromLoopback in
            self?.respond(to: route, request, fromLoopback: fromLoopback) ?? .plain(.notFound)
        }
    }

    /// Serves the board under `key` on `port`, or stops it. Asking again with what it already has
    /// keeps the pages that are open.
    func setOn(_ on: Bool, key: String, port: Int) {
        guard on else {
            server.stop()
            isOn = false
            self.port = nil
            problem = nil
            started = nil
            return
        }
        if isOn, let started, started.key == key, started.port == port || started.port == self.port { return }
        started = (key, port)
        isOn = true
        server.start(key: key, port: UInt16(clamping: port))
    }

    /// A page is open, so the agents should come with their cards.
    var hasPages: Bool { isOn && server.hasPages }

    /// The agents, which follow "Show tasks and steps in widgets": with their cards while
    /// `hasPages`, as the widgets draw them otherwise.
    func update(_ agents: [AgentWidgetSnapshot.Agent]) {
        guard isOn else { return }
        server.update(agents)
    }

    func appQuitting() {
        guard isOn else { return }
        server.appQuitting()
    }

    /// The board's link, by the Mac's Bonjour name, which stays the same when its address changes.
    func link(key: String) -> URL? {
        guard isOn, let port else { return nil }
        return StatusBoardRoute.link(host: Self.hostName, port: port, key: key)
    }

    private func listening(on port: Int) {
        self.port = port
        if port != started?.port {
            started?.port = port
            onPortChange?(port)
        }
    }

    // MARK: Answering from a browser

    /// Pairs a browser named `name`: its secret goes in the Keychain, and in the link that hands it
    /// to the browser. Nil when the Keychain won't keep it.
    func pair(name: String) -> StatusBoardPairingCode? {
        let code = StatusBoardPairingCode.make()
        do {
            try keychain.save(code.key)
        } catch {
            Log.statusBoard.error("Could not keep a browser's pairing: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        browsers.append(StatusBoardPairings.Browser(id: code.id, name: name, pairedAt: Date()))
        saveBrowsers()
        return code
    }

    /// The link that pairs a browser, at the Mac's name on its tailnet; nil without one.
    func pairingLink(for code: StatusBoardPairingCode, key: String) -> URL? {
        guard let name = StatusBoardTailscale.normalizedName(tailnetName) else { return nil }
        return code.link(host: name, key: key)
    }

    /// Unpairs a browser: it can't answer any more, though it still shows the agents.
    func remove(_ browser: StatusBoardPairings.Browser) {
        keychain.delete(browser.id)
        browsers.removeAll { $0.id == browser.id }
        saveBrowsers()
    }

    /// Unpairs every browser, for uninstalling.
    func removeAllBrowsers() {
        keychain.deleteAll()
        browsers = []
        saveBrowsers()
    }

    /// The command that serves the board over HTTPS on the tailnet, with Tailscale's tool where
    /// it's installed.
    var serveCommand: String {
        StatusBoardTailscale.serveCommand(tool: Self.tailscaleTool, port: port ?? AppSettings.defaultStatusBoardPort)
    }

    /// Tailscale's command-line tool, when it's installed. Inside Tailscale's app, it isn't on the
    /// command line's path, so the command names it in full.
    static var tailscaleTool: String? {
        StatusBoardTailscale.toolPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The Mac's name on its tailnet, from Tailscale's tool; nil without the tool, or while
    /// Tailscale is off or logged out.
    static func findTailnetName() async -> String? {
        guard let tool = tailscaleTool else { return nil }
        do {
            let result = try await ProcessRunner.run(executable: URL(fileURLWithPath: tool), arguments: ["status", "--json"],
                                                     timeout: .seconds(5))
            return StatusBoardTailscale.name(fromStatus: result.stdout)
        } catch {
            Log.statusBoard.notice("Could not ask Tailscale for this Mac's name: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func respond(to route: StatusBoardRoute, _ request: StatusBoardRequest, fromLoopback: Bool) -> StatusBoardResponse {
        let origins = StatusBoardTailscale.origins(tailnetName: tailnetName, port: port ?? 0)
        switch route {
        case .challenge:
            return StatusBoardAnswerCheck.challenge(request, fromLoopback: fromLoopback, origins: origins, nonces: &nonces)
        case .answer:
            let requests = permissionRequests()
            let keychain = keychain
            let names = StatusBoardPairings(browsers: browsers).names
            let verdict = StatusBoardAnswerCheck.verdict(
                for: request, fromLoopback: fromLoopback, origins: origins, browsers: names,
                secret: { keychain.key(for: $0)?.secret }, nonces: &nonces,
                answering: requests.answering, pending: requests.pending, questions: requests.questions)
            return settle(verdict)
        default:
            return .plain(.notFound)
        }
    }

    private func settle(_ verdict: StatusBoardAnswerCheck.Verdict) -> StatusBoardResponse {
        switch verdict {
        case .answer(let id, let allow, let browser, let pairing):
            onAnswer(id, allow, browser)
            answered(by: pairing)
        case .answers(let id, let answers, let browser, let pairing):
            onAnswerQuestions(id, answers, browser)
            answered(by: pairing)
        case .refuse(let status, let reason):
            Log.statusBoard.notice("Refused an answer from a browser (\(status.rawValue, privacy: .public)): \(reason, privacy: .public)")
            return .json(StatusBoardPostResult(accepted: false, reason: reason), status: status)
        }
        return .json(StatusBoardPostResult(accepted: true))
    }

    private func answered(by pairing: String) {
        guard let index = browsers.firstIndex(where: { $0.id == pairing }) else { return }
        browsers[index].lastAnsweredAt = Date()
        saveBrowsers()
    }

    private func saveBrowsers() {
        do {
            try StatusBoardPairings(browsers: browsers).save(to: pairingsURL)
        } catch {
            Log.statusBoard.error("Could not save the paired browsers: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// "Studio.local", as Settings › General › Sharing names it, or the host name without one.
    static var hostName: String {
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty { return "\(name).local" }
        return ProcessInfo.processInfo.hostName
    }
}
