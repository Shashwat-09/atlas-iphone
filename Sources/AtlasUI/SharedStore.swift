import Foundation
import Security
import AtlasKit

/// What the app and its extensions (widgets, the Share extension) share through the App Group: the laptop session,
/// the reminder pairing, and small cached data. Secrets live in the Keychain, never in UserDefaults.
/// The group id is the one the signing profile really grants (Sideloadly, AltStore and xtool each rename it their own
/// way), else the "AtlasAppGroup" key in each target's Info.plist (set-id.sh rewrites it): see AppGroupName.
public enum SharedStore {
    public static let appGroup: String = AppGroupName.resolve(
        declared: Bundle.main.object(forInfoDictionaryKey: "AtlasAppGroup") as? String,
        bundleID: Bundle.main.bundleIdentifier,
        profileGroups: embeddedProfileGroups()
    )

    /// Each bundle (the app and every extension) carries its own embedded.mobileprovision when signed for a device.
    private static func embeddedProfileGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return [] }
        return ProvisioningProfile.appGroups(profileData: data)
    }

    public static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    // MARK: The laptop session (the sign-in cookie's value)

    public static func saveAccount(_ account: LaptopAccount) {
        defaults.set(account.base.absoluteString, forKey: "session.base")
        keychainSet("session.token", account.exportToken())
    }

    public static func loadAccount() -> LaptopAccount? {
        guard let s = defaults.string(forKey: "session.base"), let base = URL(string: s),
              let token = keychainGet("session.token"), !token.isEmpty else { return nil }
        return LaptopAccount(base: base, token: token)
    }

    public static func clearAccount() {
        defaults.removeObject(forKey: "session.base")
        keychainDelete("session.token")
    }

    // MARK: The reminder pairing (X-Atlas-Key), kept apart from the session

    public static func savePairing(base: URL, key: String) {
        defaults.set(base.absoluteString, forKey: "pair.base")
        keychainSet("pair.key", key)
    }

    public static func loadPairing() -> (base: URL, key: String)? {
        guard let s = defaults.string(forKey: "pair.base"), let base = URL(string: s),
              let key = keychainGet("pair.key"), !key.isEmpty else { return nil }
        return (base, key)
    }

    public static func clearPairing() {
        defaults.removeObject(forKey: "pair.base")
        keychainDelete("pair.key")
    }

    // MARK: Small shared data (widget cache, the Share extension's offline queue)

    public static func setData(_ data: Data?, for key: String) {
        if let data { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    public static func data(for key: String) -> Data? { defaults.data(forKey: key) }

    // MARK: Keychain

    private static func query(_ name: String, group: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "atlas",
            kSecAttrAccount as String: name,
        ]
        if group { q[kSecAttrAccessGroup as String] = appGroup }
        return q
    }

    private static func keychainSet(_ name: String, _ value: String) {
        let data = Data(value.utf8)
        for group in [true, false] {
            SecItemDelete(query(name, group: group) as CFDictionary)
            var add = query(name, group: group)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(add as CFDictionary, nil)
            // errSecMissingEntitlement: this signing has no App Group, so keep it for the app alone.
            if status == errSecSuccess || status != errSecMissingEntitlement { return }
        }
    }

    private static func keychainGet(_ name: String) -> String? {
        for group in [true, false] {
            var q = query(name, group: group)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: AnyObject?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data {
                return String(data: data, encoding: .utf8)
            }
        }
        return nil
    }

    private static func keychainDelete(_ name: String) {
        SecItemDelete(query(name, group: true) as CFDictionary)
        SecItemDelete(query(name, group: false) as CFDictionary)
    }
}
