import Foundation
import Observation
import AtlasKit
import AtlasUI

/// The app's one live picture of the laptop. Screens read `state`, `linkState`, `lastSeen`; they call AtlasAPI with
/// `try model.requireLink()`, and listen to laptop events with `for await e in model.events()`.
@MainActor @Observable
final class AtlasModel {
    private(set) var account: LaptopAccount?
    private(set) var link: PhoneLink?
    private(set) var state = AtlasState()
    private(set) var linkState: LinkState = .offline
    /// When the laptop last answered this phone, also before this launch.
    private(set) var lastSeen: Date?
    /// True once the laptop has answered since this launch (before that, `state` is what was saved).
    private(set) var heard = false
    /// What to say about the laptop: nothing while connected, "connecting", or "off".
    private(set) var notice: LinkNotice = .connecting
    /// What the laptop last said, kept on the phone: shown while the laptop is off.
    private(set) var cache = OfflineCache()

    var signedIn: Bool { account != nil }
    var online: Bool { linkState == .online }

    @ObservationIgnored private var listeners: [UUID: AsyncStream<AtlasEvent>.Continuation] = [:]

    @ObservationIgnored private var watch = LinkWatch()
    @ObservationIgnored private var seen = LastSeen()
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var inBackground = true
    private static let seenKey = "laptop.lastSeen"

    /// The line at the top of the tabs: connecting, or off since when. Nil while connected.
    var noticeLine: String? {
        guard signedIn, notice != .none else { return nil }
        return LinkWords.line(notice, lastSeen: lastSeen)
    }

    init() {
        account = SharedStore.loadAccount()
        if account != nil {
            cache = OfflineStore.load()
            let saved = UserDefaults.standard.double(forKey: AtlasModel.seenKey)
            seen = LastSeen(saved: saved > 0 ? Date(timeIntervalSince1970: saved) : cache.savedAt)
            lastSeen = seen.at
            if let home = cache.data("home") { state = AtlasState.fromSnapshot(home) }
        }
    }

    /// Keeps one piece of what the laptop said (a section name and the laptop's JSON), after a good load.
    func remember(_ section: String, _ data: [String: Any]) {
        guard signedIn else { return }
        cache.set(section, data)
        OfflineStore.save(cache)
    }

    /// The saved piece, or nil.
    func cached(_ section: String) -> [String: Any]? { cache.data(section) }

    /// Starts the /api/ws link with a signed-in account (after sign-in, or at launch when one is saved).
    func start(account: LaptopAccount) {
        link?.stop()
        self.account = account
        SharedStore.saveAccount(account)
        let l = PhoneLink(account: account)
        // Callbacks come on the main queue. A stopped link still delivers its last ".offline" after stop(): ignore
        // anything from a link that is no longer the current one, so ".signedOut" is not overwritten.
        l.onState = { [weak self, weak l] s in
            MainActor.assumeIsolated {
                guard let self, let l, self.link === l else { return }
                self.apply(s)
            }
        }
        l.onEvent = { [weak self, weak l] e in
            MainActor.assumeIsolated {
                guard let self, let l, self.link === l else { return }
                self.receive(e)
            }
        }
        link = l
        watch = LinkWatch()
        updateNotice()
        l.start()
    }

    /// Stops the link. signedOut = true also forgets the session and what Atlas knew.
    func stop(signedOut: Bool = false) {
        link?.stop()
        link = nil
        linkState = signedOut ? .signedOut : .offline
        watch.changed(to: linkState, now: Date())
        if signedOut {
            account = nil
            seen = LastSeen()
            lastSeen = nil
            heard = false
            UserDefaults.standard.removeObject(forKey: AtlasModel.seenKey)
            SaveKeeper.shared.clear()
            ProjectOutbox.shared.clear()
            // By the person, after asking: the talks on the phone go too. By the laptop: unsent ones wait for a word.
            if ShellFlags.signedOutByUser { TalkKeeper.shared.clear() } else { TalkKeeper.shared.laptopLeft() }
            state = AtlasState()
            cache = OfflineCache()
            OfflineStore.clear()
            OfflineAnswers.shared.clearAll()
            SharedStore.clearAccount()
        }
    }

