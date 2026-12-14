import Foundation
import Observation

/// Pages pushed over the tabs.
enum AtlasRoute: Hashable {
    case screen(control: Bool)    // the laptop's screen, full screen
    case settings
    case agents                   // the Agents page
    case web(String)              // the laptop's phone page at /?tab=<query>
}

/// Where the app is. Screens call these methods; the shell (RootView) draws from `tab` and `path`.
/// Route strings are the same as Android's: home, chat, chat.listen, save, brain, laptop, save.clip, screen,
/// screen.control, settings, agents, web:<query>. URL form: atlasapp://open?route=<route>&conv=<id>
@MainActor @Observable
final class AppRouter {
    /// "home", "chat", "save", "brain" or "laptop".
    var tab: String = "home"
    var path: [AtlasRoute] = []
    /// Read by ChatView: the conversation to open and whether to start listening. ChatView clears them once used.
    var chatConv: String?
    var chatListen = false
    /// Set by the save.clip route; the shell saves the pasteboard and clears it.
    var saveClipPending = false

    func showTab(_ id: String) {
        tab = id
        path = []
    }

    func openSave() { showTab("save") }

    func openWeb(_ query: String) { path.append(.web(query)) }

    func openChat(conv: String? = nil, listen: Bool = false) {
        path = []
        tab = "chat"
        chatConv = conv
        chatListen = listen
    }

    func openScreen(control: Bool = false) { path.append(.screen(control: control)) }

    func openSettings() { path.append(.settings) }

    func openAgents() {
        if path.last != .agents { path.append(.agents) }
    }

    func back() {
        if !path.isEmpty { path.removeLast() } else if tab != "home" { tab = "home" }
    }

    /// Opens a route string (see above).
    func open(route: String, conv: String? = nil) {
        switch route {
        case "home", "save", "brain", "laptop": showTab(route)
        case "chat": openChat(conv: conv)
        case "chat.listen": openChat(conv: conv, listen: true)
        case "save": openSave()
        case "save.clip": openSave(); saveClipPending = true
        case "screen": showTab("laptop"); openScreen()
        case "screen.control": showTab("laptop"); openScreen(control: true)
        case "settings": openSettings()
        case "agents": openAgents()
        default:
            if route.hasPrefix("web:") { openWeb(String(route.dropFirst(4))) } else { showTab("home") }
        }
    }

    /// atlasapp://open?route=chat.listen&conv=c1
    func handle(url: URL) {
        guard url.scheme == "atlasapp",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        let route = items.first { $0.name == "route" }?.value ?? "home"
        let conv = items.first { $0.name == "conv" }?.value
        open(route: route, conv: conv)
    }

    /// The URL that opens `route` (for widgets, the control, notifications).
    nonisolated static func url(route: String, conv: String? = nil) -> URL {
        var c = URLComponents()
        c.scheme = "atlasapp"
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "route", value: route)] + (conv.map { [URLQueryItem(name: "conv", value: $0)] } ?? [])
        return c.url!
    }
}
