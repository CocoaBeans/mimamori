import AppKit
import MimamoriCore
import SwiftUI

/// Settings › Browser: show the agents on a page for a browser on the local network, as the
/// iPhone's list or as a board, such as Safari on an iPad too old for the companion, and pair
/// browsers to answer permission requests from it over Tailscale.
struct StatusBoardSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingNewLink = false
    @State private var pairing = false
    @State private var removing: StatusBoardPairings.Browser?

    private var board: StatusBoardController { model.statusBoard }

    var body: some View {
        let settings = SettingsBinding.make(model)
        Form {
            Section {
                Toggle("Show agents in a browser", isOn: settings.statusBoardEnabled)
                    .help("Serve a page that shows your agents to web browsers on your local network")
                if let problem = board.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Agents in a browser")
            } footer: {
                Text("A page that shows your agents in a web browser on your local network, two ways: Agents, the iPhone app's cards, for a phone or a laptop, and Board, a wall of them for an iPad on your desk, even one too old for the iPhone companion (iPadOS 15 or later). It opens on Agents on a narrow screen and on Board on a wide one. Only a browser given the link can open it, since the link holds a key. The page travels unencrypted over your network, so use it on a network you trust. Off, nothing listens. Tasks and steps, and the files and commands on cards, reach the page only when \u{201C}Show tasks and steps in widgets\u{201D} is on, in Settings › Agents.")
            }

            if let link = model.statusBoardLink {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        QRCodeImage(text: link.absoluteString)
                            .frame(width: 150, height: 150)
                            .accessibilityLabel("Code for the page's link")
                            .help("Scan this with a phone's or an iPad's camera to open the page")
                        VStack(alignment: .leading, spacing: 10) {
                            Text(link.absoluteString)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("Link: \(link.absoluteString)")
                            HStack {
                                Button("Copy Link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(link.absoluteString, forType: .string)
                                }
                                .help("Copy the page's link, to send to another device")
                                .accessibilityLabel("Copy the page's link")
                                Button("Open") { NSWorkspace.shared.open(link) }
                                    .help("Open the page in your browser here, to see what other devices show")
                                    .accessibilityLabel("Open the page in your browser")
                            }
                            Button("New Link…") { confirmingNewLink = true }
                                .help("Make a new link; the current one stops working at once")
                                .accessibilityLabel("Make a new link for the page")
                        }
                    }
                } header: {
                    Text("Link")
                } footer: {
                    Text("Point a phone's or an iPad's camera at the code, or type the link into its browser. It needs to be on the same network as this Mac.")
                }

                Section {
                    Label("In Safari, choose Share › Add to Home Screen: the board opens full screen, as an app.",
                          systemImage: "plus.app")
                    Label("In Settings › Display & Brightness, set Auto-Lock to Never, so the screen stays on.",
                          systemImage: "lock.open")
                    Label("For a board that stays put, turn on Guided Access in Settings › Accessibility.",
                          systemImage: "hand.raised")
                } header: {
                    Text("Setting up an iPad")
                }

                AnsweringSection(pairing: $pairing, removing: $removing)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $pairing) {
            BrowserPairingSheet(model: model) { pairing = false }
        }
        .confirmationDialog("Remove \(removing?.name ?? "this browser")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { board.remove(removing) }
                removing = nil
            }
        } message: {
            Text("It can't answer requests any more, though it still shows your agents. To answer from it again, pair it again.")
        }
        .confirmationDialog("Make a new link for the page?", isPresented: $confirmingNewLink) {
            Button("New Link", role: .destructive) { model.newStatusBoardLink() }
        } message: {
            Text("The current link stops working at once. Open the new one on each device that shows your agents.")
        }
    }
}

/// Answering from a browser: the Mac's name on its tailnet, the command that serves the board over
/// HTTPS there, and the browsers paired to answer.
private struct AnsweringSection: View {
    @Environment(AppModel.self) private var model
    @Binding var pairing: Bool
    @Binding var removing: StatusBoardPairings.Browser?
    @State private var name = ""
    @State private var finding = false
    @State private var findProblem: String?
    @FocusState private var editingName: Bool

    private var board: StatusBoardController { model.statusBoard }
    private var tailnetName: String? { StatusBoardTailscale.normalizedName(model.settings.statusBoardTailnetName) }

