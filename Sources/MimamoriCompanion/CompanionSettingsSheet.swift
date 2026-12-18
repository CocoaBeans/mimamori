import ActivityKit
import SwiftUI
import UIKit
import UserNotifications

/// The iPhone's own settings: what to be notified of, and whether to stay connected in the
/// background so the notifications come while the app isn't on screen.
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
                Section {
                    Toggle("An agent needs you", isOn: $needsYou)
                        .accessibilityHint("Permission requests and questions")
                    Toggle("An agent finishes a turn", isOn: $turnFinished)
                    Toggle("Two agents edit the same file", isOn: $collision)
                    if notificationsDenied {
                        Button("Turn On Notifications in Settings…") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                        .help("Notifications for Mimamori are off in Settings")
                    }
                } header: {
                    Text("Notify me when")
                } footer: {
                    if BackgroundKeepAlive.isAvailable {
                        Text("As your Mac does. Without staying connected below, they come only while Mimamori is open.")
                    } else {
                        Text("As your Mac does, while Mimamori is open.")
                    }
                }

                Section {
                    Toggle("Haptics while Mimamori is open", isOn: $foregroundHaptics)
                        .disabled(!turnFinished && !collision)
                        .help("Tap when an agent finishes a turn or two agents edit the same file, while Mimamori is open")
                } footer: {
                    Text("While Mimamori is open, its cards show what changed instead of a banner. With this on, you also feel a tap when an agent finishes a turn or two agents edit the same file, for those you're notified of. An agent that needs you sounds either way.")
                }

                // App Store builds can't keep running in the background, so they have no switch for it.
                if BackgroundKeepAlive.isAvailable {
                    Section {
                        Toggle("Stay connected in the background", isOn: $staysConnected)
                            .help("Keep running after you leave Mimamori, to tell you when an agent needs you")
                    } footer: {
                        Text("Mimamori keeps running after you leave it, playing silence so iOS doesn't suspend it, and keeps in touch with your Mac so it can tell you when an agent needs you. Your own music keeps playing. It uses more battery: turn it off when you don't need it.")
                    }

                    Section {
                        Toggle("Show agents on the Lock Screen", isOn: $showsLiveActivity)
                            .disabled(!staysConnected)
                            .help("A Live Activity with your agents, on the Lock Screen and in the Dynamic Island")
                        if liveActivitiesDenied {
                            Button("Turn On Live Activities in Settings…") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                            .help("Live Activities for Mimamori are off in Settings")
                        }
                    } footer: {
                        Text("A Live Activity shows who needs you and who's working, on the Lock Screen, in the Dynamic Island and on an Apple Watch. It needs Stay connected in the background, which keeps it current.")
                    }
                }

                Section {
                    Toggle("Connect over Tailscale", isOn: $usesTailscale)
                        .help("Reach your Mac over Tailscale when it isn't on this network")
                } footer: {
                    Text(CompanionCloudReader.isAvailable
                         ? "When your Mac isn't on this network, Mimamori tries its Tailscale address. Off, it shows your agents through iCloud instead, every few seconds rather than live."
                         : "When your Mac isn't on this network, Mimamori tries its Tailscale address. Turn this off if you don't use Tailscale.")
                }

                Section {
                    Toggle("Tips for connecting directly", isOn: $showsConnectionTip)
                        .help("Say how to connect directly when your Mac can't be found on this network")
                } footer: {
                    Text("When Mimamori can't find your Mac on this network, as on guest Wi-Fi, a tip says how to connect directly: join this iPhone's Personal Hotspot from the Mac, or use Tailscale. Dismissing the tip turns this off.")
                }

                Section {
                    Toggle("Keep the screen on", isOn: $keepsScreenOn)
                        .help("Don't let the iPhone dim or lock while Mimamori is open")
                    Toggle("Only while charging", isOn: $onlyWhileCharging)
                        .disabled(!keepsScreenOn)
                        .help("Keep the screen on only while the iPhone is plugged in")
                } footer: {
                    Text("While Mimamori is open, the iPhone doesn't dim or lock, so your agents stay in view on a stand beside your Mac. Only while charging saves your battery when it's unplugged.")
                }

                Section {
                    NavigationLink {
                        BackgroundLogView(log: BackgroundLog.shared)
                    } label: {
                        Label("Background Log", systemImage: "list.bullet.rectangle")
                    }
                    .help("What the app did in the background, and when it stopped running")
                    .accessibilityHint("Shows what the app did in the background")
                } footer: {
                    Text("When the Live Activity says it hasn't been updated lately, this says when the app stopped running, and why if iOS said. It stays on this iPhone.")
                }

                // The App Store asks for the privacy policy within the app too (guideline 5.1.1).
                Section {
                    Link(destination: Self.privacyPolicy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    .help("Read what Mimamori keeps and sends, on its website")
                    .accessibilityHint("Opens the privacy policy in Safari")
                    Link(destination: Self.support) {
                        Label("Support", systemImage: "questionmark.circle")
                    }
                    .help("Ask a question or report a problem on GitHub")
                    .accessibilityHint("Opens Mimamori's issues on GitHub in Safari")
                } footer: {
                    Text(CompanionCloudReader.isAvailable
                         ? "Mimamori collects nothing about you: it talks only to the Macs you pair it with, and through your own iCloud, encrypted with the pairing's key."
                         : "Mimamori collects nothing about you: it talks only to the Macs you pair it with.")
                }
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

    static let privacyPolicy = URL(string: "https://cocoabeans.github.io/mimamori/privacy.html")!
    static let support = URL(string: "https://github.com/CocoaBeans/mimamori/issues")!

    private func checkNotifications() async {
        notificationsDenied = await Self.authorizationStatus() == .denied
    }

    /// Off the main actor: the settings object isn't Sendable, and Swift 6.1 won't bring it across.
    private nonisolated static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
