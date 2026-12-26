import Foundation
import MimamoriShared
import WidgetKit
import os

/// Keeps the Home Screen widgets' state written, and asks iOS to redraw them. iOS limits redraws,
/// so it asks only when something the widgets show has changed: at once when an agent's state or who
/// needs you does, otherwise at most every 30 s, and as the app leaves the front.
@MainActor
final class AgentsWidgetController {
    private static let log = Logger(subsystem: "com.kevinross.Mimamori.Companion", category: "widget")
    /// Lets a burst of changes go as one.
    private static let coalesce: TimeInterval = 1
    private static let routineEvery: TimeInterval = 30

    private let container = AgentsWidgetState.container()
    /// What the widgets were last given.
    private var written: AgentsWidgetState?
    /// What they should show; `written` until something changes.
    private var latest = AgentsWidgetState()
    private var changes = AgentStateChanges()
    private var pending: Task<Void, Never>?
    private var pendingUrgent = false
    private var heartbeat: Task<Void, Never>?
    /// Connected, with a snapshot from this connection: what's shown is so now.
    private var live = false
    private var inFront = true
    private var staysConnected = false
    /// Redraws asked for from the background, for the log.
    private var requests: [Date] = []

    init() {
        written = AgentsWidgetState.load(from: container)
        if let written { latest = written }
        if container == nil { BackgroundLog.shared.add(.widget, "This build has no App Group, so its widgets can't show your agents") }
    }

    /// Shows `snapshot`, the agents on `macName`; a nil `macName` is no Mac. `live` says it came over
    /// the connection the app has now; otherwise it's as old as the Mac's writing of it.
    func show(macName: String?, snapshot: AgentWidgetSnapshot?, live: Bool) {
        let now = Date()
        let wasLive = self.live
        self.live = live && snapshot != nil
        if macName != latest.macName {
            changes = AgentStateChanges()
            latest = AgentsWidgetState(macName: macName)
        }
        if macName != nil, let snapshot {
            if self.live || snapshot.writtenAt > latest.asOf ?? .distantPast {
                changes.note(snapshot.agents)
                latest.agents = AgentsWidgetState.agents(in: snapshot, changedAt: changes.changedAt)
                latest.asOf = self.live ? now : snapshot.writtenAt
                latest.currentUntil = until(now)
            } else if wasLive, let until = latest.currentUntil {
                // Lost touch: nothing keeps it current now.
                latest.currentUntil = min(until, now.addingTimeInterval(AgentsWidgetState.grace))
            }
        }
        schedule(now: now)
    }

    /// The app left the front. The widgets are in view now, so they get the latest.
    func leftFront(stayingConnected: Bool) {
        guard inFront else { return }
        inFront = false
        staysConnected = stayingConnected
        requests = []
        write()
        guard stayingConnected else { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(AgentsWidgetState.heartbeat))
                guard !Task.isCancelled, let self else { return }
                if self.live { self.write() }
            }
        }
    }

    /// The app came to the front: the log says how the redraws went meanwhile.
    func cameToFront() {
        guard !inFront else { return }
        inFront = true
        staysConnected = false
        heartbeat?.cancel()
        heartbeat = nil
        let requests = requests
        self.requests = []
        guard let summary = AgentsWidgetDraws.load(from: container).summary(of: requests) else { return }
        // With no widget on the Home Screen, there was nothing to redraw.
        WidgetCenter.shared.getCurrentConfigurations { result in
            guard case .success(let widgets) = result, widgets.contains(where: { $0.kind == AgentsWidgetState.kind }) else { return }
            Task { @MainActor in BackgroundLog.shared.add(.widget, "In the background: \(summary)") }
        }
    }

    private func until(_ now: Date) -> Date {
        now.addingTimeInterval(live && staysConnected ? AgentsWidgetState.staysCurrentFor : AgentsWidgetState.grace)
    }

    private func schedule(now: Date) {
        guard let written, latest.macName == written.macName else {
            write()
            return
        }
        let lostTouch = !live && latest.currentUntil != written.currentUntil
        guard latest.agents != written.agents || lostTouch else { return }
        let urgent = lostTouch || latest.agents?.isUrgent(comparedTo: written.agents) ?? true
        guard pending == nil || (urgent && !pendingUrgent) else { return }
        pending?.cancel()
        pendingUrgent = urgent
        let wait = urgent ? Self.coalesce : max(Self.coalesce, Self.routineEvery - now.timeIntervalSince(written.writtenAt))
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    /// Writes the latest and asks for a redraw.
    private func write() {
        pending?.cancel()
        pending = nil
        guard let container else { return }
        let now = Date()
        if live {
            latest.asOf = now
            latest.currentUntil = until(now)
        }
        latest.writtenAt = now
        do {
            try latest.write(to: container)
        } catch {
            Self.log.error("Couldn't write the widgets' state: \(error.localizedDescription, privacy: .public)")
            return
        }
        written = latest
        if !inFront { requests.append(now) }
        WidgetCenter.shared.reloadTimelines(ofKind: AgentsWidgetState.kind)
    }
}
