import Foundation
import Observation
import AtlasKit
import AtlasUI

/// The talks that are still on this phone: written down as they are recorded, sent to the laptop, and forgotten once
/// the laptop has every part and says so. The rules are in AtlasKit (LocalTalk, TalkStore). Never logs anything.
@MainActor @Observable
final class TalkKeeper {
    static let shared = TalkKeeper()

    private(set) var talks: [LocalTalk] = []
    /// Goes up each time the laptop took a talk, so an open list loads again.
    private(set) var arrivals = 0

    @ObservationIgnored private let store: TalkStore?
    @ObservationIgnored private var post: TalkPost?
    /// What is on its way, by talk. Known once iOS has told what was still being sent (`ready`).
    @ObservationIgnored private var flying: [String: Set<TalkJob>] = [:]
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var asleep: (() -> Void)?
    @ObservationIgnored private var eventsOver = false
    @ObservationIgnored private var hurriedAt = Date.distantPast
    /// Signing out: a recording that is stopped by it must not start going out.
    @ObservationIgnored private var leaving = false

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        store = base.map {
            TalkStore(root: $0.appendingPathComponent("Atlas", isDirectory: true).appendingPathComponent("Talks", isDirectory: true))
        }
        talks = store?.load(laptop: TalkKeeper.laptop(), seconds: { TalkTape.length(of: $0) }) ?? []
    }

    /// The laptop a talk made now is for: the one this phone is signed in to, else the last one it was paired with.
    static func laptop() -> String? {
        if let a = SharedStore.loadAccount() { return a.laptopKey }
        return SharedStore.loadPairing().map { LaptopAccount.laptopKey(of: $0.base) }
    }

    func talk(_ id: String) -> LocalTalk? { return talks.first { $0.id == id } }

    /// Talks that would be lost if they were deleted now.
    var unsent: Int { return talks.filter { $0.isUnsent && $0.stage != .recording }.count }

    // MARK: At launch and in front

    /// Once at launch: finds the uploads iOS was still doing and carries on.
    func launch() {
        if !talks.isEmpty { connect() }
    }

    /// Before the first unlock after a restart the files can't be read: they are looked at again when Atlas opens.
    func cameToFront() {
        eventsOver = false
        guard let store, store.unread, !TalkRecorder.shared.isOn else { return }
        talks = store.load(laptop: TalkKeeper.laptop(), seconds: { TalkTape.length(of: $0) })
        if !talks.isEmpty { connect() }
        send()
    }

    /// iOS woke Atlas because uploads ended. `sleep` is called when everything is written down.
    func woken(_ identifier: String, sleep: @escaping () -> Void) {
        guard identifier == TalkPost.identifier else { return sleep() }
        asleep = sleep
        connect()
        // The uploads' news may have come in before this call.
        sleepIfDone()
    }

    // MARK: Recording

    /// A new talk, on disk before the first sound, with the tape that writes it. Nil when it can't be written.
    func begin(_ t: LocalTalk) -> TalkTape? {
        guard let store else { return nil }
        do { try store.save(t) } catch { return nil }
        // Other people's voices don't go into the iCloud backup.
        var root = store.root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        let folder = store.folder(t.id)
        guard let tape = TalkTape(url: { n in TalkStore.partURL(in: folder, n) }, news: TalkRecorder.news()) else {
            store.delete(t.id)
            return nil
        }
        talks.append(t)
        // Ready by the time it is stopped: from the Lock Screen Atlas has only a moment then.
        connect()
        return tape
    }

    func change(_ id: String, _ body: (inout LocalTalk) -> Void) {
        guard let i = talks.firstIndex(where: { $0.id == id }) else { return }
        body(&talks[i])
        try? store?.save(talks[i])
    }

    /// Recorded: from now on it is sent. False when it was too short to keep.
    func finish(_ id: String) -> Bool {
        var keep = false
        change(id) { keep = $0.stop() }
        guard keep else {
            delete(id)
            return false
        }
        send()
        return true
    }

    // MARK: Deleting

    func delete(_ id: String) {
        talks.removeAll { $0.id == id }
        store?.delete(id)
        callOff { $0.talk == id }
        flying[id] = nil
    }

    /// Signed out on this phone, after asking: nothing stays.
    func clear() {
        leaving = true
        defer { leaving = false }
        TalkRecorder.shared.stop()
        TalkRecorder.shared.pageClosed()
        talks = []
        flying = [:]
        store?.deleteAll()
        callOff { _ in true }
    }

    /// The laptop signed this phone out. What it has is forgotten; what was never sent stays and waits for that same
    /// laptop, or until the person deletes it (ConnectView, Talks).
    func laptopLeft() {
        leaving = true
        defer { leaving = false }
        TalkRecorder.shared.stop()
        for t in talks where t.stage == .sent { store?.delete(t.id) }
        talks.removeAll { $0.stage == .sent }
        callOff { _ in true }
    }

    /// The list of the laptop `key` has them now.
    func forget(shownBy laptop: [Talk], key: String?) {
        for id in TalkList.done(talks, laptop: laptop, key: key, now: Date().timeIntervalSince1970) { delete(id) }
    }

    private func callOff(_ which: @escaping @Sendable ((talk: String, job: TalkJob)) -> Bool) {
        post?.session.getAllTasks { tasks in
            for t in tasks {
                if let name = TalkJob.parse(t.taskDescription), which(name) { t.cancel() }
            }
        }
    }

    // MARK: Sending

    private func connect() {
        guard post == nil else { return }
        let p = TalkPost(done: { name, status, body, calledOff in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { TalkKeeper.shared.ended(name, status, body, calledOff) }
            }
        }, idle: {
            DispatchQueue.main.async { MainActor.assumeIsolated { TalkKeeper.shared.allTold() } }
        })
        post = p
        Task {
            let tasks = await p.session.allTasks
            for t in tasks where t.state == .running || t.state == .suspended {
                guard let name = TalkJob.parse(t.taskDescription) else { continue }
                // A talk that can't be read yet (the phone is still locked) is not a deleted one.
                if talk(name.talk) == nil && store?.unread != true {
                    t.cancel()
                } else {
                    flying[name.talk, default: []].insert(name.job)
                }
            }
            ready = true
            send()
            sleepIfDone()
        }
    }

    /// Hands iOS everything that isn't on its way yet and belongs to the laptop this phone is signed in to.
    private func send() {
        guard ready, !leaving, let post, let store, let account = SharedStore.loadAccount() else { return }
        for t in talks {
            for job in t.jobs(for: account.laptopKey, inFlight: flying[t.id] ?? []) {
                var found: URL?
                switch job {
                case .part(let n): if store.hasPart(t.id, n) { found = store.partURL(t.id, n) }
                case .finish: found = try? store.writeFinish(t)
                }
                guard let file = found else {
                    let now = Date().timeIntervalSince1970
                    change(t.id) { $0.settle(job, .refused("A part of it can't be read on this iPhone."), now: now) }
                    break
                }
                flying[t.id, default: []].insert(job)
                post.send(TalkAPI.request(account, talk: t.id, job), file: file, name: job.tag(t.id), wait: t.wait)
            }
        }
    }

    private func ended(_ name: String, _ status: Int, _ body: Data, _ calledOff: Bool) {
        guard let (id, job) = TalkJob.parse(name) else { return }
        flying[id]?.remove(job)
        if !calledOff { settle(id) { $0.settle(job, TalkAnswer.from(job, status: status, body: body), now: $1) } }
        send()
    }

    /// Changes a talk with what the laptop said; its sound goes only when the laptop has all of it.
    private func settle(_ id: String, _ body: (inout LocalTalk, Double) -> Void) {
        guard let before = talk(id)?.stage else { return }
        let now = Date().timeIntervalSince1970
        change(id) { body(&$0, now) }
        guard before != .sent, let t = talk(id), t.stage == .sent else { return }
        store?.deleteSound(t)
        arrivals += 1
    }

    private func allTold() {
        eventsOver = true
        sleepIfDone()
    }

    /// iOS may put Atlas back to sleep: every answer is written down and what comes next is handed over.
    private func sleepIfDone() {
        guard ready, eventsOver, let done = asleep else { return }
        eventsOver = false
        asleep = nil
        done()
    }

    /// The laptop answers again: no more waiting. Asks what it has, and starts what iOS has put off.
    func hurry() async {
        guard let account = SharedStore.loadAccount(), Date().timeIntervalSince(hurriedAt) > 10 else { return }
        // Another laptop isn't even asked about a talk that isn't its own.
        let mine = talks.filter { $0.stage == .waiting && $0.isFor(account.laptopKey) }.map { $0.id }
        if mine.isEmpty { return }
        hurriedAt = Date()
        connect()
        for id in mine {
            change(id) { $0.again() }
            if let s = await TalkAPI.standing(account, talk: id) { settle(id) { $0.settle(s, now: $1) } }
        }
        guard let post else { return }
        // One that has not sent a byte may sit out a long pause of iOS's own: called off, it is made again at once.
        for t in await post.session.allTasks where t.countOfBytesSent == 0 { t.cancel() }
        send()
    }

    /// "Try again" on a talk the laptop refused.
    func again(_ id: String) {
        change(id) { $0.again() }
        connect()
        send()
    }
}
