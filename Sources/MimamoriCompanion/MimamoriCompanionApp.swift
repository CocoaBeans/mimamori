import MimamoriShared
import SwiftUI
import UIKit

/// Mimamori's iPhone companion: the agents at work on your Mac, and who needs you.
@main
struct MimamoriCompanionApp: App {
    @State private var model = CompanionModel()
    @State private var keepAlive = BackgroundKeepAlive()
    @AppStorage(CompanionNotificationSetting.staysConnected) private var staysConnected = false
    @AppStorage(LiveActivitySetting.shows) private var showsLiveActivity = true
    @State private var screen = ScreenKeeper()
    @AppStorage(ScreenKeeper.keepsScreenOn) private var keepsScreenOn = false
    @AppStorage(ScreenKeeper.onlyWhileCharging) private var onlyWhileCharging = true
    @AppStorage(TailscaleSetting.uses) private var usesTailscale = true
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Opens the background log, which notes the start and whether iOS ended the app before.
        _ = BackgroundLog.shared
    }

    private var screenStaysOn: Bool {
        ScreenKeeper.staysOn(asked: keepsScreenOn, onlyWhileCharging: onlyWhileCharging,
                             active: scenePhase == .active, charging: screen.isCharging)
    }

    var body: some Scene {
        WindowGroup {
            AgentsScreen(model: model)
                .task {
                    // `-companionDemo YES` opens in the demo, as Try the Demo does. In debug builds,
                    // `-companionDemo screenshots` opens the App Store screenshots' own sample Mac.
                    #if DEBUG
                    if UserDefaults.standard.string(forKey: "companionDemo") == "screenshots" { model.startDemo(.screenshots) }
                    #endif
                    if UserDefaults.standard.bool(forKey: "companionDemo") { model.startDemo() }
                    model.start()
                    #if DEBUG
                    // For scripted runs: `-pairingLink <link>` pairs as opening the link does.
                    if let link = UserDefaults.standard.string(forKey: "pairingLink"), let url = URL(string: link) {
                        model.pair(with: url)
                    }
                    #endif
                }
                // The Mac's pairing code, opened from the Camera, or an agent tapped in a widget.
                .onOpenURL { url in model.open(url) }
                .onChange(of: usesTailscale) { model.tailscaleChanged() }
                .onChange(of: screenStaysOn, initial: true) { _, on in
                    UIApplication.shared.isIdleTimerDisabled = on
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        BackgroundLog.shared.cameToFront()
                        let keptAlive = keepAlive.isRunning
                        keepAlive.stop()
                        model.liveActivity.appIsActive = true
                        model.widget.cameToFront()
                        model.resume(keptAlive: keptAlive)
                        model.updateLiveActivity()
                    case .background:
                        model.liveActivity.appIsActive = false
                        let stays = staysConnected && BackgroundKeepAlive.isAvailable && (model.chosen != nil || model.demo != nil)
                        model.widget.leftFront(stayingConnected: stays)
                        // Staying connected, the app keeps running and tells you as agents change,
                        // the demo's too; otherwise iOS suspends it, so it lets go of the Mac first,
                        // and takes down a Live Activity that nothing would update.
                        if stays {
                            keepAlive.start()
                        } else {
                            BackgroundLog.shared.add(.app, BackgroundKeepAlive.isAvailable && !staysConnected
                                ? "Went to the background, not staying connected: Stay connected is off"
                                : "Went to the background, not staying connected")
                            model.liveActivity.end()
                            model.suspend()
                        }
                    default:
                        break
                    }
                }
                .onChange(of: [staysConnected, showsLiveActivity]) { model.updateLiveActivity() }
        }
    }
}

