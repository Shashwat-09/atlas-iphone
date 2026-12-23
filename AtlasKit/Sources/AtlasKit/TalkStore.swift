import Foundation

/// The talks on this phone as files: one folder each, with talk.json and part-0000.m4a, part-0001.m4a ...
/// Everything is written as it happens, so a phone that dies loses only the part that was open. Never logs anything.
public final class TalkStore {
    public let root: URL
    /// The last `load` met a talk it could not read: after a restart the files stay locked until the phone was
    /// unlocked once. Such a talk is left as it is; load again later.
    public private(set) var unread = false
    private let fm = FileManager.default

    public init(root: URL) { self.root = root }

    public func folder(_ id: String) -> URL { return root.appendingPathComponent(id, isDirectory: true) }

    public func partURL(_ id: String, _ n: Int) -> URL { return TalkStore.partURL(in: folder(id), n) }

    public static func partURL(in folder: URL, _ n: Int) -> URL {
        let s = String(n)
        return folder.appendingPathComponent("part-" + String(repeating: "0", count: max(0, 4 - s.count)) + s + ".m4a")
    }

    public func finishURL(_ id: String) -> URL { return folder(id).appendingPathComponent("finish.json") }

    private func infoURL(_ id: String) -> URL { return folder(id).appendingPathComponent("talk.json") }

    /// Readable once the phone was unlocked after a restart: a locked phone goes on recording and sending.
    private static var writing: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        return [.atomic]
        #endif
    }

    private static var folderAttributes: [FileAttributeKey: Any]? {
        #if os(iOS)
        return [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        return nil
        #endif
    }

    public func save(_ t: LocalTalk) throws {
        try fm.createDirectory(at: folder(t.id), withIntermediateDirectories: true, attributes: TalkStore.folderAttributes)
        try JSONEncoder().encode(t).write(to: infoURL(t.id), options: TalkStore.writing)
    }

    /// The body of the finish, as the file a background upload needs.
    public func writeFinish(_ t: LocalTalk) throws -> URL {
        guard let data = JSON.encode(t.finishBody) else { throw AtlasError.badReply }
        try data.write(to: finishURL(t.id), options: TalkStore.writing)
        return finishURL(t.id)
    }

    public func hasPart(_ id: String, _ n: Int) -> Bool { return fm.fileExists(atPath: partURL(id, n).path) }

    /// Only for a talk the laptop has: what is left is the line in the list.
    public func deleteSound(_ t: LocalTalk) {
        guard t.stage == .sent else { return }
        for f in files(t.id) where f.pathExtension == "m4a" { try? fm.removeItem(at: f) }
        try? fm.removeItem(at: finishURL(t.id))
    }

    public func delete(_ id: String) { try? fm.removeItem(at: folder(id)) }

    public func deleteAll() { try? fm.removeItem(at: root) }

    private func files(_ id: String) -> [URL] {
        return (try? fm.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)) ?? []
    }

    /// Every talk on the phone, put right after a crash: a recording that was cut off becomes one to send, with every
    /// part that can be played. `seconds` gives a sound file's length, or nil when it can't be read. `laptop`: the one
    /// this phone was last paired with, for a talk whose own description is gone.
    public func load(laptop: String?, seconds: (URL) -> Double?) -> [LocalTalk] {
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var out: [LocalTalk] = []
        unread = false
        for dir in dirs {
            let id = dir.lastPathComponent
            var t: LocalTalk
            let info = try? Data(contentsOf: infoURL(id))
            if info == nil && fm.fileExists(atPath: infoURL(id).path) {
                unread = true
                continue
            }
            if let d = info, let read = try? JSONDecoder().decode(LocalTalk.self, from: d), read.id == id {
                t = read
            } else {
                // Its description is gone: the parts still say what was recorded.
                guard hasPart(id, 0) else {
                    delete(id)
                    continue
                }
                guard seconds(partURL(id, 0)) != nil else {
                    unread = true
                    continue
                }
                let made = (try? fm.attributesOfItem(atPath: partURL(id, 0).path))?[.modificationDate] as? Date
                t = LocalTalk(id: id, startedAt: (made ?? Date()).timeIntervalSince1970, laptop: laptop)
            }
            if t.stage == .recording {
                while hasPart(id, t.parts.count) {
                    let n = t.parts.count
                    guard let s = seconds(partURL(id, n)), s > 0 else {
                        try? fm.removeItem(at: partURL(id, n))
                        break
                    }
                    t.add(part: n, seconds: s)
                }
                t.cutShort = true
                guard t.stop() else {
                    delete(id)
                    continue
                }
                try? save(t)
            }
            if t.stage == .sent { deleteSound(t) }
            out.append(t)
        }
        return out.sorted { $0.startedAt < $1.startedAt }
    }
}
