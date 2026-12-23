import Foundation
import UIKit
import AtlasKit
import AtlasUI

/// Laptop messages (CONTRACT section 8, "phone.notice") shown as local notifications while the app is running but not
/// on screen. Messages while the app is closed need push notifications, which need the paid Apple plan: Atlas Web on
/// the Home Screen keeps doing those.
@MainActor
enum LaptopNotices {
    private static var task: Task<Void, Never>?

    static func start(model: AtlasModel) {
        if task != nil { return }
        let stream = model.events()
        task = Task { @MainActor in
            for await e in stream {
                if Task.isCancelled { break }
                if e.type == "phone.notice" { await handle(e.payload) }
            }
        }
    }

    static func stop() {
        task?.cancel()
        task = nil
    }

    private static func handle(_ p: [String: Any]) async {
        // On screen: the app shows it itself.
        if UIApplication.shared.applicationState == .active { return }
        let title = JSON.string(p["title"]) ?? ""
        let body = JSON.string(p["body"]) ?? ""
        if title.isEmpty && body.isEmpty { return }
        let tab = JSON.string(p["tab"]) ?? ""
        let tag = JSON.string(p["tag"]) ?? ""
        let conv = JSON.idString(p["conv"])
        let loud = JSON.bool(p["loud"]) ?? false
        // "Notes are ready": a tap opens that talk.
        let talk = JSON.idString(p["talk"]) ?? JSON.idString(JSON.dict(p["ref"])?["talk"])
        await ReminderNotifications.postLaptop(title: title, body: body, tab: tab, tag: tag, conv: conv, loud: loud,
                                               page: talk.map { "talk:" + $0 })
    }
}
