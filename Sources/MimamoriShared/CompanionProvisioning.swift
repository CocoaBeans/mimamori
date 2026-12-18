import Foundation

/// What the app's provisioning profile says about push, for the Mac to send to its Live Activity:
/// which push service its tokens belong to, and the team it's signed by. A build of your own
/// carries its profile as `embedded.mobileprovision`; one from the App Store has none, and uses
/// the production service.
public enum CompanionProvisioning {
    public static let production = "production"

    /// The plist inside a profile, which is signed data with the plist as plain text in it.
    static func plist(in profile: Data) -> [String: Any]? {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex) else { return nil }
        let xml = profile[start.lowerBound..<end.upperBound]
        return try? PropertyListSerialization.propertyList(from: Data(xml), format: nil) as? [String: Any]
    }

    /// "development" or "production"; production without a profile, or one that doesn't say.
    public static func apsEnvironment(in profile: Data?) -> String {
        guard let profile, let entitlements = plist(in: profile)?["Entitlements"] as? [String: Any],
              let environment = entitlements["aps-environment"] as? String else { return production }
        return environment
    }

    /// The team id the profile names; nil without one.
    public static func teamID(in profile: Data?) -> String? {
        guard let profile, let plist = plist(in: profile) else { return nil }
        return (plist["TeamIdentifier"] as? [String])?.first
    }
}
