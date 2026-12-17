import AppKit
import MimamoriCore
import SwiftUI

/// Settings › Status Board: show the agents on a page for a browser on the local network, such as
/// Safari on an iPad too old for the companion.
struct StatusBoardSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingNewLink = false

    private var board: StatusBoardController { model.statusBoard }

    var body: some View {
        let settings = SettingsBinding.make(model)
        Form {
            Section {
                Toggle("Show agents on a status board", isOn: settings.statusBoardEnabled)
                    .help("Serve a page that shows your agents to a web browser on your local network")
                if let problem = board.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Status board")
            } footer: {
                Text("A page that shows your agents, as the desktop widgets do, in a web browser on your local network: for an iPad on your desk, even one too old for the iPhone companion (iPadOS 15 or later). Only a browser given the board's link can open it, since the link holds a key. The page travels unencrypted over your network, so use it on a network you trust. Off, nothing listens. Tasks and steps reach the board only when \u{201C}Show tasks and steps in widgets\u{201D} is on, in Settings › Agents.")
            }

            if let link = model.statusBoardLink {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        QRCodeImage(text: link.absoluteString)
                            .frame(width: 150, height: 150)
                            .accessibilityLabel("Code for the status board's link")
                            .help("Scan this with the iPad's camera to open the board")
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
                                .help("Copy the board's link, to send to the iPad")
                                .accessibilityLabel("Copy the status board's link")
                                Button("Open") { NSWorkspace.shared.open(link) }
                                    .help("Open the board in your browser here, to see what the iPad shows")
                                    .accessibilityLabel("Open the status board in your browser")
                            }
                            Button("New Link…") { confirmingNewLink = true }
                                .help("Make a new link; the current one stops working at once")
                                .accessibilityLabel("Make a new link for the status board")
                        }
                    }
                } header: {
                    Text("Link")
                } footer: {
                    Text("Open the Camera on the iPad and point it at the code, or type the link into Safari. The iPad needs to be on the same network as this Mac.")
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
        .confirmationDialog("Make a new link for the status board?", isPresented: $confirmingNewLink) {
            Button("New Link", role: .destructive) { model.newStatusBoardLink() }
        } message: {
            Text("The current link stops working at once. Open the new one on each device that shows the board.")
        }
    }
}
