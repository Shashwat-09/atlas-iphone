import Foundation
import Security

/// The Claude API key the laptop hands over for answering while it is off. Kept only in this app's Keychain, readable
/// after the first unlock and never copied to another device. Never print or log what `read()` returns.
enum KeychainStore {
    private static let service = "atlas.offline-claude"
    private static let account = "api-key"

    private static func query() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Replaces the stored key. False when the Keychain refused it.
    @discardableResult
    static func save(_ key: String) -> Bool {
        guard !key.isEmpty, let data = key.data(using: .utf8) else { return false }
        SecItemDelete(query() as CFDictionary)
        var add = query()
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func read() -> String? {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static var hasKey: Bool { read() != nil }

    static func delete() {
        SecItemDelete(query() as CFDictionary)
    }
}
