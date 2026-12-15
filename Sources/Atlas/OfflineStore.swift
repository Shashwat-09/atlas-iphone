import Foundation
import AtlasKit
import AtlasUI

/// The file the phone keeps what the laptop last said in (see AtlasKit.OfflineCache). It lives in the App Group
/// folder when the signing grants one, else in Application Support. Writes go to a background queue.
enum OfflineStore {
    private static let queue = DispatchQueue(label: "atlas.offline-cache", qos: .utility)

    static var fileURL: URL? {
        let fm = FileManager.default
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroup)
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let dir = base?.appendingPathComponent("Atlas", isDirectory: true) else { return nil }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("offline-cache.json")
    }

    static func load() -> OfflineCache {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let cache = OfflineCache.decode(data) else { return OfflineCache() }
        return cache
    }

    static func save(_ cache: OfflineCache) {
        guard let data = cache.encoded(), let url = fileURL else { return }
        queue.async { try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    static func clear() {
        guard let url = fileURL else { return }
        queue.async { try? FileManager.default.removeItem(at: url) }
    }
}
