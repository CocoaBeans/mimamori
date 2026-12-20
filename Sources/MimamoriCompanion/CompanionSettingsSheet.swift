import ActivityKit
import SwiftUI
import UIKit
import UserNotifications

/// The iPhone's own settings, in headed groups: notifications and haptics, the background, the
/// connection, the screen, then help and the app's version.
struct CompanionSettingsSheet: View {
    let notifier: AgentNotifier
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(CompanionNotificationSetting.needsYou) private var needsYou = true
    @AppStorage(CompanionNotificationSetting.turnFinished) private var turnFinished = false
    @AppStorage(CompanionNotificationSetting.collision) private var collision = true
    @AppStorage(CompanionNotificationSetting.staysConnected) private var staysConnected = false
    @AppStorage(CompanionNotificationSetting.foregroundHaptics) private var foregroundHaptics = false
    @AppStorage(LiveActivitySetting.shows) private var showsLiveActivity = true
    @AppStorage(ScreenKeeper.keepsScreenOn) private var keepsScreenOn = false
    @AppStorage(ScreenKeeper.onlyWhileCharging) private var onlyWhileCharging = true
    @AppStorage(TailscaleSetting.uses) private var usesTailscale = true
    @AppStorage(ConnectionTipSetting.shows) private var showsConnectionTip = true
    @State private var notificationsDenied = false
    /// Live Activities are off for Mimamori in Settings.
    private var liveActivitiesDenied: Bool { !ActivityAuthorizationInfo().areActivitiesEnabled }

    var body: some View {
        NavigationStack {
            Form {
                notifications
                haptics
                // App Store builds can't keep running in the background, so they have no switch for it.
                if BackgroundKeepAlive.isAvailable { background }
                connection
                screen
                helpAndAbout
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .help("Close settings")
                }
            }
            .task { await checkNotifications() }
            .onChange(of: [needsYou, turnFinished, collision]) {
                Task {
                    await notifier.requestAuthorizationIfNeeded()
                    await checkNotifications()
                }
            }
        }
    }

    private var notifications: some View {
        Section {
            Toggle("An agent needs you", isOn: $needsYou)
                .help("Notify you of permission requests and questions")
                .accessibilityHint("Permission requests and questions")
            Toggle("An agent finishes a turn", isOn: $turnFinished)
                .help("Notify you when an agent finishes a turn")
            Toggle("Two agents edit the same file", isOn: $collision)
                .help("Notify you when two agents edit the same file")
            if notificationsDenied {
                Button("Turn On Notifications in Settings…") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .help("Notifications for Mimamori are off in Settings")
            }
        } header: {
            Text("Notify me when")
        } footer: {
            Text(BackgroundKeepAlive.isAvailable
                 ? "As your Mac does, while Mimamori is open or stays connected in the background."
                 : "As your Mac does, while Mimamori is open.")
        }
    }

    /// Without a header, so it reads as part of the notifications above it.
    private var haptics: some View {
        Section {
            Toggle("Haptics while Mimamori is open", isOn: $foregroundHaptics)
                .disabled(!turnFinished && !collision)
                .help("Tap when an agent finishes a turn or two agents edit the same file, while Mimamori is open")
        } footer: {
            Text("While Mimamori is open, the cards show what changed instead of a banner. With this on, you also feel a tap for those you're notified of. An agent that needs you sounds either way.")
        }
    }

    private var background: some View {
        Section {
            Toggle("Stay connected in the background", isOn: $staysConnected)
                .help("Keep running after you leave Mimamori, to tell you when an agent needs you")
            Toggle("Show agents on the Lock Screen", isOn: $showsLiveActivity)
                .disabled(!staysConnected)
                .help("A Live Activity with your agents, on the Lock Screen, in the Dynamic Island and on an Apple Watch. It needs Stay connected in the background, which keeps it current.")
            if liveActivitiesDenied {
                Button("Turn On Live Activities in Settings…") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .help("Live Activities for Mimamori are off in Settings")
            }
        } header: {
            Text("In the background")
        } footer: {
            Text("Mimamori plays silence so iOS doesn't suspend it, and your own music keeps playing. It uses more battery: turn it off when you don't need it.")
        }
    }

    private var connection: some View {
        Section {
            Toggle("Connect over Tailscale", isOn: $usesTailscale)
                .help("Reach your Mac over Tailscale when it isn't on this network")
            Toggle("Tips for connecting directly", isOn: $showsConnectionTip)
                .help("When your Mac can't be found on this network, as on guest Wi-Fi, say how to connect directly. Dismissing the tip turns this off.")
        } header: {
            Text("Connection")
        } footer: {
            Text(CompanionCloudReader.isAvailable
                 ? "Away from your Mac's network, Mimamori tries its Tailscale address. Without Tailscale, it shows your agents through iCloud, every few seconds rather than live."
                 : "Away from your Mac's network, Mimamori tries its Tailscale address. Turn this off if you don't use Tailscale.")
        }
    }

    private var screen: some View {
        Section {
            Toggle("Keep the screen on", isOn: $keepsScreenOn)
                .help("Don't let the iPhone dim or lock while Mimamori is open")
            Toggle("Only while charging", isOn: $onlyWhileCharging)
                .disabled(!keepsScreenOn)
                .help("Keep the screen on only while the iPhone is plugged in")
        } header: {
            Text("Screen")
        } footer: {
            Text("Keeps your agents in view while Mimamori is open, as on a stand beside your Mac.")
        }
    }

    private var helpAndAbout: some View {
        Section {
            NavigationLink {
                BackgroundLogView(log: BackgroundLog.shared)
            } label: {
                Label("Background Log", systemImage: "list.bullet.rectangle")
            }
            .help("What the app did in the background, and when and why it stopped running. It stays on this iPhone.")
            .accessibilityHint("Shows what the app did in the background")
            Link(destination: Self.support) {
                Label("Support", systemImage: "questionmark.circle")
            }
            .help("Ask a question or report a problem on GitHub")
            .accessibilityHint("Opens Mimamori's issues on GitHub in Safari")
            // The App Store asks for the privacy policy within the app too (guideline 5.1.1).
            Link(destination: Self.privacyPolicy) {
                Label("Privacy Policy", systemImage: "hand.raised")
            }
            .help("Read what Mimamori keeps and sends, on its website")
            .accessibilityHint("Opens the privacy policy in Safari")
            LabeledContent("Version", value: Self.version)
                .help("This app's version and build")
        } header: {
            Text("Help and About")
        } footer: {
            Text(CompanionCloudReader.isAvailable
                 ? "Mimamori collects nothing about you: it talks only to the Macs you pair it with, and through your own iCloud, encrypted with the pairing's key."
                 : "Mimamori collects nothing about you: it talks only to the Macs you pair it with.")
        }
    }

    static let privacyPolicy = URL(string: "https://cocoabeans.github.io/mimamori/privacy.html")!
    static let support = URL(string: "https://github.com/CocoaBeans/mimamori/issues")!

    /// As the Mac's About window shows it: "1.8.0 (13)".
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }()

    private func checkNotifications() async {
        notificationsDenied = await Self.authorizationStatus() == .denied
    }

    /// Off the main actor: the settings object isn't Sendable, and Swift 6.1 won't bring it across.
    private nonisolated static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
