// ShareViewController.swift
// "Save to Atlas" in the Share Sheet. No form: one small card says what is happening, the save goes to the laptop,
// and the sheet closes by itself. If the laptop cannot be reached, the save waits in ShareQueue and the app sends it
// the next time it opens.

import UIKit
import SwiftUI
import UniformTypeIdentifiers
import AtlasKit
import AtlasUI

/// What the card shows.
final class ShareCardModel: ObservableObject {
    @Published var message: String = "Saving to Atlas..."
    @Published var eyes: EyesState = .thinking
}

struct ShareCard: View {
    @ObservedObject var model: ShareCardModel
    @Environment(\.look) private var look

    var body: some View {
        ZStack {
            look.palette.ink.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 14) {
                AtlasEyes(state: model.eyes, size: 56)
                    .accessibilityHidden(true)
                Text(model.message)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 300)
            .background(look.palette.surface, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .stroke(look.palette.line, lineWidth: 1)
            )
            .accessibilityElement(children: .combine)
        }
    }
}

/// What was shared, in the order Atlas prefers: a link, then text, otherwise a picture (not supported yet).
private enum Shared {
    case link(String)
    case text(String)
    case picture
    case nothing
}

@objc(ShareViewController)
public final class ShareViewController: UIViewController {
    private let card = ShareCardModel()
    private var started = false

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let theme = ThemeId.from(SharedStore.defaults.string(forKey: "look.theme"))
        let mode = ModeId.from(SharedStore.defaults.string(forKey: "look.mode"))
        let root = ShareCard(model: card).atlasLook(theme: theme, mode: mode)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if started { return }
        started = true
        Task { await self.run() }
    }

    // MARK: The save

    @MainActor
    private func run() async {
        let shared = await readShared()
        switch shared {
        case .picture:
            await finish("Pictures can't be saved yet.", eyes: .resting, haptic: false, after: 1.6)
            return
        case .nothing:
            await finish("There was nothing to save.", eyes: .resting, haptic: false, after: 1.4)
            return
        default:
            break
        }
        guard let account = SharedStore.loadAccount() else {
            await finish("Open Atlas and sign in first.", eyes: .resting, haptic: false, after: 1.8)
            return
        }
        var link: String?
        var text: String?
        if case .link(let u) = shared { link = u }
        if case .text(let t) = shared { text = t }
        do {
            try await AtlasAPI.saveAddHTTP(account: account, url: link, text: text)
            await finish("Saved to Atlas.", eyes: .happy, haptic: true, after: 0.8)
        } catch let e as AtlasError {
            if case .http(let code) = e, code >= 400, code < 500, code != 401 {
                await finish("Your laptop can't save that.", eyes: .resting, haptic: false, after: 1.8)
            } else {
                queueIt(link: link, text: text)
                await finish("Saved. It goes to your laptop when you're back online.", eyes: .off, haptic: false, after: 1.8)
            }
        } catch {
            queueIt(link: link, text: text)
            await finish("Saved. It goes to your laptop when you're back online.", eyes: .off, haptic: false, after: 1.8)
        }
    }

    private func queueIt(link: String?, text: String?) {
        ShareQueue.add(url: link, text: text)
    }

    @MainActor
    private func finish(_ message: String, eyes: EyesState, haptic: Bool, after seconds: Double) async {
        card.message = message
        card.eyes = eyes
        if haptic { Haptics.success() }
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    // MARK: Reading what was shared

    @MainActor
    private func readShared() async -> Shared {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var providers: [NSItemProvider] = []
        for item in items { providers.append(contentsOf: item.attachments ?? []) }

        // 1. a web link
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let value = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) {
                if let u = value as? URL, let s = webString(u) { return .link(s) }
                if let s = value as? String, let u = URL(string: s), let w = webString(u) { return .link(w) }
            }
        }
        // 2. plain text (a link typed as text still counts as a link)
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let value = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil),
               let s = value as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { continue }
                if let u = URL(string: t), let w = webString(u) { return .link(w) }
                return .text(t)
            }
        }
        // 3. text the app put on the item itself
        for item in items {
            if let t = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                return .text(t)
            }
        }
        // 4. a picture
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            return .picture
        }
        return .nothing
    }

    private func webString(_ u: URL) -> String? {
        guard let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return u.absoluteString
    }
}
