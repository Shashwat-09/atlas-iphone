// AtlasIntents.swift
// App Intents: Siri, Shortcuts, Spotlight, the Action button, the Talk to Atlas control and the widgets' tick boxes.
// They live here so the app and the widget extension both see them. Every one has a time limit and answers with a
// plain sentence when there is no session, no pairing or no laptop. Nothing here ever throws to the system.

import Foundation
import SwiftUI
import AppIntents
import AtlasKit

// MARK: - Helpers

/// Opens exactly one of two outcomes: the work finished, or the time ran out.
final class DeadlineGate: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if taken { return false }
        taken = true
        return true
    }
}

enum Deadline {
    /// Runs `op`; gives nil if it has not finished after `seconds`. The work is cancelled on timeout.
    static func run<T>(_ seconds: Double, _ op: @escaping () async -> T?) async -> T? {
        let gate = DeadlineGate()
        return await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            let work = Task {
                let v = await op()
                if gate.claim() { cont.resume(returning: v) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if gate.claim() {
                    work.cancel()
                    cont.resume(returning: nil)
                }
            }
        }
    }
}

/// A short-lived /api/ws link for one request, with the saved session. Nil when there is no session or no answer.
/// `onEvent` is set before the link starts (PhoneLink reads it on the main queue once it runs).
enum QuickLink {
    static func run<T>(seconds: Double, onEvent: ((AtlasEvent) -> Void)?,
                       _ body: @escaping (PhoneLink) async -> T?) async -> T? {
        guard let account = SharedStore.loadAccount() else { return nil }
        let link = PhoneLink(account: account)
        link.onEvent = onEvent
        link.start()
        let result: T? = await Deadline.run(seconds) { () async -> T? in
            let ok = await QuickLink.waitOnline(link, limit: 8)
            if !ok { return nil }
            return await body(link)
        }
        link.stop()
        return result
    }

    static func waitOnline(_ link: PhoneLink, limit: Double) async -> Bool {
        let end = Date().addingTimeInterval(limit)
        while Date() < end && !Task.isCancelled {
            if link.linkState == .online { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return link.linkState == .online
    }
}

/// Collects the events of one chat answer. Events can arrive before chat.send has answered, so they wait in a buffer.
final class AnswerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var live = ChatLive()
    private var aimed = false
    private var buffer: [AtlasEvent] = []

    func feed(_ e: AtlasEvent) {
        lock.lock()
        defer { lock.unlock() }
        if aimed { live = live.applying(e) } else { buffer.append(e) }
    }

    func aim(conv: String?, rid: Int?) {
        lock.lock()
        defer { lock.unlock() }
        live = ChatLive(conv: conv, rid: rid)
        aimed = true
        for e in buffer { live = live.applying(e) }
        buffer = []
    }

    var snapshot: ChatLive {
        lock.lock()
        defer { lock.unlock() }
        return live
    }
}

/// A route the app should open when it comes to the front (set by TalkToAtlasIntent).
public enum PendingRoute {
    private static let routeKey = "pending.route"
    private static let atKey = "pending.route.at"

    public static func set(_ route: String) {
        SharedStore.defaults.set(route, forKey: routeKey)
        SharedStore.defaults.set(Date().timeIntervalSince1970, forKey: atKey)
    }

    /// The route, once. Anything older than `maxAge` seconds is dropped.
    public static func take(maxAge: TimeInterval = 60) -> String? {
        let d = SharedStore.defaults
        let route = d.string(forKey: routeKey)
        let at = d.double(forKey: atKey)
        d.removeObject(forKey: routeKey)
        d.removeObject(forKey: atKey)
        guard let r = route, !r.isEmpty else { return nil }
        if Date().timeIntervalSince1970 - at > maxAge { return nil }
        return r
    }
}

private enum Words {
    static let signIn = "Open Atlas and connect your laptop first."
    static let offline = "I can't reach your laptop right now. Try again in a moment."
}

// MARK: - Talk to Atlas (Control Center, Lock Screen, Action button, Siri)

/// Opens Atlas and starts listening. Approach: openAppWhenRun = true plus a pending route in the App Group that the
/// app reads when it becomes active (LiveSystem.becameActive opens atlasapp://open?route=chat.listen).
public struct TalkToAtlasIntent: AppIntent {
    public static let title: LocalizedStringResource = "Talk to Atlas"
    public static let description = IntentDescription("Opens Atlas and starts listening.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    public func perform() async throws -> some IntentResult {
        PendingRoute.set("chat.listen")
        return .result()
    }
}

// MARK: - Tick a to-do (the widget's boxes)

public struct TickTodoIntent: AppIntent {
    public static let title: LocalizedStringResource = "Tick a to-do"
    public static var isDiscoverable: Bool = false

    @Parameter(title: "To-do")
    public var id: Int

    public init() {}

    public init(id: Int) {
        self.id = id
    }

    public func perform() async throws -> some IntentResult {
        let todoId = id
        var ok = false
        if let p = SharedStore.loadPairing() {
            let nowMs = Int(Date().timeIntervalSince1970 * 1000)
            let done: Bool? = await Deadline.run(20) { () async -> Bool? in
                do {
                    let change = ReminderChange(id: todoId, action: ReminderChange.done, atMs: nowMs)
                    try await PairingAPI(base: p.base).todo(key: p.key, change: change, nowMs: nowMs)
                    return true
                } catch {
                    return nil
                }
            }
            ok = (done == true)
        }
        if !ok {
            let done: Bool? = await QuickLink.run(seconds: 20, onEvent: nil) { (link: PhoneLink) async -> Bool? in
                do {
                    try await AtlasAPI.todoSet(link, id: todoId, done: true)
                    return true
                } catch {
                    return nil
                }
            }
            ok = (done == true)
        }
        if ok, var data = WidgetData.load() {
            if data.todos.contains(where: { $0.id == todoId }) {
                data.todos.removeAll { $0.id == todoId }
                data.todosLeft = max(0, data.todosLeft - 1)
                data.todosDoneToday += 1
                data.updated = Date()
                data.save()
            }
            WidgetData.reloadWidgets()
        }
        return .result()
    }
}

// MARK: - Add a to-do

public struct AddTodoIntent: AppIntent {
    public static let title: LocalizedStringResource = "Add a To-Do"
    public static let description = IntentDescription("Adds a to-do to Atlas.")

