import Foundation
import WebKit

/// The laptop's session cookie in the web view's cookie store (shared by the sign-in sheet and the in-app web page).
/// The token only ever goes into this store, the Keychain (SharedStore) and LaptopAccount. It is never printed.
@MainActor
enum SessionCookie {
    static let name = "__Host-buddy"

    /// The session token for `host` among `cookies`, or nil.
    static func token(in cookies: [HTTPCookie], host: String) -> String? {
        for c in cookies where c.name == name {
            var d = c.domain.lowercased()
            while d.hasPrefix(".") { d.removeFirst() }
            if d == host.lowercased() && !c.value.isEmpty { return c.value }
        }
        return nil
    }

    /// Puts the token into the default web store for the laptop's host, the way the laptop sets it (CONTRACT 1):
    /// secure, path /, HttpOnly, SameSite=Strict, host-only (a domain with no leading dot is sent to that host only).
    static func set(token: String, base: URL) async {
        guard let host = base.host else { return }
        let props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: token,
            .domain: host,
            .path: "/",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE",
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteStrict,
            .expires: Date().addingTimeInterval(24 * 3600),
        ]
        guard let cookie = HTTPCookie(properties: props) else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.setCookie(cookie) { cont.resume() }
        }
    }

    /// Removes the session cookie for `host` from the default web store (after sign-out).
    static func clear(host: String) async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let all: [HTTPCookie] = await withCheckedContinuation { (cont: CheckedContinuation<[HTTPCookie], Never>) in
            store.getAllCookies { cont.resume(returning: $0) }
        }
        for c in all where c.name == name {
            var d = c.domain.lowercased()
            while d.hasPrefix(".") { d.removeFirst() }
            if d == host.lowercased() {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    store.delete(c) { cont.resume() }
                }
            }
        }
    }
}

/// Flags the shell reads. `signedOutByUser` is set by Settings so the shell does not show "Signed out on the laptop".
@MainActor
enum ShellFlags {
    static var signedOutByUser = false
}
