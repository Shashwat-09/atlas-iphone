import SwiftUI
import UIKit

/// Keeps the edge swipe-back working on pushed pages that hide the navigation bar.
struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ uiViewController: Holder, context: Context) {}

    final class Holder: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            enable()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            enable()
        }
        private func enable() {
            guard let nav = navigationController else { return }
            SwipeBackDelegate.shared.nav = nav
            nav.interactivePopGestureRecognizer?.delegate = SwipeBackDelegate.shared
            nav.interactivePopGestureRecognizer?.isEnabled = true
        }
    }
}

@MainActor
final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()
    weak var nav: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        return (nav?.viewControllers.count ?? 0) > 1
    }
}

extension View {
    /// For a pushed page: no navigation bar, swipe-back still works.
    func pushedPage() -> some View {
        self
            .toolbar(.hidden, for: .navigationBar)
            .background(SwipeBackEnabler())
    }
}
