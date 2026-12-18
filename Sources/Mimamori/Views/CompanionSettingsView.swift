import AppKit
import CoreImage.CIFilterBuiltins
import MimamoriCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings › iPhone: show the agents on paired iPhones, pair one, and remove one.
struct CompanionSettingsView: View {
    /// Mimamori Companion on the App Store.
    static let appStore = URL(string: "https://apps.apple.com/app/id6832420977")!

    @Environment(AppModel.self) private var model
    @State private var pairing = false
    @State private var removing: CompanionPairings.Phone?
    @State private var choosingPushKey = false
    @State private var pushKeyError: String?

    private var companion: CompanionController { model.companion }

    var body: some View {
        let settings = SettingsBinding.make(model)
        Form {
            Section {
                Toggle("Show agents on your iPhone", isOn: settings.companionEnabled)
                    .help("Let paired iPhones on your network show your agents, as the Agents window does")
                if let problem = companion.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("iPhone companion")
            } footer: {
                Text("With this on, Mimamori listens on your local network for the iPhones paired below, and only those: each connects with a key of its own, encrypted, so nobody else on the network can read what is sent. Off, nothing listens. The first time, macOS asks to let Mimamori find devices on your local network.")
            }

            Section {
                if companion.pairings.phones.isEmpty {
                    Text("No iPhone is paired yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(companion.pairings.phones) { phone in
                    PairedPhoneRow(phone: phone, connected: companion.connected.contains(phone.id)) {
                        removing = phone
                    }
                }
                Button("Pair iPhone…") {
                    companion.startPairing()
                    pairing = companion.pairingCode != nil
                }
                .disabled(!companion.isOn)
                .help(companion.isOn
                      ? "Show a code to scan with your iPhone's camera"
                      : "Turn on Show agents on your iPhone first")
                Link(destination: Self.appStore) {
                    Label("Get the iPhone App", systemImage: "arrow.up.right.square")
                }
                .help("Open Mimamori Companion on the App Store, free for iOS 18 or later")
                .accessibilityHint("Opens the App Store")
            } header: {
                Text("Paired iPhones")
            } footer: {
                Text("Install Mimamori Companion on your iPhone from the App Store, then choose Pair iPhone… and scan the code with the iPhone's camera. Tasks and steps reach the iPhone only when \u{201C}Show tasks and steps in widgets\u{201D} is on, in Settings › Agents.")
            }

            Section {
                // Tailscale comes and goes, so look again every few seconds while this is open.
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    if let reach = companion.reach {
                        Label("Reachable over Tailscale at \(reach.hosts[0]), port \(String(reach.port))",
                              systemImage: "network")
                            .textSelection(.enabled)
                            .help("The address your paired iPhones use when they can't find this Mac on their network")
                    } else {
                        Label("Not on a tailnet", systemImage: "network.slash")
                            .foregroundStyle(.secondary)
                            .help("Turn on Tailscale on this Mac to reach it from your iPhone away from this network")
                    }
                }
            } header: {
                Text("Away from this network")
            } footer: {
                Text("With Tailscale on this Mac and your iPhone, signed in to the same tailnet, your iPhone reaches Mimamori from anywhere. Paired iPhones learn this Mac's tailnet address when they connect here, and use it when they can't find the Mac on their network; the connection stays encrypted with the pairing's key. An iPhone shows your agents this way while Mimamori is open on it.")
            }

            Section {
                if let keyID = companion.pushKeyID {
                    LabeledContent("Push key") {
                        HStack {
                            Text(keyID).monospaced().textSelection(.enabled)
                            Button("Remove") { companion.removePushKey() }
                                .help("Stop updating iPhones' Live Activities by push, and delete the key from this Mac's keychain")
                                .accessibilityLabel("Remove push key \(keyID)")
                        }
                    }
                } else {
                    Button("Add Push Key…") { choosingPushKey = true }
                        .help("Choose the .p8 file of a push key from the Apple Developer account that signs your iPhone app")
                }
                if let problem = pushKeyError ?? companion.pushProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Live Activity")
            } footer: {
                Text("iOS doesn't let the iPhone app update its Live Activity while it's in the background, so Mimamori can do it from this Mac through Apple's push service: with this, the Lock Screen stays current, even away from home. It works with an iPhone app you build and sign yourself: add a push key (a .p8 file from Keys in your Apple Developer account, with Apple Push Notifications service on) from the same team. The key stays in this Mac's keychain. What the Live Activity shows, your agents' names, states and latest steps, goes through Apple's push service as it is, not encrypted with the pairing's key.")
            }
        }
        .fileImporter(isPresented: $choosingPushKey, allowedContentTypes: [UTType(filenameExtension: "p8") ?? .data]) { result in
            pushKeyError = nil
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try companion.addPushKey(fileName: url.lastPathComponent, data: Data(contentsOf: url))
            } catch {
                pushKeyError = error.localizedDescription
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $pairing, onDismiss: { companion.endPairing() }) {
            PairingSheet(companion: companion) { pairing = false }
        }
        .confirmationDialog("Remove \(removing?.name ?? "this iPhone")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { companion.remove(removing) }
                removing = nil
            }
        } message: {
            Text("It stops showing your agents at once. To use it again, pair it again.")
        }
    }
}

