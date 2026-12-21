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
            showSaved(model: model, query: query)
            return false
        }
        loading = true
        defer { loading = false }
        do {
            let raw = try await AtlasAPI.saveListRaw(link, q: query.isEmpty ? nil : query, limit: 500)
            let list = SaveList(json: raw)
            if query.isEmpty {
                model.remember("save", raw)
                SaveKeeper.shared.start(model: model)
            }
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

    /// The laptop is off: the list as it was last saved. A search looks through that list.
    private func showSaved(model: AtlasModel, query: String) {
        guard let raw = model.cached("save") else {
            failed = !loaded
            return
        }
        let list = SaveList(json: raw)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            items = list.items
            collections = list.collections
            total = list.total
        } else {
            items = list.items.filter {
                $0.title.lowercased().contains(q) || $0.line.lowercased().contains(q)
                    || $0.note.lowercased().contains(q) || $0.tags.contains { $0.lowercased().contains(q) }
            }
        }
        loaded = true
        failed = false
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

    /// The details from the laptop, or the copy kept on the phone when the laptop can't be reached.
    func full(model: AtlasModel, id: Int) async throws -> SaveFull {
        do {
            let link = try model.requireLink()
            let raw = try await AtlasAPI.saveGetRaw(link, id: id)
            guard let full = SaveFull(json: raw) else { throw AtlasError.badReply }
            SaveKeeper.shared.fresh(id, raw)
            return full
        } catch {
            if let kept = SaveKeeper.shared.full(id) { return kept }
            throw error
        }
    }
}
