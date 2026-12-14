import SwiftUI
import UIKit
import WebKit
import AtlasUI

/// The laptop's own sign-in page in a web view. It watches the web store and reports the session cookie's value
/// (after each navigation and every second, because the page signs in without navigating).
struct SignInWebView: UIViewRepresentable {
    let url: URL
    let host: String
    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(host: host, onToken: onToken)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        context.coordinator.web = web
        context.coordinator.startPolling()
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onToken = onToken
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
        uiView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let host: String
        var onToken: (String) -> Void
        weak var web: WKWebView?
        private var timer: Timer?

        init(host: String, onToken: @escaping (String) -> Void) {
            self.host = host
            self.onToken = onToken
        }

        func startPolling() {
            timer?.invalidate()
            // A scheduled timer fires on the main run loop; its block is @Sendable, so step back onto the main actor.
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.readCookies() }
            }
        }

        func stopPolling() {
            timer?.invalidate()
            timer = nil
        }

        func readCookies() {
            guard let web = web else { return }
            web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                Task { @MainActor in
                    guard let self = self else { return }
                    if let token = SessionCookie.token(in: cookies, host: self.host) { self.onToken(token) }
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            readCookies()
        }
    }
}

/// The sheet around the sign-in page: a close button and the page.
struct SignInSheet: View {
    @Environment(\.look) private var look
    let base: URL
    let onToken: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sign in to Atlas")
                    .font(look.heading)
                    .foregroundStyle(look.palette.ink)
                Spacer()
                Button("Close", action: onClose)
                    .font(look.body)
                    .foregroundStyle(look.palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            SignInWebView(url: URL(string: base.absoluteString + "/") ?? base, host: base.host ?? "", onToken: onToken)
                .ignoresSafeArea(edges: .bottom)
        }
        .background(look.palette.page.ignoresSafeArea())
    }
}
