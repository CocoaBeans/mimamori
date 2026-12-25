@preconcurrency import ActivityKit
import Foundation
import MimamoriShared
import os
import UIKit

/// The Live Activity's switch in the phone's settings.
enum LiveActivitySetting {
    static let shows = "showsLiveActivity"

    static func register(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [shows: true])
    }
}

/// Shows the connected Mac's agents as a Live Activity: on the Lock Screen, in the Dynamic Island
/// and in an Apple Watch's Smart Stack.
///
/// Only in builds that keep running in the background. iOS suspends any other app soon after you
/// leave it, and a Live Activity it left up would go on showing old states as current. It starts
/// while the app is in front, the only time iOS allows, follows each snapshot, and ends when the
/// app lets go of the Mac. After a relaunch it follows the one it left, which the Mac's pushes may
/// have kept current.
///
/// iOS takes no updates from the app while it's in the background, even kept running (2026-12-17:
/// all but the one sent as it leaves the front). So it asks for a push token, which the Mac gets
/// with where the app is, and a Mac with a push key updates the Live Activity by push whenever the
/// app isn't in front.
@MainActor
final class LiveActivityController {
    private static let log = Logger(subsystem: "com.kevinross.Mimamori.Companion", category: "live-activity")
    /// A change in who needs you goes out after this pause, so a burst of them goes as one.
    private static let coalesce: TimeInterval = 1
    /// Other changes, a step or a task moving on, go out at most this often. An agent at work
    /// changes every few seconds, and iOS limits how often an app may update a Live Activity:
    /// sending each change, it stopped taking any, and the Live Activity went stale (2026-11-15).
    private static let routineEvery: TimeInterval = 30
    /// Unupdated this long, the Live Activity says so, in case iOS ended the app.
    private static let staleAfter: TimeInterval = 15 * 60
    /// While nothing changes, it's sent again this often so it doesn't go stale.
    private static let refreshEvery: Duration = .seconds(5 * 60)
    /// iOS ends a Live Activity after 8 hours. One older than this is started afresh when the app
    /// comes to the front, where it can be.
    private static let renewAfter: TimeInterval = 6 * 60 * 60

    private let defaults: UserDefaults
    private var activity: Activity<AgentsActivityAttributes>?
    private var startedAt: Date?
    private var latest: AgentsActivityState?
    /// When each agent last changed state, to feature the latest.
    private var changes = AgentStateChanges()
    private var sent: AgentsActivityState?
    private var sending: Task<Void, Never>?
    /// Whether the update waiting in `sending` is an urgent one.
    private var sendingUrgent = false
    private var lastSentAt = Date.distantPast
    /// Updates sent since the app last left the front, and how many iOS didn't take.
    private var backgroundUpdates = 0
    private var notTaken = 0
    /// Updates iOS hasn't taken in a row; the log says when this starts and ends.
    private var droppedInARow = 0
    private var refresher: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    /// The background log already says Live Activities are off.
    private var loggedDisabled = false
    /// The Live Activity's push token, once iOS gives one.
    private var pushToken: Data?
    private var tokenWatcher: Task<Void, Never>?
    private var contentWatcher: Task<Void, Never>?
    /// Updates that reached the Live Activity while the app was in the background: the Mac's pushes.
    private var pushedUpdates = 0
    /// When the app last left the front: the update it sends then reaches the Live Activity too.
    private var backgroundSince = Date.distantPast
    /// Whether the phone is connected to the Mac, as the latest `show` said.
    private var connected = false
    /// Whether the app updates the Live Activity itself now: in front and connected, or always,
    /// with a Mac that doesn't push. In front but out of touch, the Mac's pushes know better.
    private var updatesItself: Bool {
        !macPushes || (appIsActive && connected)
    }
    /// Where the Mac should push the Live Activity, sent on to it each time this changes.
    var onReport: ((CompanionMessage.LiveActivity) -> Void)?
    /// The connected Mac updates the Live Activity by push while the app isn't in front, so the app
    /// sends nothing then, which iOS wouldn't take anyway. Kept, so the app knows after a relaunch
    /// away from the Mac.
    private(set) var macPushes = false
    private static let macPushesKey = "macPushesLiveActivity"
    /// Whether the app can tell the Mac through iCloud where to push, while it can't reach it.
    var reportsThroughCloud = false
    /// Away from the Mac, a Live Activity can start all the same when the Mac will keep it current:
    /// it pushes, and hears where through iCloud.
    private var startsAway: Bool { macPushes && reportsThroughCloud }
    /// What the background log last said of the Mac's pushes, so reconnecting doesn't repeat it.
    private var loggedMacPushes: Bool?

