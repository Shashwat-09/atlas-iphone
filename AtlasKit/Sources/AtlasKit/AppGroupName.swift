import Foundation

/// The App Group the app and its extensions (widgets, Share) really have when they run.
///
/// Each target's Info.plist names the group it was built with ("AtlasAppGroup", e.g. group.com.example.atlas).
/// When xtool signs with an Apple ID it renames every id: the app becomes XTL-<id>.com.example.atlas and the group
/// group.XTL-<id>.com.example.atlas, but the Info.plist keeps the build-time name. So when the running bundle id
/// starts with xtool's XTL- part, the same part goes into the group name, the way xtool itself does it.
public enum AppGroupName {
    public static let fallback = "group.com.example.atlas"

    /// - Parameters:
    ///   - declared: the AtlasAppGroup value from Info.plist (nil or empty uses the fallback).
    ///   - bundleID: the running bundle's id (Bundle.main.bundleIdentifier).
    public static func resolve(declared: String?, bundleID: String?) -> String {
        let group = declared.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        guard let bundleID, bundleID.hasPrefix("XTL-"), let dot = bundleID.firstIndex(of: ".") else {
            return group
        }
        let signer = bundleID[..<dot]  // XTL-<id>
        var rest = group.hasPrefix("group.") ? String(group.dropFirst("group.".count)) : group
        // Already renamed (a build that was given the signed name): keep the inner name and use this signer's part.
        if rest.hasPrefix("XTL-"), let restDot = rest.firstIndex(of: ".") {
            rest = String(rest[rest.index(after: restDot)...])
        }
        return "group.\(signer).\(rest)"
    }
}
