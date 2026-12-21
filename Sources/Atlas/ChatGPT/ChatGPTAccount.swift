import Foundation
import Observation
import UIKit
import AtlasKit
import AtlasUI

/// The owner's ChatGPT sign-in as the screens see it. The rules and the tokens are in AtlasKit.ChatGPTSession; this
/// opens OpenAI's page, runs the listener, and shows how it went. Signing in only ever starts from the owner's tap.
@MainActor @Observable
final class ChatGPTAccount {
    static let shared = ChatGPTAccount()

    struct Page: Identifiable {
        let id = UUID()
        let url: URL
    }

    private(set) var standing = ChatGPTStanding()
    /// Signing in or out right now.
    private(set) var busy = false
    /// OpenAI's sign-in page, while it is open.
    var page: Page?
    /// One line about the last thing that happened.
    var status: String?

    @ObservationIgnored let session: ChatGPTSession
    @ObservationIgnored let net: ChatGPTWeb
    @ObservationIgnored private var server: ChatGPTCallbackServer?
    /// False while the Keychain can't be read yet (the iPhone hasn't been unlocked since it started).
    @ObservationIgnored private var readable: Bool

    private init() {
        let web = ChatGPTWeb()
        var record = ChatGPTRecord()
        var ok = true
        switch ChatGPTKeychain.read() {
        case .record(let r): record = r
        case .nothing: break
        case .locked: ok = false
        }
        net = web
        readable = ok
        session = ChatGPTSession(record: record, net: web, check: ChatGPTIdToken.systemCheck, keep: { r in
            ChatGPTKeychain.save(r)
            Task { @MainActor in await ChatGPTAccount.shared.look() }
        })
        standing = ChatGPTStanding(record)
    }

    /// Reads how the session stands.
    private func look() async {
        let now = ChatGPTStanding(await session.record)
        if now != standing { standing = now }
    }

    /// A screen that uses ChatGPT appeared.
    func appear() async {
        guard await canRead() else { return }
        if standing.canAnswer { try? await session.loadModels() }
    }

    private func canRead() async -> Bool {
        if readable { return true }
        switch ChatGPTKeychain.read() {
        case .record(let r):
            readable = true
            await session.adopt(r)
            await look()
        case .nothing:
            readable = true
        case .locked:
            return false
        }
        return true
    }

    // MARK: Signing in

    /// "Continue with ChatGPT". `another`: a different ChatGPT account than last time.
    func signIn(another: Bool = false) {
        if busy { return }
        busy = true
        status = nil
        Task {
            let line = await signInNow(another: another)
            page = nil
            server?.close()
            server = nil
            await look()
            busy = false
            if let l = line { status = l }
        }
    }

    /// Returns what to tell the owner, or nil when there is nothing to say.
    private func signInNow(another: Bool) async -> String? {
        guard await canRead() else { return "Unlock the iPhone and try again." }
        // A quick look at another app (a code in Mail) doesn't stop the listener.
        let hold = BackgroundHold("Atlas ChatGPT sign-in")
        defer { hold.end() }

        let s = ChatGPTCallbackServer()
        server = s
        guard let port = try? await s.start() else { return "The sign-in couldn't start. Try again." }
        let attempt = await session.begin(port: port, another: another)
        guard let url = attempt.authorizeURL else { return ChatGPTSignInError.refused.line }
        page = Page(url: url)
        let outcome = await s.callback(for: attempt)
        let closedByOwner = page == nil
        page = nil
        guard let came = outcome else { return closedByOwner ? nil : "That took too long. Try again." }
        switch came {
        case .failed(let e):
            return e.line
        case .code(let code, clientId: let client):
            do {
                let allowed = try await session.finish(attempt, code: code, clientId: client)
                if allowed {
                    Haptics.success()
                    Task { try? await session.loadModels() }
                }
                return nil
            } catch {
                return (error as? ChatGPTSignInError ?? .unreachable).line
            }
        }
    }

    /// The page's Cancel button: this try is over.
    func cancelSignIn() {
        page = nil
        server?.close()
    }

    /// The sheet is gone, by whatever way: nothing waits for a page that isn't there.
    func pageClosed() {
        if page == nil { server?.close() }
    }

    /// Back from the background while the page is open.
    func backInFront() {
        if page != nil { server?.reopen() }
    }

    // MARK: Afterwards

    func welcomeRead() {
        Task {
            await session.welcomeRead()
            await look()
        }
    }

    func choose(model slug: String) {
        Task {
            await session.choose(model: slug)
            await look()
        }
    }

    /// Opens ChatGPT's own usage page. The limit may be gone after that, so the next question asks again.
    func openUsage() {
        Task { await session.resume() }
        UIApplication.shared.open(ChatGPT.usageURL)
    }

    func signOut() {
        if busy { return }
        busy = true
        status = nil
        Task {
            let told = await session.signOut()
            await look()
            busy = false
            status = told ? "Signed out of ChatGPT."
                : "Signed out here. ChatGPT couldn't be told, so also disconnect Atlas in ChatGPT's settings."
        }
    }

    /// Signing out of Atlas on this iPhone: the tokens go at once, then ChatGPT is told.
    func forget() {
        Task {
            // Never write over a sign-in that couldn't be read yet.
            guard await canRead() else { return }
            _ = await session.signOut(clearFirst: true)
            await look()
        }
    }
}
