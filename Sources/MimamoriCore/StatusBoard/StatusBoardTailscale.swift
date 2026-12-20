import Foundation
import Network

/// Answers from a browser come through Tailscale: `tailscale serve` gives the board an HTTPS
/// address on the tailnet, `https://<mac>.<tailnet>.ts.net`, with a real certificate, and passes
/// requests on to Mimamori over the Mac's loopback. This finds the Mac's name there, and says which
/// pages may post and from where.
public enum StatusBoardTailscale {
    /// Where Tailscale's command-line tool is: inside the app, from Tailscale's site or the App
    /// Store, then where Homebrew and Tailscale's own installer put it.
    public static let toolPaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ]

    /// The Mac's name on its tailnet in `tailscale status --json`, or nil when it has none, as
    /// while Tailscale is logged out.
    public static func name(fromStatus json: Data) -> String? {
        guard let status = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let me = status["Self"] as? [String: Any],
              let name = me["DNSName"] as? String else { return nil }
        return normalizedName(name)
    }

    /// A name as typed or copied: "https://Studio.tail1234.ts.net/" is "studio.tail1234.ts.net".
    /// Nil for anything that isn't a host name.
    public static func normalizedName(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where name.hasPrefix(scheme) {
            name.removeFirst(scheme.count)
        }
        while name.hasSuffix("/") || name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, name.count <= 253 else { return nil }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy(isLabel) else { return nil }
        return name
    }

    private static func isLabel(_ label: Substring) -> Bool {
        guard !label.isEmpty, label.count <= 63, label.first != "-", label.last != "-" else { return false }
        return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// The command that serves the board over HTTPS on the tailnet. `--bg` keeps it serving once
    /// Terminal closes, and after a restart.
    /// - Parameter tool: the tool's path, when it isn't on the command line's path.
    public static func serveCommand(tool: String? = nil, port: Int) -> String {
        "\(tool ?? "tailscale") serve --bg \(port)"
    }

    /// The origins of the board's own page, the only ones that may post: over HTTPS on the
    /// tailnet, and on the Mac itself, where a browser counts `localhost` as secure.
    public static func origins(tailnetName: String?, port: Int) -> Set<String> {
        var origins: Set<String> = ["http://localhost:\(port)", "http://127.0.0.1:\(port)", "http://[::1]:\(port)"]
        if let tailnetName, let name = normalizedName(tailnetName) { origins.insert("https://\(name)") }
        return origins
    }

    /// Whether a connection comes from the Mac itself, as `tailscale serve`'s do: 127.0.0.0/8,
    /// `::1`, or an IPv4 loopback address as IPv6 writes it.
    public static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address):
            return isLoopback(address)
        case .ipv6(let address):
            return address.isLoopback || address.asIPv4.map(isLoopback) == true
        default:
            return false
        }
    }

    /// Network's own `isLoopback` takes only 127.0.0.1, not the rest of 127.0.0.0/8.
    private static func isLoopback(_ address: IPv4Address) -> Bool {
        address.rawValue.first == 127
    }
}