/// The agents on the connected Mac in the Agents window's groups, as its cards: detailed, or
/// compact, as the toolbar's switch says.
struct AgentsScreen: View {
    let model: CompanionModel
    @AppStorage("showsDetails") private var detailed = true
    @AppStorage("collapsedGroups") private var collapsedGroups = ""
    @State private var showingSettings = false
    /// The agent whose list of actions is open, by worktree.
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    StatusRow(model: model)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if let snapshot = model.snapshot, model.connectedMac != nil || model.fromCloud {
                        if snapshot.agents.isEmpty {
                            Text("No agents at work.")
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                        // Steps' ages and the timeline's end move with the clock. A plain stack, and
                        // cards keyed by group too: a lazy stack kept showing a card in the group it
                        // had left, under that group's old count.
                        TimelineView(.periodic(from: .now, by: 5)) { context in
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(AgentGroup.group(snapshot.agents), id: \.group) { entry in
                                    let collapsed = isCollapsed(entry.group)
                                    AgentGroupHeader(group: entry.group, agents: entry.agents, collapsed: collapsed) {
                                        toggle(entry.group)
                                    }
                                    .padding(.top, 6)
                                    if !collapsed {
                                        ForEach(entry.agents) { agent in
                                            AgentCardView(agent: agent, detailed: detailed, now: context.date,
                                                          answer: agent.permissionRequest.flatMap { model.answers[$0.id] }) { reply in
                                                if let request = agent.permissionRequest {
                                                    Task { await model.answer(request, reply) }
                                                }
                                            }
                                            .contentShape(Rectangle())
                                            .onTapGesture { path.append(agent.id) }
                                            .accessibilityAction(named: "Show Actions") { path.append(agent.id) }
                                            .id("\(entry.group.rawValue) \(agent.id)")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .animation(.easeOut(duration: 0.2), value: model.snapshot?.agents.map(\.id))
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Agents")
            .onChange(of: model.asked, initial: true) { _, worktree in
                guard let worktree else { return }
                model.asked = nil
                showingSettings = false
                path = [worktree]
            }
            .navigationDestination(for: String.self) { worktree in
                AgentActionsView(model: model, worktree: worktree)
            }
            .sheet(isPresented: $showingSettings) {
                CompanionSettingsSheet(notifier: model.notifier)
            }
            .alert("Paired with \(model.justPaired?.name ?? "your Mac")", isPresented: Binding(
                get: { model.justPaired != nil }, set: { if !$0 { model.dismissJustPaired() } })) {
                Button("OK") { model.dismissJustPaired() }
            } message: {
                Text(CompanionCloudReader.isAvailable
                     ? "Its agents show here whenever this iPhone is on the same network, and through iCloud anywhere else."
                     : "Its agents show here whenever this iPhone is on the same network.")
            }
            .refreshable { model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .help("Notifications, connection, screen and help")
                    .accessibilityLabel("Settings")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Toggle(isOn: $detailed) {
                        Label("Details", systemImage: "rectangle.grid.1x2")
                    }
                    .help(detailed ? "Showing each agent's task, steps and files. Tap for one line per agent." : "Show each agent's task, recent steps and files")
                    .accessibilityLabel("Details")
                    MacPicker(model: model)
                }
            }
        }
    }

    private func isCollapsed(_ group: AgentGroup) -> Bool {
        collapsedGroups.split(separator: ",").contains(Substring(String(group.rawValue)))
    }

    /// Folds a group to its header, or opens it; remembered across launches.
    private func toggle(_ group: AgentGroup) {
        var keys = Set(collapsedGroups.split(separator: ",").map(String.init))
        let key = String(group.rawValue)
        if keys.contains(key) { keys.remove(key) } else { keys.insert(key) }
        withAnimation(.easeOut(duration: 0.2)) { collapsedGroups = keys.sorted().joined(separator: ",") }
    }
}

/// Which Mac, whether it's connected, and how quickly the last change arrived.
private struct StatusRow: View {
    let model: CompanionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            connection
            if let note = model.cloudNote {
                Label(note, systemImage: "icloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Still looking for the Mac, and where.
    private var looking: some View {
        Label(model.pairing.map { "Finishing pairing: looking for \($0.name) on this network…" }
              ?? (model.chosen?.reach != nil && model.usesTailscale
                  ? "Looking for \(model.chosen?.name ?? "your Mac") on this network, then over Tailscale…"
                  : "Looking for \(model.chosen?.name ?? "your Mac") on this network…"),
              systemImage: "magnifyingglass")
    }

    @ViewBuilder private var connection: some View {
        switch model.status {
        case .unpaired:
            PairingHelp(model: model)
        case .searching:
            if let note = model.searchNote {
                SearchNoteView(note: note)
            } else {
                looking
            }
        case .connecting(let name):
            Label(model.pairing != nil ? "Finishing pairing with \(name)…"
                  : model.isAway ? "Connecting to \(name) over Tailscale…" : "Connecting to \(name)…",
                  systemImage: "network")
        case .connected where model.demo?.sample == .tryIt:
            DemoBanner(model: model)
        case .connected(let name):
            VStack(alignment: .leading, spacing: 2) {
                Label(name, systemImage: "lock.desktopcomputer")
                if let receivedAt = model.receivedAt, let delay = model.delay {
                    Text("\(model.isAway ? "Over Tailscale. " : "")Updated \(receivedAt.formatted(date: .omitted, time: .standard)), \(Self.milliseconds(delay)) after the Mac sent it")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .unavailable(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private static func milliseconds(_ interval: TimeInterval) -> String {
        "\(max(0, Int((interval * 1000).rounded()))) ms"
    }
}

/// How to pair, before any Mac is, and a demo to try meanwhile.
private struct PairingHelp: View {
    let model: CompanionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Pair with your Mac", systemImage: "desktopcomputer.and.iphone")
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text("1. On your Mac, open Mimamori › Settings › iPhone and turn on Show agents on your iPhone.")
                Text("2. Choose Pair iPhone…")
                Text("3. Point this iPhone's Camera at the code, and tap the link to open it here.")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Text("Your iPhone and Mac need to be on the same network.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Divider()
            HStack {
                Text("No Mac at hand? See it with sample agents.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Try the Demo") { model.startDemo() }
                    .buttonStyle(.bordered)
                    .help("Show sample agents, to see how Mimamori works without a Mac")
                    .accessibilityHint("Shows sample agents instead of your Mac's")
            }
        }
    }
}

/// Says the agents on screen are the demo's, with the way out.
private struct DemoBanner: View {
    let model: CompanionModel

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Label(model.demo?.macName ?? "Demo", systemImage: "sparkles.rectangle.stack")
                Text("Sample agents, to try Mimamori without a Mac. Allow, Deny and answers go nowhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("End Demo") { model.endDemo() }
                .buttonStyle(.bordered)
                .help(model.pairedMacs.isEmpty ? "Back to pairing with your Mac" : "Back to your Mac's agents")
                .accessibilityHint("Leaves the demo")
        }
    }
}

/// The paired Macs, to switch between or forget.
private struct MacPicker: View {
    let model: CompanionModel
    @State private var forgetting: PairedMac?

    var body: some View {
        Menu {
            ForEach(model.pairedMacs) { mac in
                Button {
                    model.choose(mac)
                } label: {
                    if mac.macID == model.chosen?.macID, model.demo == nil {
                        Label(mac.name, systemImage: "checkmark")
                    } else if model.foundMacs[mac.macID] == nil {
                        Text("\(mac.name) (not found)")
                    } else {
                        Text(mac.name)
                    }
                }
            }
            if !model.pairedMacs.isEmpty { Divider() }
            if model.demo != nil {
                Button("End Demo", systemImage: "xmark.rectangle") { model.endDemo() }
            } else {
                Button("Try the Demo", systemImage: "sparkles.rectangle.stack") { model.startDemo() }
            }
            if let chosen = model.chosen, model.demo == nil {
                Divider()
                Button("Forget \(chosen.name)…", systemImage: "xmark.circle", role: .destructive) {
                    forgetting = chosen
                }
            }
        } label: {
            Image(systemName: "desktopcomputer")
        }
        .help("Choose a Mac, or try the demo")
        .accessibilityLabel("Choose a Mac")
        .confirmationDialog("Forget \(forgetting?.name ?? "this Mac")?", isPresented: Binding(
            get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                if let forgetting { model.forget(forgetting) }
                forgetting = nil
            }
        } message: {
            Text("To see its agents again, pair again from the Mac. Remove this iPhone there too, in Mimamori › Settings › iPhone.")
        }
    }
}

/// Why the Mac isn't found, while the phone keeps looking, and how to connect directly anyway.
private struct SearchNoteView: View {
    /// Off once dismissed: someone on the same blocked network every day knows it by then.
    @AppStorage(ConnectionTipSetting.shows) private var showsTip = true
    let note: CompanionModel.SearchNote

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(note.title, systemImage: note.symbol)
            Text(note.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let tip = note.tip, showsTip {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(tip, systemImage: "lightbulb")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Dismiss Tip", systemImage: "xmark") {
                        withAnimation(.easeOut(duration: 0.2)) { showsTip = false }
                    }
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
                    .help("Don't show this tip again")
                    .accessibilityLabel("Dismiss tip")
                    .accessibilityHint("Hides how to connect directly. Settings can show it again.")
                }
            }
        }
    }
}
