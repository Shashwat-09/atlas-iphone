import Foundation
import Observation
import AtlasKit

/// What the Save page knows: the list from the laptop, kept while the page is open.
@MainActor @Observable
final class SaveStore {
    private(set) var items: [SaveBrief] = []
    private(set) var collections: [SaveCollection] = []
    private(set) var total = 0
    private(set) var loaded = false
    private(set) var failed = false
    private(set) var loading = false

    /// Loads the list (one call, up to 500). Returns true when the library grew since the last full load, so the page
    /// can say "Saved to Atlas." with a success tap.
    @discardableResult
    func load(model: AtlasModel, query: String) async -> Bool {
        let link: PhoneLink
        do {
            link = try model.requireLink()
        } catch {
            failed = !loaded
            return false
        }
        loading = true
        defer { loading = false }
        do {
            let list = try await AtlasAPI.saveList(link, q: query.isEmpty ? nil : query, limit: 500)
            let grew = loaded && query.isEmpty && list.total > total
            items = list.items
            collections = list.collections
            if query.isEmpty { total = list.total }
            loaded = true
            failed = false
            return grew
        } catch {
            if !loaded { failed = true }
            return false
        }
    }

    func brief(_ id: Int) -> SaveBrief? {
        return items.first { $0.id == id }
    }

    func isDone(_ b: SaveBrief) -> Bool {
        let current = brief(b.id) ?? b
        return current.state == "done"
    }

    /// Done / not done. Throws the laptop's words.
    func setDone(model: AtlasModel, id: Int, done: Bool) async throws {
        let link = try model.requireLink()
        try await AtlasAPI.saveState(link, id: id, done: done)
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].state = done ? "done" : ""
        }
    }

    func move(model: AtlasModel, id: Int, to collection: String) async throws {
        let link = try model.requireLink()
        try await AtlasAPI.saveMove(link, id: id, collection: collection)
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].collection = collection
        }
    }

    func full(model: AtlasModel, id: Int) async throws -> SaveFull {
        let link = try model.requireLink()
        return try await AtlasAPI.saveGet(link, id: id)
    }
}