    var body: some View {
        Section {
            LabeledContent("Name on the tailnet") {
                HStack {
                    TextField("Name on the tailnet", text: $name, prompt: Text("mac.tail1234.ts.net"))
                        .labelsHidden()
                        .focused($editingName)
                        .onSubmit(commitName)
                        .help("This Mac's name on your tailnet, as Tailscale shows it under MagicDNS")
                        .accessibilityLabel("This Mac's name on your tailnet")
                    Button(finding ? "Finding…" : "Find") { find() }
                        .disabled(finding || StatusBoardController.tailscaleTool == nil)
                        .help(StatusBoardController.tailscaleTool == nil
                              ? "Tailscale isn't installed on this Mac; type the name instead"
                              : "Ask Tailscale for this Mac's name on your tailnet")
                        .accessibilityLabel("Find this Mac's name with Tailscale")
                }
            }
            if let findProblem {
                Text(findProblem)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !model.settings.statusBoardTailnetName.isEmpty, tailnetName == nil {
                Label("That isn't a host name. Tailscale's look like mac.tail1234.ts.net.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if tailnetName != nil {
                ServeCommandRow(command: board.serveCommand)
            }

            ForEach(board.browsers) { browser in
                PairedBrowserRow(browser: browser) { removing = browser }
            }
            Button("Pair a Browser…") { pairing = true }
                .disabled(tailnetName == nil)
                .help(tailnetName == nil
                      ? "Set this Mac's name on your tailnet first"
                      : "Show a code that lets a browser answer permission requests")
                .accessibilityLabel("Pair a browser to answer permission requests")
        } header: {
            Text("Answering from a browser")
        } footer: {
            Text("A paired browser can allow and deny requests and answer agents' questions on the page, when it opens the page over HTTPS. Tailscale gives the page HTTPS: with Tailscale on this Mac and on the device, signed in to the same tailnet, run the command above once in Terminal; the first time, Tailscale asks you to turn on HTTPS for your tailnet. Then pair the browser. Over plain HTTP the page only shows your agents, since someone on the network could change what it sends. Requests reach the page only when \u{201C}Answer permission requests in Mimamori\u{201D} is on, in Settings › Agents.")
        }
        .onAppear { name = model.settings.statusBoardTailnetName }
        .onChange(of: editingName) { _, editing in
            if !editing { commitName() }
        }
        .task {
            // Fill the name in by itself the first time, when Tailscale can say it.
            if model.settings.statusBoardTailnetName.isEmpty, StatusBoardController.tailscaleTool != nil { find() }
        }
    }

    private func commitName() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = StatusBoardTailscale.normalizedName(typed) ?? typed
        name = stored
        guard stored != model.settings.statusBoardTailnetName else { return }
        var copy = model.settings
        copy.statusBoardTailnetName = stored
        model.updateSettings(copy)
    }

    private func find() {
        finding = true
        findProblem = nil
        Task {
            let found = await StatusBoardController.findTailnetName()
            finding = false
            guard let found else {
                findProblem = "Tailscale didn't give this Mac a name. Check that Tailscale is on and signed in, with MagicDNS turned on."
                return
            }
            name = found
            commitName()
        }
    }
}

/// The command to run once in Terminal, with a button to copy it.
private struct ServeCommandRow: View {
    let command: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Serve the board over HTTPS on your tailnet:")
            HStack(alignment: .top) {
                Text(command)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Command: \(command)")
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .help("Copy the command, to paste in Terminal")
                .accessibilityLabel("Copy the Tailscale command")
            }
        }
    }
}

/// A paired browser: its name, and when it last answered.
private struct PairedBrowserRow: View {
    let browser: StatusBoardPairings.Browser
    let onRemove: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "globe")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(browser.name)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove…", action: onRemove)
                .help("Unpair \(browser.name): it can no longer answer requests")
                .accessibilityLabel("Remove \(browser.name)")
        }
    }

    private var detail: String {
        if let answered = browser.lastAnsweredAt { return "Last answered \(Format.relative(answered, to: Date()))" }
        return "Paired \(Format.dateTime.string(from: browser.pairedAt))"
    }
}

/// Names a browser, then shows the link that pairs it, as a code to scan.
private struct BrowserPairingSheet: View {
    let model: AppModel
    let onDone: () -> Void
    @State private var name = ""
    @State private var code: StatusBoardPairingCode?
    @State private var problem: String?

    private var link: URL? { code.flatMap { model.statusBoardPairingLink(for: $0) } }

    var body: some View {
        VStack(spacing: 16) {
            Text("Pair a browser")
                .font(.title2.weight(.semibold))
            if let link {
                QRCodeImage(text: link.absoluteString)
                    .frame(width: 220, height: 220)
                    .accessibilityLabel("Code that pairs \(name)")
                    .help("Scan this with the device's camera to open the page paired")
                Text("On \(name), point the camera at the code, or open the link in its browser. The page keeps the pairing and takes it out of the address bar. For the page on a Home Screen, copy the link, then choose Pair… on the page and paste it.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.absoluteString, forType: .string)
                }
                .help("Copy the pairing link, to send to your own device")
                .accessibilityLabel("Copy the pairing link")
                Text("Whoever opens this link can answer your agents' requests, so keep it to your own devices.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel", action: cancel)
                        .keyboardShortcut(.cancelAction)
                        .help("Close this window and undo the pairing")
                        .accessibilityLabel("Cancel pairing")
                    Button("Done", action: onDone)
                        .keyboardShortcut(.defaultAction)
                        .help("Close this window; the browser stays paired")
                        .accessibilityLabel("Done pairing")
                }
            } else {
                TextField("Name", text: $name, prompt: Text("Kitchen iPad"))
                    .onSubmit(pair)
                    .help("What to call this browser: the activity feed says which one answered")
                    .accessibilityLabel("The browser's name")
                Text("Name the device the browser is on, such as Kitchen iPad. The activity feed says so when it answers.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Cancel", action: onDone)
                        .keyboardShortcut(.cancelAction)
                        .help("Close this window without pairing")
                        .accessibilityLabel("Cancel pairing")
                    Button("Pair", action: pair)
                        .keyboardShortcut(.defaultAction)
                        .disabled(trimmedName.isEmpty)
                        .help("Make the link that pairs this browser")
                        .accessibilityLabel("Pair the browser")
                }
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func pair() {
        // Return both submits the field and presses Pair: pair once.
        guard code == nil, !trimmedName.isEmpty else { return }
        name = trimmedName
        guard let made = model.statusBoard.pair(name: name) else {
            problem = "Mimamori couldn't keep the pairing in the Keychain."
            return
        }
        code = made
    }

    /// The link was never used, or shouldn't be: unpair it.
    private func cancel() {
        if let code, let browser = model.statusBoard.browsers.first(where: { $0.id == code.id }) {
            model.statusBoard.remove(browser)
        }
        onDone()
    }
}
