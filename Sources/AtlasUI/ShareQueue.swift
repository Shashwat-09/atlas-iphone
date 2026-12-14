// ShareQueue.swift
// Saves made from the Share Sheet (or the app) while the laptop could not be reached. They wait here, in the App Group,
// and go to the laptop the next time the app opens or signs in. Nothing secret is stored: only the link or text.

import Foundation
import AtlasKit

public struct ShareQueueItem: Codable, Equatable {
    public var id: String
    public var url: String?
    public var text: String?
    public var note: String?
    /// When it was queued (epoch seconds).
    public var at: Double
    /// How many times the laptop answered with a message instead of saving it.
    public var tries: Int

    public init(id: String = UUID().uuidString, url: String? = nil, text: String? = nil, note: String? = nil,
                at: Double = Date().timeIntervalSince1970, tries: Int = 0) {
        self.id = id
        self.url = url
        self.text = text
        self.note = note
        self.at = at
        self.tries = tries
    }
}

public enum ShareQueue {
    public static let storeKey = "share.queue"
    public static let maxItems = 50
    /// After this many refusals with a message from the laptop, the item is dropped.
    public static let maxTries = 5

    private static let lock = NSLock()
    private static var flushing = false

    // MARK: Reading and writing

    public static func items() -> [ShareQueueItem] {
        lock.lock()
        defer { lock.unlock() }
        return read()
    }

    public static var count: Int { return items().count }

    private static func read() -> [ShareQueueItem] {
        guard let data = SharedStore.data(for: storeKey),
              let list = try? JSONDecoder().decode([ShareQueueItem].self, from: data) else { return [] }
        return list
    }

    private static func write(_ list: [ShareQueueItem]) {
        if list.isEmpty {
            SharedStore.setData(nil, for: storeKey)
        } else if let data = try? JSONEncoder().encode(list) {
            SharedStore.setData(data, for: storeKey)
        }
    }

    /// Queues one save. At most 50 wait; when full, the oldest one makes room. Returns false when there is nothing to save.
    @discardableResult
    public static func add(url: String? = nil, text: String? = nil, note: String? = nil) -> Bool {
        let u = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasUrl = !(u ?? "").isEmpty
        let hasText = !(t ?? "").isEmpty
        if !hasUrl && !hasText { return false }
        lock.lock()
        defer { lock.unlock() }
        var list = read()
        list.append(ShareQueueItem(url: hasUrl ? u : nil, text: hasText ? t : nil, note: note))
        if list.count > maxItems { list.removeFirst(list.count - maxItems) }
        write(list)
        return true
    }

    private static func remove(id: String) {
        lock.lock()
        defer { lock.unlock() }
        write(read().filter { $0.id != id })
    }

    private static func bump(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var list = read()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return false }
        list[i].tries += 1
        let drop = list[i].tries >= maxTries
        if drop { list.remove(at: i) }
        write(list)
        return drop
    }

    private static func beginFlush() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if flushing { return false }
        flushing = true
        return true
    }

    private static func endFlush() {
        lock.lock()
        flushing = false
        lock.unlock()
    }

    // MARK: Sending

    /// Sends the waiting saves in order. Stops at the first one that cannot reach the laptop (or when the session is no
    /// longer accepted). Items the laptop refuses with a 4xx other than 401 are dropped. Returns how many were saved.
    public static func flush(account: LaptopAccount) async -> Int {
        if !beginFlush() { return 0 }
        defer { endFlush() }

        var sent = 0
        for item in items() {
            do {
                try await AtlasAPI.saveAddHTTP(account: account, url: item.url, text: item.text, note: item.note)
                remove(id: item.id)
                sent += 1
            } catch let e as AtlasError {
                switch e {
                case .http(let code):
                    if code == 401 { return sent }
                    if code >= 400 && code < 500 {
                        remove(id: item.id)
                        continue
                    }
                    return sent
                case .laptop:
                    // The laptop answered with its own words (a refusal, or a sign-in problem). Try again later, a few times.
                    _ = bump(id: item.id)
                    continue
                default:
                    return sent
                }
            } catch {
                return sent // no network
            }
        }
        return sent
    }
}