    /// The Mac said whether it pushes.
    func macSaid(pushes: Bool) {
        macPushes = pushes
        defaults.set(pushes, forKey: Self.macPushesKey)
        guard pushes != loggedMacPushes else { return }
        loggedMacPushes = pushes
        BackgroundLog.shared.add(.liveActivity, pushes ? "The Mac updates the Live Activity by push while the app is in the background"
                                                       : "The Mac doesn't push Live Activity updates: it has no push key")
    }

    /// A new connection, or the demo: the app updates the Live Activity until a Mac says it pushes.
    func forgetMacPushes() {
        macPushes = false
    }
    /// Whether the app is in front. Leaving it, the latest goes out at once, as nothing else shows
    /// it now; coming back, the log says how the updates went meanwhile.
    var appIsActive = true {
        didSet {
            guard appIsActive != oldValue else { return }
            report()
            if !appIsActive { backgroundSince = Date() }
            if !appIsActive { sweptInFront = false }
            if appIsActive {
                if pushedUpdates > 0 {
                    BackgroundLog.shared.add(.liveActivity, "In the background: the Mac's pushes updated the Live Activity \(pushedUpdates == 1 ? "once" : "\(pushedUpdates) times")")
                }
                pushedUpdates = 0
                // What the Mac pushed meanwhile may not be the latest here: the app takes over.
                if updatesItself, macPushes, activity != nil { Task { await send(force: true) } }
                if backgroundUpdates > 0 {
                    let updates = backgroundUpdates == 1 ? "1 Live Activity update" : "\(backgroundUpdates) Live Activity updates"
                    BackgroundLog.shared.add(.liveActivity, notTaken == 0
                        ? "In the background: \(updates), \(backgroundUpdates == 1 ? "taken" : "all taken")"
                        : "In the background: \(updates), \(notTaken) not taken by iOS")
                }
                backgroundUpdates = 0
                notTaken = 0
            } else if activity != nil, latest != sent {
                schedule(after: 0, urgent: true)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        LiveActivitySetting.register(in: defaults)
        macPushes = defaults.bool(forKey: Self.macPushesKey)
        // One left from before the app last quit may still be kept current by the Mac's pushes,
        // away from home too, where the app couldn't start another: follow it again. Any other
        // shows states nothing updates any more.
        pickUpLeftover()
        for other in Activity<AgentsActivityAttributes>.activities where other.id != activity?.id {
            Task { await other.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// The Live Activity's id and when it started, kept so the app can follow it after a relaunch.
    private static let startedIDKey = "liveActivityID"
    private static let startedAtKey = "liveActivityStartedAt"

    /// Follows the Live Activity the app last started, if it's still up, a stale one too: the
    /// Mac's next push brings it up to date.
    private func pickUpLeftover() {
        guard activity == nil, isWanted, let startedID = defaults.string(forKey: Self.startedIDKey),
              let startedAt = defaults.object(forKey: Self.startedAtKey) as? Date else { return }
        let leftover = Activity<AgentsActivityAttributes>.activities.first { candidate in
            candidate.id == startedID && (candidate.activityState == .active || candidate.activityState == .stale)
        }
        if let leftover { adopt(leftover, startedAt: startedAt) }
    }

    /// Follows `leftover`, started before the app last quit, as if the app had just started it.
    private func adopt(_ leftover: Activity<AgentsActivityAttributes>, startedAt: Date) {
        activity = leftover
        self.startedAt = startedAt
        sent = leftover.content.state
        latest = sent
        pushToken = leftover.pushToken
        watch(leftover)
        keepFresh()
        BackgroundLog.shared.add(.liveActivity, "Picked up the Live Activity left from before the app last quit")
    }

    /// Whether the app has looked for Live Activities to take down since it came to the front.
    private var sweptInFront = false

    /// Ends every Live Activity but the one followed. Ending one as the app starts may not take:
    /// iOS can start the app in the background first, where it turns down what the app asks of
    /// its Live Activities, and one left up there showed beside the new one, stale (2026-12-25).
    /// So the app looks again each time it comes to the front, where iOS takes it.
    private func endOthers() {
        for other in Activity<AgentsActivityAttributes>.activities where other.id != activity?.id {
            if other.activityState == .active || other.activityState == .stale {
                BackgroundLog.shared.add(.liveActivity, "Took down a Live Activity left from before")
            }
            Task { await other.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Whether this build and the settings want one: staying connected in the background, and the
    /// Live Activity's own switch.
    var isWanted: Bool {
        BackgroundKeepAlive.isAvailable
            && defaults.bool(forKey: CompanionNotificationSetting.staysConnected)
            && defaults.bool(forKey: LiveActivitySetting.shows)
    }

    /// Shows `snapshot`, the agents on `macName`; a nil `macName` (no Mac) ends it. `connected`
    /// false says the phone has lost touch, so what's shown is the last it heard.
    func show(macName: String?, snapshot: AgentWidgetSnapshot?, connected: Bool) {
        guard isWanted, let macName else {
            end()
            return
        }
        // iOS's own word, as `appIsActive` starts out true even when iOS starts the app in the
        // background.
        if !sweptInFront, UIApplication.shared.applicationState == .active {
            sweptInFront = true
            pickUpLeftover()
            endOthers()
        }
        // No snapshot is nothing heard yet, not every agent gone.
        if let snapshot { changes.note(snapshot.agents) }
        self.connected = connected
        // Away, with a Mac that pushes, what iCloud shows is the Mac's own, and the Mac keeps it
        // current from there: not out of touch.
        let current = connected || startsAway
        let state = AgentsActivityState(snapshot: snapshot, connected: current, changedAt: changes.changedAt)
        // Renewing only where another can start at once: away from the Mac, taking it down left
        // none, while the Mac's pushes were keeping it current (2026-12-24).
        let renews = isDueForRenewal && current && snapshot != nil
        if let activity, activity.attributes.macName != macName || renews {
            BackgroundLog.shared.add(.liveActivity, renews ? "Renewing the Live Activity before iOS's 8 hours run out"
                                                          : "Another Mac: starting its own Live Activity")
            end()
        }
        latest = state
        if activity == nil {
            // Starting needs the app in front, and something from the Mac to show, with the Mac
            // in reach or able to keep it current from afar.
            // iOS's word too: launched in the background, the app thinks itself in front.
            guard appIsActive, UIApplication.shared.applicationState != .background, current, snapshot != nil else { return }
            start(macName: macName, state: state)
        } else if state != sent {
            // In the background, or out of touch, the Mac's pushes do it.
            guard updatesItself else { return }
            let urgent = state.isUrgent(comparedTo: sent)
            // An urgent change overtakes a routine update still waiting.
            guard sending == nil || (urgent && !sendingUrgent) else { return }
            let routineWait = Self.routineEvery - Date().timeIntervalSince(lastSentAt)
            schedule(after: urgent ? Self.coalesce : max(Self.coalesce, routineWait), urgent: urgent)
        }
    }

    /// Sends the latest state after `delay` seconds, unless a newer schedule replaces this one.
    private func schedule(after delay: TimeInterval, urgent: Bool) {
        sending?.cancel()
        sendingUrgent = urgent
        sending = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            self.sending = nil
            await self.send(force: false)
        }
    }

    /// Takes the Live Activity down at once.
    func end() {
        guard let activity else { return }
        BackgroundLog.shared.add(.liveActivity, "Took the Live Activity down")
        clear()
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private var isDueForRenewal: Bool {
        guard appIsActive, let startedAt else { return false }
        return Date().timeIntervalSince(startedAt) > Self.renewAfter
    }

    private func start(macName: String, state: AgentsActivityState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            if !loggedDisabled { BackgroundLog.shared.add(.liveActivity, "Live Activities are off for Mimamori in Settings") }
            loggedDisabled = true
            return
        }
        loggedDisabled = false
        do {
            let activity = try Self.request(macName: macName, content: Self.content(state))
            self.activity = activity
            endOthers()
            startedAt = Date()
            defaults.set(activity.id, forKey: Self.startedIDKey)
            defaults.set(startedAt, forKey: Self.startedAtKey)
            sent = state
            watch(activity)
            keepFresh()
            report()
            BackgroundLog.shared.add(.liveActivity, connected ? "Started the Live Activity for \(macName)"
                                                         : "Started the Live Activity for \(macName) away from it, for its pushes to keep current")
        } catch {
            Self.log.error("Couldn't start the Live Activity: \(error.localizedDescription, privacy: .public)")
            BackgroundLog.shared.add(.liveActivity, "Couldn't start the Live Activity: \(error.localizedDescription)")
        }
    }

    /// A Live Activity the Mac can push to; one it can't if this build may not take pushes.
    private static func request(macName: String,
                                content: ActivityContent<AgentsActivityState>) throws -> Activity<AgentsActivityAttributes> {
        let attributes = AgentsActivityAttributes(macName: macName)
        do {
            return try Activity.request(attributes: attributes, content: content, pushType: .token)
        } catch {
            BackgroundLog.shared.add(.liveActivity, "The Live Activity can't take pushes (\(error.localizedDescription)): the app updates it alone")
            return try Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    // MARK: Pushes

    private static let provisioningProfile: Data? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }

    /// Where the Mac should push the Live Activity now, and whether the app is in front.
    var currentReport: CompanionMessage.LiveActivity {
        CompanionMessage.LiveActivity(token: activity == nil ? nil : pushToken,
                                      bundleID: Bundle.main.bundleIdentifier ?? "",
                                      environment: CompanionProvisioning.apsEnvironment(in: Self.provisioningProfile),
                                      teamID: CompanionProvisioning.teamID(in: Self.provisioningProfile),
                                      startedAt: startedAt, inFront: appIsActive)
    }

    private func report() {
        onReport?(currentReport)
    }

    /// Follows the Live Activity's push token, which iOS can change, and counts the updates that
    /// reach it while the app is in the background, which only the Mac's pushes can.
    private func watchPushes(_ activity: Activity<AgentsActivityAttributes>) {
        tokenWatcher?.cancel()
        tokenWatcher = Task { [weak self] in
            for await token in activity.pushTokenUpdates {
                guard let self, self.activity?.id == activity.id else { return }
                if self.pushToken == nil { BackgroundLog.shared.add(.liveActivity, "The Live Activity can take the Mac's pushes") }
                self.pushToken = token
                self.report()
            }
        }
        contentWatcher?.cancel()
        contentWatcher = Task { [weak self] in
            for await _ in activity.contentUpdates {
                guard let self, self.activity?.id == activity.id else { return }
                if !self.appIsActive, Date().timeIntervalSince(self.backgroundSince) > 3 { self.pushedUpdates += 1 }
            }
        }
    }

    private func send(force: Bool) async {
        guard let activity, let latest, force || latest != sent else { return }
        sent = latest
        lastSentAt = Date()
        let content = Self.content(latest)
        #if DEBUG
        // For scripted runs: `-debugLiveActivityAlert YES` alerts with each update, and sends one
        // every 10 s, which shows the expanded Dynamic Island without a long press.
        if UserDefaults.standard.bool(forKey: "debugLiveActivityAlert") {
            let alert = AlertConfiguration(title: "Agents changed", body: "\(latest.summary)", sound: .default)
            await activity.update(content, alertConfiguration: alert)
            await check(activity, took: content, refresh: force)
            return
        }
        #endif
        await activity.update(content)
        await check(activity, took: content, refresh: force)
    }

    /// Whether iOS took `content`: an update it took moves the Live Activity's stale date on. The
    /// log says when updates stop being taken and when they start again, not each one.
    private func check(_ activity: Activity<AgentsActivityAttributes>, took content: ActivityContent<AgentsActivityState>,
                       refresh: Bool) async {
        // The activity's content follows the update a moment later. A newer update sent meanwhile
        // moves the stale date further on, which counts as this one taken too.
        try? await Task.sleep(for: .seconds(2))
        let sentStale = content.staleDate ?? .distantFuture
        let taken = (activity.content.staleDate ?? .distantPast) >= sentStale.addingTimeInterval(-1)
        if !appIsActive {
            backgroundUpdates += 1
            if !taken { notTaken += 1 }
        }
        if taken {
            if droppedInARow > 0 {
                BackgroundLog.shared.add(.liveActivity, "iOS is taking Live Activity updates again, after \(droppedInARow) it didn't take")
            }
            droppedInARow = 0
        } else {
            if droppedInARow == 0 {
                BackgroundLog.shared.add(.liveActivity, "iOS didn't take a Live Activity \(refresh ? "refresh" : "update")\(appIsActive ? "" : " sent in the background")")
            }
            droppedInARow += 1
        }
    }

    /// Who needs you ranks it above other apps' Live Activities.
    private static func content(_ state: AgentsActivityState) -> ActivityContent<AgentsActivityState> {
        ActivityContent(state: state, staleDate: Date().addingTimeInterval(staleAfter),
                        relevanceScore: state.needingYou > 0 ? 100 : 50)
    }

    private func keepFresh() {
        refresher?.cancel()
        var every = Self.refreshEvery
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugLiveActivityAlert") { every = .seconds(10) }
        #endif
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: every)
                guard !Task.isCancelled, let self else { return }
                // The Mac's pushes keep it fresh while the app doesn't update it.
                if self.updatesItself { await self.send(force: true) }
            }
        }
    }

    /// You swiped it away, or iOS ended it after its 8 hours: let it go. The app starts another
    /// the next time it's in front.
    private func watch(_ activity: Activity<AgentsActivityAttributes>) {
        watchPushes(activity)
        watcher?.cancel()
        watcher = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard let self, self.activity?.id == activity.id else { return }
                switch state {
                case .dismissed, .ended:
                    BackgroundLog.shared.add(.liveActivity, state == .dismissed ? "The Live Activity was swiped away" : "iOS ended the Live Activity")
                    self.clear()
                    return
                case .stale:
                    BackgroundLog.shared.add(.liveActivity, "The Live Activity went stale: not updated for \(CompanionEventLog.duration(Self.staleAfter))")
                default:
                    break
                }
            }
        }
    }

    private func clear() {
        sending?.cancel()
        sending = nil
        sendingUrgent = false
        droppedInARow = 0
        refresher?.cancel()
        refresher = nil
        watcher?.cancel()
        watcher = nil
        tokenWatcher?.cancel()
        tokenWatcher = nil
        contentWatcher?.cancel()
        contentWatcher = nil
        let had = activity != nil
        activity = nil
        startedAt = nil
        defaults.removeObject(forKey: Self.startedIDKey)
        defaults.removeObject(forKey: Self.startedAtKey)
        sent = nil
        pushToken = nil
        pushedUpdates = 0
        // The Mac stops pushing to it.
        if had { report() }
    }
}