    @Parameter(title: "To-do", requestValueDialog: IntentDialog("What should I add?"))
    public var text: String

    public init() {}

    public init(text: String) {
        self.text = text
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let what = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if what.isEmpty { return .result(dialog: IntentDialog(stringLiteral: "There was nothing to add.")) }
        if SharedStore.loadAccount() == nil { return .result(dialog: IntentDialog(stringLiteral: Words.signIn)) }
        let added: Bool? = await QuickLink.run(seconds: 20, onEvent: nil) { (link: PhoneLink) async -> Bool? in
            do {
                _ = try await AtlasAPI.todoAdd(link, text: what)
                return true
            } catch {
                return nil
            }
        }
        if added == true {
            WidgetData.reloadWidgets()
            return .result(dialog: IntentDialog(stringLiteral: "Added to your to-dos."))
        }
        return .result(dialog: IntentDialog(stringLiteral: Words.offline))
    }
}

// MARK: - Save to Atlas

public struct SaveToAtlasIntent: AppIntent {
    public static let title: LocalizedStringResource = "Save to Atlas"
    public static let description = IntentDescription("Saves a link or some text in Atlas.")

    @Parameter(title: "Link or text", requestValueDialog: IntentDialog("What do you want to save?"))
    public var content: String

    public init() {}

    public init(content: String) {
        self.content = content
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let what = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if what.isEmpty { return .result(dialog: IntentDialog(stringLiteral: "There was nothing to save.")) }
        guard let account = SharedStore.loadAccount() else {
            return .result(dialog: IntentDialog(stringLiteral: Words.signIn))
        }
        let lower = what.lowercased()
        let isLink = (lower.hasPrefix("http://") || lower.hasPrefix("https://")) && !what.contains(" ")
        let saved: Bool? = await Deadline.run(20) { () async -> Bool? in
            do {
                if isLink {
                    try await AtlasAPI.saveAddHTTP(account: account, url: what)
                } else {
                    try await AtlasAPI.saveAddHTTP(account: account, text: what)
                }
                return true
            } catch {
                return nil
            }
        }
        if saved == true { return .result(dialog: IntentDialog(stringLiteral: "Saved to Atlas.")) }
        return .result(dialog: IntentDialog(stringLiteral: Words.offline))
    }
}

// MARK: - Ask Atlas

/// The small card Siri shows under the spoken answer.
struct AskAnswerSnippet: View {
    let answer: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AtlasEyes(state: .resting, size: 16)
            Text(answer)
                .font(.body)
                .lineLimit(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
    }
}

public struct AskAtlasIntent: AppIntent {
    public static let title: LocalizedStringResource = "Ask Atlas"
    public static let description = IntentDescription("Asks Atlas a question and reads out the answer.")

    @Parameter(title: "Question", requestValueDialog: IntentDialog("What do you want to ask Atlas?"))
    public var question: String

    public init() {}

    public init(question: String) {
        self.question = question
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let ask = question.trimmingCharacters(in: .whitespacesAndNewlines)
        var reply = Words.offline
        if ask.isEmpty {
            reply = "I didn't hear a question."
        } else if SharedStore.loadAccount() == nil {
            reply = Words.signIn
        } else {
            let box = AnswerBox()
            let got: String? = await QuickLink.run(seconds: 25, onEvent: { e in box.feed(e) }) {
                (link: PhoneLink) async -> String? in
                do {
                    let sent = try await AtlasAPI.chatSend(link, text: ask)
                    box.aim(conv: sent.conv.isEmpty ? nil : sent.conv, rid: sent.rid == 0 ? nil : sent.rid)
                } catch {
                    return nil
                }
                while !Task.isCancelled {
                    let s = box.snapshot
                    if s.done { return s.text }
                    if s.stopped { return nil }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                return nil
            }
            if let g = got, !g.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                reply = g.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let spoken = AskAtlasIntent.shorten(reply)
        return .result(dialog: IntentDialog(stringLiteral: spoken), view: AskAnswerSnippet(answer: reply))
    }

    /// Siri reads the dialog out loud: keep it to about 300 characters, ending at a sentence if it can.
    static func shorten(_ text: String) -> String {
        if text.count <= 300 { return text }
        let cut = String(text.prefix(300))
        if let r = cut.range(of: ". ", options: .backwards) { return String(cut[..<r.upperBound]).trimmingCharacters(in: .whitespaces) }
        return cut
    }
}

// MARK: - Package

/// The intents above live in this library, not in the app or the widget extension. App Intents (iOS 17+) finds
/// intents outside a target through an AppIntentsPackage: the app and the widget extension each declare one whose
/// `includedPackages` lists this.
public struct AtlasUIIntentsPackage: AppIntentsPackage {}

// The Siri phrases (AtlasShortcuts, the one AppShortcutsProvider) are in the app target: Sources/Atlas/AtlasShortcuts.swift.
// Only the app may declare a provider; the extensions link this library too.