/// A paired phone: its name, and whether it's connected or when it was last.
private struct PairedPhoneRow: View {
    let phone: CompanionPairings.Phone
    let connected: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "iphone")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(phone.name)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(connected ? .green : .secondary)
            }
            Spacer()
            Button("Remove…", action: onRemove)
                .help("Unpair \(phone.name): it can no longer connect")
                .accessibilityLabel("Remove \(phone.name)")
        }
    }

    private var detail: String {
        if connected { return "Connected" }
        if let seen = phone.lastSeen { return "Last connected \(Format.relative(seen, to: Date()))" }
        return "Paired \(Format.dateTime.string(from: phone.pairedAt))"
    }
}

/// The code to scan, until a phone pairs with it.
private struct PairingSheet: View {
    let companion: CompanionController
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let phone = companion.justPaired {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.green)
                Text("Paired with \(phone.name)")
                    .font(.title2.weight(.semibold))
                Text("It shows your agents whenever it's on the same network as this Mac.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if let code = companion.pairingCode {
                Text("Pair your iPhone")
                    .font(.title2.weight(.semibold))
                QRCodeImage(text: code.url.absoluteString)
                    .frame(width: 220, height: 220)
                    .accessibilityLabel("Pairing code for Mimamori on your iPhone")
                Text("Open the Camera on your iPhone and point it at the code, then tap the link to open it in Mimamori. Your iPhone needs to be on the same network as this Mac.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The code works once, while this window is open.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                WaitingForPhone(companion: companion)
            }
            Button(companion.justPaired != nil ? "Done" : "Cancel", action: onDone)
                .keyboardShortcut(companion.justPaired != nil ? .defaultAction : .cancelAction)
                .help(companion.justPaired != nil ? "Close this window" : "Close this window; the code stops working")
        }
        .padding(24)
        .frame(width: 360)
    }
}

/// Waiting for the phone to connect with the code; after a while, what to check.
private struct WaitingForPhone: View {
    let companion: CompanionController
    /// Long enough for the Camera, the link and a connection.
    private static let patience: TimeInterval = 20

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let waited = companion.pairingStartedAt.map { context.date.timeIntervalSince($0) } ?? 0
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for your iPhone…")
                        .foregroundStyle(.secondary)
                }
                if let problem = companion.problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else if waited >= Self.patience {
                    Text("Still nothing? Check that the iPhone is on the same network as this Mac, not on its cable, and that Mimamori is allowed in Privacy & Security › Local Network, in System Settings here and in Settings on the iPhone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// `text` as a QR code, its modules kept sharp. The status board's link uses it too.
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(10)
                .background(.white, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