    /// Tell the laptop whether Atlas is on screen (it skips phone pushes while it is).
    func setVisible(_ visible: Bool) {
        link?.setVisible(visible)
        if visible {
            // Opened, or back from the background: a fresh start, so the line says "connecting" and not "off".
            if inBackground {
                watch.opened(now: Date())
                updateNotice()
                if online { SaveKeeper.shared.start(model: self) }
            }
            link?.kick()
        } else if let at = lastSeen {
            UserDefaults.standard.set(at.timeIntervalSince1970, forKey: AtlasModel.seenKey)
        }
        inBackground = !visible
    }

    /// The laptop answered: remembered at once, written to disk at most every 30 seconds.
    private func laptopSpoke() {
        let now = Date()
        let write = seen.heard(now: now)
        lastSeen = now
        if !heard { heard = true }
        if write { UserDefaults.standard.set(now.timeIntervalSince1970, forKey: AtlasModel.seenKey) }
    }

    /// Works out the notice again, now and when its first seconds are over.
    private func updateNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        let now = Date()
        let n = watch.notice(now: now)
        if n != notice {
            notice = n
            // Back online: the hello that follows brings the Live Activity up to date.
            if n != .none { SystemHooks.laptopAway(model: self) }
        }
        if let wait = watch.recheck(now: now) {
            noticeTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((wait + 0.05) * 1_000_000_000))
                if !Task.isCancelled { self?.updateNotice() }
            }
        }
    }

    /// Changes the theme and/or mode at once on this phone, then tells the laptop. Puts the old look back if the
    /// laptop could not be told. Returns true when the laptop took it.
    @discardableResult
    func setLook(theme: String? = nil, mode: String? = nil) async -> Bool {
        let oldTheme = state.lookTheme
        let oldMode = state.lookMode
        if let theme { state.lookTheme = theme }
        if let mode { state.lookMode = mode }
        do {
            let l = try requireLink()
            try await AtlasAPI.lookSet(l, theme: theme, mode: mode)
            shareLook()
            return true
        } catch {
            state.lookTheme = oldTheme
            state.lookMode = oldMode
            return false
        }
    }

    /// The link for AtlasAPI calls, or AtlasError.notConnected.
    func requireLink() throws -> PhoneLink {
        guard let link, linkState == .online else { throw AtlasError.notConnected }
        return link
    }

    /// Every laptop event from now on, until the caller's task ends.
    func events() -> AsyncStream<AtlasEvent> {
        let (stream, continuation) = AsyncStream<AtlasEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
        let id = UUID()
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.listeners[id] = nil }
        }
        return stream
    }

    private func apply(_ s: LinkState) {
        linkState = s
        watch.changed(to: s, now: Date())
        updateNotice()
        if s == .online {
            laptopSpoke()
            Task { await ProjectOutbox.shared.flush(model: self) }
            SaveKeeper.shared.start(model: self)
            Task { await TalkKeeper.shared.hurry() }
            // The laptop is back: fetch the key for offline answers and send what the phone answered meanwhile.
            if let l = link { Task { await OfflineAnswers.shared.laptopBack(l) } }
        }
        if s == .signedOut { stop(signedOut: true) }
    }

    private func receive(_ e: AtlasEvent) {
        laptopSpoke()
        state = state.reducing(e)
        keepHome(e)
        shareLook()
        for c in listeners.values { c.yield(e) }
    }

    /// The Home lists are saved on the first snapshot and after each change to them.
    private func keepHome(_ e: AtlasEvent) {
        if e.type == "hello" {
            cache.set("home", OfflineCache.homeSnapshot(e.payload))
            OfflineStore.save(cache)
        } else if e.type == "notes.state", let saved = cache.data("home") {
            cache.set("home", OfflineCache.home(saved, after: e))
            OfflineStore.save(cache)
        }
    }

    /// The Share extension and widgets draw in the same theme: keep it in the App Group.
    private func shareLook() {
        let d = SharedStore.defaults
        if d.string(forKey: "look.theme") != state.lookTheme { d.set(state.lookTheme, forKey: "look.theme") }
        if d.string(forKey: "look.mode") != state.lookMode { d.set(state.lookMode, forKey: "look.mode") }
    }
}
