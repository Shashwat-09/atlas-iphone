import SwiftUI
import Observation
import AtlasKit
import AtlasUI

/// "Use in a project" requests on their way to the laptop. Every request is written to disk before it is sent and
/// leaves only when the laptop confirms it; the rules are in AtlasKit.ProjectQueue. The file holds no sign-in or key.
@MainActor @Observable
final class ProjectOutbox {
    static let shared = ProjectOutbox()

    private(set) var queue = ProjectQueue()
    /// The one being sent right now: it can't be cancelled any more.
    private(set) var sending: String?
    /// What the laptop said about a request that waited and was sent by itself ("Press Enter there to start it").
    /// Kept until the owner has seen it.
    private(set) var note: String?

    @ObservationIgnored private var pass: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// The sheet waits for these answers itself, by request id; "" until the answer is there.
    @ObservationIgnored private var asked: [String: String] = [:]
    private static let noteKey = "project.note"

    private init() {
        note = UserDefaults.standard.string(forKey: ProjectOutbox.noteKey)
        if let url = ProjectOutbox.fileURL, let data = try? Data(contentsOf: url) {
            queue = ProjectQueue.decode(data)
        }
    }

    private static let fileURL: URL? = {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Atlas", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("project-queue.json")
    }()

    /// Written at once, not later: a request must be on disk before it goes out.
    private func write() {
        guard let url = ProjectOutbox.fileURL, let data = queue.encoded() else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Keeps the request and, with the laptop on, sends it now. `.later` means it waits on the phone.
    func send(_ request: ProjectRequest, model: AtlasModel) async -> ProjectSendResult {
        queue.add(request)
        write()
        guard model.online else { return .later }
        asked[request.id] = ""
        // A pass that is under way may pick it up already.
        if let running = pass { await running.value }
        if let left = queue.item(request.id), left.error == nil { await flush(model: model) }
        let words = asked.removeValue(forKey: request.id) ?? ""
        guard let left = queue.item(request.id) else { return .sent(words) }
        if let why = left.error { return .refused(why) }
        return .later
    }

    /// Cancel a waiting one, or take a refused one off the list.
    func remove(_ id: String) {
        guard sending != id else { return }
        queue.remove(id)
        write()
    }

    func noteSeen() { setNote(nil) }

    private func setNote(_ words: String?) {
        note = words
        UserDefaults.standard.set(words, forKey: ProjectOutbox.noteKey)
    }

    /// Sends what waits, and tries again in a minute while the laptop is on but has trouble.
    func flush(model: AtlasModel) async {
        guard let account = model.account else { return }
        await flush(account: account)
        retry?.cancel()
        retry = nil
        if queue.waiting.isEmpty || !model.online { return }
        retry = Task { [weak self, weak model] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self = self, let model = model, model.online else { return }
            self.retry = nil
            await self.flush(model: model)
        }
    }

    /// One pass over the queue. Only one runs at a time.
    func flush(account: LaptopAccount) async {
        if let running = pass {
            await running.value
            return
        }
        if queue.waiting.isEmpty { return }
        let work = Task { await self.sendAll(account) }
        pass = work
        await work.value
        if pass == work { pass = nil }
    }

    private func sendAll(_ account: LaptopAccount) async {
        var tried: Set<String> = []
        while !Task.isCancelled, let next = queue.waiting.first(where: { !tried.contains($0.id) }) {
            tried.insert(next.id)
            sending = next.id
            let result = await UseInProject.send(account: account, next)
            // Signed out meanwhile: the queue is another one now.
            if Task.isCancelled { return }
            sending = nil
            queue.settle(next.id, result)
            write()
            if case .sent(let words) = result {
                if asked[next.id] != nil {
                    asked[next.id] = words
                } else {
                    setNote(ProjectWords.sent(to: next.project, laptopSaid: words))
                }
            }
        }
    }

    func clear() {
        pass?.cancel()
        pass = nil
        retry?.cancel()
        retry = nil
        sending = nil
        asked = [:]
        setNote(nil)
        queue = ProjectQueue()
        if let url = ProjectOutbox.fileURL { try? FileManager.default.removeItem(at: url) }
    }
}

/// The requests that wait for the laptop, each with a way to cancel it. Empty when nothing waits.
struct ProjectQueueLines: View {
    /// Only this save's requests, or every one when nil.
    let saveId: Int?

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    private var items: [ProjectRequest] {
        let all = ProjectOutbox.shared.queue.items
        guard let id = saveId else { return all }
        return all.filter { $0.saveId == id }
    }

    var body: some View {
        if saveId == nil, let note = ProjectOutbox.shared.note {
            line(title: nil, words: note, warn: false, button: "OK", spoken: "OK", off: false) {
                ProjectOutbox.shared.noteSeen()
            }
        }
        ForEach(items) { item in
            line(title: title(item), words: words(item), warn: item.error != nil,
                 button: item.error == nil ? "Cancel" : "Remove",
                 spoken: (item.error == nil ? "Cancel" : "Remove") + " the request for " + item.project,
                 off: ProjectOutbox.shared.sending == item.id) {
                ProjectOutbox.shared.remove(item.id)
            }
        }
    }

    private func line(title: String?, words: String, warn: Bool, button: String, spoken: String, off: Bool,
                      action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let t = title {
                    Text(t)
                        .font(look.body)
                        .foregroundStyle(look.palette.ink)
                        .lineLimit(2)
                }
                Text(words)
                    .font(look.caption)
                    .foregroundStyle(warn ? look.needsYou : look.palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(action: action) {
                Text(button)
                    .font(look.body)
                    .foregroundStyle(look.palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(off)
            .accessibilityLabel(spoken)
        }
    }

    private func title(_ item: ProjectRequest) -> String {
        if saveId == nil && !item.title.isEmpty { return "\(item.title), for \(item.project)" }
        return "For \(item.project)"
    }

    private func words(_ item: ProjectRequest) -> String {
        if let why = item.error { return "Not sent. " + why }
        if ProjectOutbox.shared.sending == item.id { return "Sending" }
        return model.online ? "Not sent yet. Trying again soon." : "Will be sent when your laptop is on."
    }
}
