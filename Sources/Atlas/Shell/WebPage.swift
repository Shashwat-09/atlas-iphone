import SwiftUI
import UIKit
import WebKit
import AtlasKit
import AtlasUI

/// The laptop's phone page at /?tab=<query> in a WKWebView with the session cookie.
struct WebPage: View {
    let query: String
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Atlas Web") { router.back() }
            if let account = model.account, let url = PairInput.webURL(base: account.base, query: query) {
                LaptopWebView(url: url, base: account.base, token: account.exportToken())
            } else {
                Spacer()
                EmptyState("Sign in to Atlas to see this page.", eyes: .off)
                Spacer()
            }
        }
        .background(look.palette.page.ignoresSafeArea())
        .foregroundStyle(look.palette.ink)
    }
}

/// A back button and a title above a pushed page.
struct PageHeader: View {
    @Environment(\.look) private var look
    let title: String
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Back")
                }
                .font(look.body)
                .foregroundStyle(look.palette.accent)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("Back")
            Spacer()
            Text(title)
                .font(look.heading)
                .foregroundStyle(look.palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Color.clear.frame(width: 60, height: 44)
        }
        .padding(.horizontal, 16)
    }
}

/// The web view itself: cookie first, then the page; pull to reload; other hosts open in Safari.
struct LaptopWebView: UIViewRepresentable {
    let url: URL
    let base: URL
    let token: String

    func makeCoordinator() -> Coordinator {
        Coordinator(host: base.host ?? "")
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.reload(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh
        context.coordinator.web = web
        let start = url
        let b = base
        let t = token
        Task { @MainActor in
            await SessionCookie.set(token: t, base: b)
            web.load(URLRequest(url: start))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let host: String
        weak var web: WKWebView?

        init(host: String) {
            self.host = host
        }

        @objc func reload(_ sender: UIRefreshControl) {
            web?.reload()
        }

        private func isOurs(_ url: URL?) -> Bool {
            guard let h = url?.host?.lowercased() else { return true }
            return h == host.lowercased()
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            if let url = url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
               !isOurs(url), navigationAction.targetFrame?.isMainFrame ?? true {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        // Links that ask for a new window: other hosts go to Safari, ours load here.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                if isOurs(url) { webView.load(URLRequest(url: url)) } else { UIApplication.shared.open(url) }
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.scrollView.refreshControl?.endRefreshing()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
        }
    }
}
