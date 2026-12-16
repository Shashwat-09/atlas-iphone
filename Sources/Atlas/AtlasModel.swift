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
    private(set) var lastSeen: Date?
    /// What the laptop last said, kept on the phone: shown while the laptop is off.
    private(set) var cache = OfflineCache()

    var signedIn: Bool { account != nil }
    var online: Bool { linkState == .online }

    @ObservationIgnored private var listeners: [UUID: AsyncStream<AtlasEvent>.Continuation] = [:]

    /// True while signed in and the laptop cannot be reached: the tabs show what was saved.
    var showingSaved: Bool { signedIn && linkState == .offline }

    /// "Laptop is off — showing what was saved at 3:42 PM".
    var savedLine: String { OfflineCache.savedLine(savedAt: cache.savedAt ?? lastSeen) }

    init() {
        account = SharedStore.loadAccount()
        if account != nil {
            cache = OfflineStore.load()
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
        l.start()
    }

    /// Stops the link. signedOut = true also forgets the session and what Atlas knew.
    func stop(signedOut: Bool = false) {
        link?.stop()
        link = nil
        linkState = signedOut ? .signedOut : .offline
        if signedOut {
            account = nil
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
        if visible { link?.kick() }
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
        if s == .online {
            lastSeen = Date()
            // The laptop is back: fetch the key for offline answers and send what the phone answered meanwhile.
            if let l = link { Task { await OfflineAnswers.shared.laptopBack(l) } }
        }
        if s == .signedOut { stop(signedOut: true) }
    }

    private func receive(_ e: AtlasEvent) {
        lastSeen = Date()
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
