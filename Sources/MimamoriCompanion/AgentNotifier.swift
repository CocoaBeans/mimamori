import Foundation
import MimamoriShared
import UIKit
import UserNotifications

/// What the iPhone notifies you of, as the Mac does: an agent needs you, finished a turn, or
/// collides with another. Each one is a switch in the app's settings.
enum CompanionNotificationSetting {
    static let needsYou = "notifyNeedsYou"
    static let turnFinished = "notifyTurnFinished"
    static let collision = "notifyCollision"
    /// Keep running in the background, so notifications come while the app isn't on screen.
    static let staysConnected = "staysConnectedInBackground"
    /// A tap for finished turns and collisions while the app is open, where they show no banner.
    static let foregroundHaptics = "foregroundHaptics"

    /// The Mac's defaults: who needs you and collisions on, finished turns off. No haptics until
    /// you ask: an iPhone on a stand would buzz against the desk.
    static func register(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [needsYou: true, turnFinished: false, collision: true, staysConnected: false,
                                     foregroundHaptics: false])
    }
}

/// Posts local notifications as the agents change (`CompanionAlerts` works out which), each kind
/// as its switch in the app's settings allows.
@MainActor
final class AgentNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Not kept: Swift 6.1 won't send a stored center across actors, as `await` on it would.
    private var center: UNUserNotificationCenter { .current() }
    private let defaults: UserDefaults
    private var previous: [AgentWidgetSnapshot.Agent]?
    private var askedForPermission = false
    private var lastHaptic: Date?
    /// Sends a notification's Allow or Deny to the Mac: nil once it took it, otherwise why not.
    var answer: (@MainActor (_ requestID: String, _ allow: Bool) async -> String?)?

    /// A permission request's notification, with Allow and Deny.
    static let permissionCategory = "permissionRequest"
    private static let allowAction = "allow"
    private static let denyAction = "deny"
    private static let answerFailedID = "answerFailed"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        CompanionNotificationSetting.register(in: defaults)
        center.delegate = self
        // Allow runs a command on the Mac, so the phone must be unlocked for it; Deny needn't be.
        let allow = UNNotificationAction(identifier: Self.allowAction, title: "Allow", options: [.authenticationRequired],
                                         icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let deny = UNNotificationAction(identifier: Self.denyAction, title: "Deny", options: [.destructive],
                                        icon: UNNotificationActionIcon(systemImageName: "xmark"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.permissionCategory, actions: [allow, deny], intentIdentifiers: []),
        ])
    }

    private var wantsAny: Bool {
        [CompanionNotificationSetting.needsYou, CompanionNotificationSetting.turnFinished,
         CompanionNotificationSetting.collision].contains { defaults.bool(forKey: $0) }
    }

    /// Asks once to post notifications, when some are wanted.
    func requestAuthorizationIfNeeded() async {
        guard wantsAny, !askedForPermission else { return }
        askedForPermission = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// A new connection: the next snapshot is the baseline again.
    func reset() {
        previous = nil
    }

    func update(_ snapshot: AgentWidgetSnapshot) {
        let changes = CompanionAlerts.changes(from: previous, to: snapshot.agents)
        previous = snapshot.agents
        if !changes.withdraw.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: changes.withdraw)
            center.removePendingNotificationRequests(withIdentifiers: changes.withdraw)
        }
        for alert in changes.post where defaults.bool(forKey: Self.setting(for: alert.kind)) {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = alert.quiet ? nil : .default
            // One thread per worktree, as the Mac's.
            content.threadIdentifier = alert.thread
            var info: [String: Any] = ["kind": alert.kind.rawValue, "quiet": alert.quiet]
            if let requestID = alert.requestID {
                content.categoryIdentifier = Self.permissionCategory
                info["requestID"] = requestID
            }
            content.userInfo = info
            center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
        }
    }

    /// A notification's Allow or Deny. If the Mac didn't take it, a notification says why, since
    /// the one you answered is gone.
    func handle(action: String, requestID: String) async {
        guard action == Self.allowAction || action == Self.denyAction, let answer else { return }
        let allow = action == Self.allowAction
        guard let failure = await answer(requestID, allow) else { return }
        postFailure(failure, allow: allow)
    }

    /// Not async: awaiting the center's `add` would send it across actors, which Swift 6.1 refuses.
    private func postFailure(_ failure: String, allow: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "Couldn't \(allow ? "allow" : "deny") from your iPhone"
        content.body = failure
        content.sound = .default
        content.userInfo = ["kind": CompanionForegroundAlert.answerFailed]
        center.add(UNNotificationRequest(identifier: Self.answerFailedID, content: content, trigger: nil))
    }

    /// The kinds of alert you asked to be told of, so the Mac makes iCloud alerts of only those.
    var wantedKinds: [String] {
        let kinds: [CompanionAlerts.Kind] = [.needsYou, .turnFinished, .collision]
        return kinds.filter { defaults.bool(forKey: Self.setting(for: $0)) }.map(\.rawValue)
    }

    private static func setting(for kind: CompanionAlerts.Kind) -> String {
        switch kind {
        case .needsYou: CompanionNotificationSetting.needsYou
        case .turnFinished: CompanionNotificationSetting.turnFinished
        case .collision: CompanionNotificationSetting.collision
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// With the app open, the cards already show what changed: only who needs you gets a banner,
    /// and the other kinds a tap if you turned haptics on.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        let info = notification.request.content.userInfo
        let shown = await present(kind: info["kind"] as? String, quiet: info["quiet"] as? Bool == true)
        var options: UNNotificationPresentationOptions = [.list]
        if shown.banner { options.insert(.banner) }
        if shown.sound { options.insert(.sound) }
        return options
    }

    /// How a notification shows with the app open; taps now if it should.
    private func present(kind: String?, quiet: Bool) -> CompanionForegroundAlert {
        let haptics = defaults.bool(forKey: CompanionNotificationSetting.foregroundHaptics)
        let shown = CompanionForegroundAlert.make(kind: kind, quiet: quiet, haptics: haptics)
        if let haptic = shown.haptic { tap(haptic) }
        return shown
    }

    private func tap(_ haptic: CompanionForegroundAlert.Haptic) {
        let now = Date()
        if let lastHaptic, now.timeIntervalSince(lastHaptic) < CompanionForegroundAlert.hapticSpacing { return }
        lastHaptic = now
        UINotificationFeedbackGenerator().notificationOccurred(haptic == .success ? .success : .warning)
    }

    /// A tap on a notification, or its Allow or Deny. iOS may have woken the app in the background
    /// for it, and waits for `completionHandler`.
    ///
    /// Not the async form: Swift calls that one's completion handler from a background thread, and
    /// UIKit stops the app when it is (every tap on a notification crashed the app).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let requestID = response.notification.request.content.userInfo["requestID"] as? String
        // Called on the main actor below, and only once.
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            if let requestID { await handle(action: action, requestID: requestID) }
            done()
        }
    }
}
