import Foundation
import MimamoriCore
import Observation
import SystemConfiguration

/// The status board, for Settings and the app: whether it's on, where it can be reached, and what
/// went wrong. `StatusBoardServer` does the serving.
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

    @ObservationIgnored private let server = StatusBoardServer()
    @ObservationIgnored private var started: (key: String, port: Int)?

    init() {
        server.onProblem = { [weak self] problem in self?.problem = problem }
        server.onPort = { [weak self] port in self?.listening(on: Int(port)) }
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

    /// "Studio.local", as Settings › General › Sharing names it, or the host name without one.
    static var hostName: String {
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty { return "\(name).local" }
        return ProcessInfo.processInfo.hostName
    }
}
