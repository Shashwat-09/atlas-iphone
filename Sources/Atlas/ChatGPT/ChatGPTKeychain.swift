import Foundation
import Security
import AtlasKit

/// The ChatGPT sign-in (ids and tokens) in this app's Keychain, beside the offline Claude key: readable after the
/// first unlock and never copied to another device. Never print or log what is in here.
enum ChatGPTKeychain {
    enum Found {
        case record(ChatGPTRecord)
        case nothing
        /// The iPhone hasn't been unlocked since it started: ask again later, and don't write over what is there.
        case locked
    }

    private static let service = "atlas.offline-chatgpt"
    private static let account = "sign-in"

    private static func query() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func read() -> Found {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data, let r = ChatGPTRecord.decode(data) { return .record(r) }
        return status == errSecSuccess || status == errSecItemNotFound ? .nothing : .locked
    }

    /// Writes over the kept record in one step, so a new refresh token is never lost in between. False when the
    /// Keychain refused it.
    @discardableResult
    static func save(_ record: ChatGPTRecord) -> Bool {
        guard let data = record.encoded() else { return false }
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query() as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query()
        for (k, v) in values { add[k] = v }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
