import Foundation

/// The App Group the app and its extensions (widgets, Share) really have when they run.
///
/// Each target's Info.plist names the group it was built with ("AtlasAppGroup", e.g. group.com.example.atlas), but the
/// tool that signs the app for your Apple ID may rename it: xtool makes it group.XTL-<id>.com.example.atlas, and
/// Sideloadly or AltStore pick their own names. So the group is read, in this order, from:
///   1. the signing profile inside the app (embedded.mobileprovision), which lists the groups really granted;
///   2. xtool's rename rule, when the running bundle id starts with its XTL- part;
///   3. the Info.plist name as built.
public enum AppGroupName {
    public static let fallback = "group.com.example.atlas"

    /// - Parameters:
    ///   - declared: the AtlasAppGroup value from Info.plist (nil or empty uses the fallback).
    ///   - bundleID: the running bundle's id (Bundle.main.bundleIdentifier).
    ///   - profileGroups: the App Groups in the bundle's signing profile (see `ProvisioningProfile.appGroups`).
    public static func resolve(declared: String?, bundleID: String?, profileGroups: [String] = []) -> String {
        let group = declared.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        let core = innerName(of: group)

        let granted = profileGroups.filter { !$0.isEmpty && !$0.contains("*") }
        if !granted.isEmpty {
            if granted.contains(group) { return group }
            // A renamed group still holds the built name (com.example.atlas); otherwise take the only one there is.
            return granted.first(where: { $0.contains(core) }) ?? granted[0]
        }

        guard let bundleID, bundleID.hasPrefix("XTL-"), let dot = bundleID.firstIndex(of: ".") else {
            return group
        }
        return "group.\(bundleID[..<dot]).\(core)"  // xtool: group.XTL-<id>.<name>
    }

    /// group.XTL-ABC.com.example.atlas and group.com.example.atlas both give com.example.atlas.
    static func innerName(of group: String) -> String {
        var rest = group.hasPrefix("group.") ? String(group.dropFirst("group.".count)) : group
        if rest.hasPrefix("XTL-"), let dot = rest.firstIndex(of: ".") {
            rest = String(rest[rest.index(after: dot)...])
        }
        return rest
    }
}

/// Reads an app's signing profile (embedded.mobileprovision): a signed wrapper around a plain XML plist.
public enum ProvisioningProfile {
    /// The App Groups the profile grants (its Entitlements' com.apple.security.application-groups), or [] when the
    /// data holds no readable profile.
    public static func appGroups(profileData: Data) -> [String] {
        guard let start = profileData.range(of: Data("<?xml".utf8)),
              let end = profileData.range(of: Data("</plist>".utf8), in: start.lowerBound..<profileData.endIndex)
        else { return [] }
        let xml = profileData.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String]
        else { return [] }
        return groups
    }
}
