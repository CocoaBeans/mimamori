import AppKit
import MimamoriCore
import SwiftUI

/// Settings › Browser: show the agents on a page for a browser on the local network, as the
/// iPhone's list or as a board, such as Safari on an iPad too old for the companion.
struct StatusBoardSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingNewLink = false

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
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Make a new link for the page?", isPresented: $confirmingNewLink) {
            Button("New Link", role: .destructive) { model.newStatusBoardLink() }
        } message: {
            Text("The current link stops working at once. Open the new one on each device that shows your agents.")
        }
    }
}
