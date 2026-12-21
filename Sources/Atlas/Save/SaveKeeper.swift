import Foundation
import UIKit
import ImageIO
import AtlasKit

/// Keeps the newest saves on the phone (their details and a small cover each), so the Save tab looks the same while
/// the laptop is off. Works quietly while the laptop is on: a few at a time, only what is new or changed. What to
/// fetch and what to delete is decided in AtlasKit.SaveShelf. No sign-in and no key is ever written here.
@MainActor
final class SaveKeeper {
    static let shared = SaveKeeper()

    /// The phone looks again this often while Atlas is open (the laptop does not tell the phone about new saves).
    private static let everyNanoseconds: UInt64 = 600_000_000_000
    private static let disk = DispatchQueue(label: "atlas.kept-saves", qos: .utility)

    private var kept: [Int: KeptSave]
    private var task: Task<Void, Never>?
    private var working = false
    /// Grows when everything is cleared, so work that was under way writes nothing more.
    private var epoch = 0

    private init() {
        if let url = SaveKeeper.indexURL, let data = try? Data(contentsOf: url) {
            kept = SaveShelf.decode(data)
        } else {
            kept = [:]
        }
    }

    // MARK: Files

    /// Application Support, not in backups: the laptop has the real ones.
    nonisolated private static let folder: URL? = {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        var dir = base.appendingPathComponent("Atlas", isDirectory: true).appendingPathComponent("Saves", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    nonisolated private static var indexURL: URL? { return folder?.appendingPathComponent("index.json") }
    nonisolated private static func detailURL(_ id: Int) -> URL? { return folder?.appendingPathComponent("\(id).json") }
    nonisolated static func coverURL(_ id: Int) -> URL? { return folder?.appendingPathComponent("\(id).jpg") }

    private static func write(_ data: Data, to url: URL?) {
        guard let url = url else { return }
        disk.async { try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    private static func delete(_ url: URL?) {
        guard let url = url else { return }
        disk.async { try? FileManager.default.removeItem(at: url) }
    }

    private func saveIndex() {
        if let data = SaveShelf.encode(kept) { SaveKeeper.write(data, to: SaveKeeper.indexURL) }
    }

    // MARK: Reading

    /// The kept details of one save, or nil.
    func full(_ id: Int) -> SaveFull? {
        guard kept[id]?.detail.isEmpty == false, let url = SaveKeeper.detailURL(id),
              let data = try? Data(contentsOf: url), let json = JSON.parse(data) else { return nil }
        return SaveFull(json: json)
    }

    /// Details that were just fetched to be shown: keeps the copy on the phone fresh.
    func fresh(_ id: Int, _ json: [String: Any]) {
        guard kept[id]?.detail.isEmpty == false, let data = JSON.encode(json) else { return }
        kept[id]?.detailBytes = data.count
        SaveKeeper.write(data, to: SaveKeeper.detailURL(id))
    }

    // MARK: Keeping up with the laptop

    /// Starts (or starts again) keeping up. Fine to call often: a round that is under way goes on.
    func start(model: AtlasModel) {
        if working || model.account == nil { return }
        task?.cancel()
        let mine = epoch
        task = Task { [weak self, weak model] in
            while !Task.isCancelled {
                guard let self = self, let model = model, model.online, self.epoch == mine else { return }
                await self.round(model: model, epoch: mine)
                try? await Task.sleep(nanoseconds: SaveKeeper.everyNanoseconds)
            }
        }
    }

    private func round(model: AtlasModel, epoch mine: Int) async {
        if working { return }
        working = true
        defer { working = false }
        guard let link = try? model.requireLink(), let account = model.account else { return }

        // The project list, so "Use in a project" works while the laptop is off.
        if let raw = try? await UseInProject.projectsRaw(account: account), epoch == mine {
            model.remember("projects", raw)
        }
        guard let raw = try? await AtlasAPI.saveListRaw(link, limit: 500), raw["items"] is [Any], epoch == mine else { return }
        model.remember("save", raw)
        let items = SaveList(json: raw).items
        let plan = SaveShelf.plan(items: items, kept: kept)

        for id in plan.drop {
            kept[id] = nil
            SaveKeeper.delete(SaveKeeper.detailURL(id))
            SaveKeeper.delete(SaveKeeper.coverURL(id))
        }
        for id in plan.dropCovers {
            kept[id]?.cover = ""
            SaveKeeper.delete(SaveKeeper.coverURL(id))
        }
        if !plan.drop.isEmpty || !plan.dropCovers.isEmpty { saveIndex() }

        var byId: [Int: SaveBrief] = [:]
        for b in items { byId[b.id] = b }

        for ids in SaveKeeper.groups(plan.details) {
            let got = await SaveKeeper.fetchDetails(ids, link: link)
            if epoch != mine { return }
            for (id, data) in got {
                guard let b = byId[id] else { continue }
                kept[id, default: KeptSave()].detail = SaveShelf.detailStamp(b)
                kept[id, default: KeptSave()].detailBytes = data.count
                SaveKeeper.write(data, to: SaveKeeper.detailURL(id))
            }
            if !got.isEmpty { saveIndex() }
            if !model.online { return }
        }
        for ids in SaveKeeper.groups(plan.covers) {
            var requests: [(Int, URLRequest)] = []
            for id in ids {
                if let b = byId[id] { requests.append((id, account.request(b.coverPath))) }
            }
            let got = await SaveKeeper.fetchCovers(requests)
            if epoch != mine { return }
            for (id, data) in got {
                guard let b = byId[id] else { continue }
                kept[id, default: KeptSave()].cover = SaveShelf.coverStamp(b)
                kept[id, default: KeptSave()].coverBytes = data.count
                SaveKeeper.write(data, to: SaveKeeper.coverURL(id))
                CoverLoader.shared.forget(id)
            }
            if !got.isEmpty { saveIndex() }
            if !model.online { return }
        }
    }

    /// Sign-out: nothing of the laptop stays on the phone.
    func clear() {
        epoch += 1
        task?.cancel()
        task = nil
        for id in kept.keys {
            SaveKeeper.delete(SaveKeeper.detailURL(id))
            SaveKeeper.delete(SaveKeeper.coverURL(id))
        }
        kept = [:]
        SaveKeeper.delete(SaveKeeper.indexURL)
        CoverLoader.shared.clear()
    }

    // MARK: Fetching, away from the main thread

    private static func groups(_ ids: [Int]) -> [[Int]] {
        return stride(from: 0, to: ids.count, by: SaveShelf.atOnce).map { start in
            Array(ids[start..<min(start + SaveShelf.atOnce, ids.count)])
        }
    }

    nonisolated private static func fetchDetails(_ ids: [Int], link: PhoneLink) async -> [(Int, Data)] {
        return await withTaskGroup(of: (Int, Data?).self) { group in
            for id in ids {
                group.addTask {
                    guard let json = try? await AtlasAPI.saveGetRaw(link, id: id) else { return (id, nil) }
                    return (id, JSON.encode(json))
                }
            }
            var out: [(Int, Data)] = []
            for await one in group {
                if let data = one.1 { out.append((one.0, data)) }
            }
            return out
        }
    }

    nonisolated private static func fetchCovers(_ requests: [(Int, URLRequest)]) async -> [(Int, Data)] {
        return await withTaskGroup(of: (Int, Data?).self) { group in
            for one in requests {
                let id = one.0
                let request = one.1
                group.addTask {
                    guard let result = try? await URLSession.shared.data(for: request),
                          let http = result.1 as? HTTPURLResponse, http.statusCode == 200 else { return (id, nil) }
                    return (id, smaller(result.0))
                }
            }
            var out: [(Int, Data)] = []
            for await one in group {
                if let data = one.1 { out.append((one.0, data)) }
            }
            return out
        }
    }

    /// The cover as a small JPEG, made without opening the whole picture in memory.
    nonisolated private static func smaller(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: SaveShelf.longSide(width: width, height: height),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
    }
}
