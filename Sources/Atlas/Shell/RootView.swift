import SwiftUI
import UIKit
import UserNotifications
import AtlasKit
import AtlasUI

/// The shell: Connect/sign-in until signed in, then the five tabs with the glass tab bar and pushed pages.
struct RootView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase

    @State private var started = false
    @State private var visited: Set<String> = ["home"]
    @State private var clipMessage: String?
    @State private var signedOutNote: String?

    private let tabs: [AtlasTab] = [
        AtlasTab(id: "home", label: "Home", systemImage: "house"),
        AtlasTab(id: "chat", label: "Chat", systemImage: "bubble.left"),
        AtlasTab(id: "save", label: "Save", systemImage: "bookmark"),
        AtlasTab(id: "brain", label: "Brain", systemImage: "brain.head.profile"),
        AtlasTab(id: "laptop", label: "Laptop", systemImage: "laptopcomputer"),
    ]

    var body: some View {
        Group {
            if model.signedIn {
                tabsHost
            } else {
                ConnectView(note: signedOutNote)
            }
        }
        .atlasLook(
            theme: ThemeId.quiet,
            mode: model.signedIn ? ModeId.from(model.state.lookMode) : ModeId.system
        )
        .onChange(of: scenePhase, initial: true) { _, phase in handle(phase) }
        .onChange(of: model.linkState) { _, state in
            if state == .signedOut {
                if ShellFlags.signedOutByUser {
                    ShellFlags.signedOutByUser = false
                } else {
                    signedOutNote = "Signed out on the laptop. Sign in again."
                    SystemHooks.signedOut()
                }
            }
        }
        .onChange(of: model.signedIn) { _, signedIn in
            if signedIn { signedOutNote = nil }
        }
        .onChange(of: router.saveClipPending) { _, _ in saveClipIfNeeded() }
    }

    // MARK: Tabs and pushed pages

    private var pathBinding: Binding<[AtlasRoute]> {
        Binding(get: { router.path }, set: { router.path = $0 })
    }

    private var tabBinding: Binding<String> {
        Binding(get: { router.tab }, set: { router.showTab($0) })
    }

    private var barVisible: Bool {
        return router.path.isEmpty
    }

    private var tabsHost: some View {
        NavigationStack(path: pathBinding) {
            ZStack {
                ForEach(tabs) { tab in
                    if visited.contains(tab.id) {
                        tabContent(tab.id)
                            .opacity(router.tab == tab.id ? 1 : 0)
                            .allowsHitTesting(router.tab == tab.id)
                            .accessibilityHidden(router.tab != tab.id)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let line = model.noticeLine { SavedDataLine(text: line, connecting: model.notice == .connecting) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AtlasRoute.self) { route in destination(route) }
        }
        .overlay(alignment: .bottom) {
            if barVisible {
                GlassTabBar(tabs: tabs, selection: tabBinding)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
        }
        .overlay(alignment: .top) {
            StatusLine(message: $clipMessage)
                .padding(.horizontal, 20)
        }
        .onChange(of: router.tab, initial: true) { _, tab in visited.insert(tab) }
        .task { askForNotifications() }
    }

    @ViewBuilder
    private func tabContent(_ id: String) -> some View {
        switch id {
        case "chat": ChatView()
        case "save": SaveView()
        case "brain": BrainView()
        case "laptop": LaptopView()
        default: HomeView()
        }
    }

    @ViewBuilder
    private func destination(_ route: AtlasRoute) -> some View {
        switch route {
        case .screen(let control): ScreenView(control: control).pushedPage()
        case .settings: SettingsView().pushedPage()
        case .agents: AgentsView().pushedPage()
        case .web(let query): WebPage(query: query).pushedPage()
        case .talks: TalksView().pushedPage()
        case .talkRecorder: TalkRecordView().pushedPage()
        case .talk(let id): TalkView(id: id).pushedPage()
        }
    }

    // MARK: Lifecycle

    private func handle(_ phase: ScenePhase) {
        if !started {
            started = true
            if let account = model.account {
                model.start(account: account)
                SystemHooks.signedIn(model: model)
            }
        }
        switch phase {
        case .active:
            model.setVisible(true)
            SystemHooks.becameActive(model: model)
            saveClipIfNeeded()
        case .background:
            model.setVisible(false)
            SystemHooks.wentToBackground(model: model)
        default:
            break
        }
    }

    private func askForNotifications() {
        let key = "asked.notifications"
        if UserDefaults.standard.bool(forKey: key) { return }
        UserDefaults.standard.set(true, forKey: key)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // MARK: Save what was copied

    private func saveClipIfNeeded() {
        guard router.saveClipPending, scenePhase == .active, model.signedIn else { return }
        router.saveClipPending = false
        let board = UIPasteboard.general
        let raw = board.string ?? board.url?.absoluteString ?? ""
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            clipMessage = "Nothing copied to save."
            return
        }
        let lower = text.lowercased()
        let isLink = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
            && text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        Task {
            do {
                let link = try model.requireLink()
                let added = try await AtlasAPI.saveAdd(link, url: isLink ? text : nil, text: isLink ? nil : text)
                if !added.saved && !added.message.isEmpty {
                    clipMessage = added.message
                } else {
                    clipMessage = "Saved what you copied."
                    Haptics.success()
                }
            } catch {
                if let e = error as? AtlasError, let m = e.errorDescription {
                    clipMessage = m
                } else {
                    clipMessage = "Could not save that. Try again."
                }
            }
        }
    }
}

/// The small line at the top of every tab while the laptop is off or the phone is still connecting.
struct SavedDataLine: View {
    let text: String
    let connecting: Bool
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: connecting ? "laptopcomputer" : "moon.zzz").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(look.caption)
        .foregroundStyle(look.palette.ink2)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.page)
        .accessibilityElement(children: .combine)
    }
}
