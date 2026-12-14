// WidgetData.swift
// The small picture of today that the widgets draw. The app writes it (LiveSystem); widgets and App Intents read it.
// Widgets never ask the laptop: they only read this cache.

import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

public struct WidgetTodo: Codable, Hashable {
    public var id: Int
    public var text: String

    public init(id: Int, text: String) {
        self.id = id
        self.text = text
    }
}

public struct WidgetData: Codable, Equatable {
    public var updated: Date
    public var theme: String
    public var mode: String
    public var nextEventTitle: String?
    public var nextEventAt: Date?
    /// Up to 3 open to-dos.
    public var todos: [WidgetTodo]
    public var todosLeft: Int
    public var todosDoneToday: Int
    public var reminderText: String?
    public var reminderAt: Date?

    public init(updated: Date = Date(), theme: String = "notebook", mode: String = "system",
                nextEventTitle: String? = nil, nextEventAt: Date? = nil, todos: [WidgetTodo] = [],
                todosLeft: Int = 0, todosDoneToday: Int = 0, reminderText: String? = nil, reminderAt: Date? = nil) {
        self.updated = updated
        self.theme = theme
        self.mode = mode
        self.nextEventTitle = nextEventTitle
        self.nextEventAt = nextEventAt
        self.todos = todos
        self.todosLeft = todosLeft
        self.todosDoneToday = todosDoneToday
        self.reminderText = reminderText
        self.reminderAt = reminderAt
    }

    public static let storeKey = "widgets.cache"

    /// Nothing cached yet.
    public static var empty: WidgetData { return WidgetData(updated: Date.distantPast) }

    /// What the widget gallery shows.
    public static var sample: WidgetData {
        let now = Date()
        return WidgetData(updated: now, nextEventTitle: "Standup", nextEventAt: now.addingTimeInterval(3600),
                          todos: [WidgetTodo(id: 1, text: "Send the signed lease"), WidgetTodo(id: 2, text: "Call the bank"),
                                  WidgetTodo(id: 3, text: "Buy milk and eggs")],
                          todosLeft: 3, todosDoneToday: 1, reminderText: "Call the bank",
                          reminderAt: now.addingTimeInterval(2400))
    }

    public static func load() -> WidgetData? {
        guard let d = SharedStore.data(for: storeKey) else { return nil }
        return try? JSONDecoder().decode(WidgetData.self, from: d)
    }

    public func save() {
        if let d = try? JSONEncoder().encode(self) { SharedStore.setData(d, for: WidgetData.storeKey) }
    }

    public static func clear() {
        SharedStore.setData(nil, for: storeKey)
    }

    /// Same content, ignoring when it was written.
    public func sameContent(as other: WidgetData) -> Bool {
        var a = self
        a.updated = other.updated
        return a == other
    }

    public static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

/// atlasapp:// links the widgets open (the same form as AppRouter.url in the app).
public enum WidgetRoute {
    public static func url(_ route: String) -> URL {
        var c = URLComponents()
        c.scheme = "atlasapp"
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "route", value: route)]
        return c.url ?? URL(string: "atlasapp://open")!
    }
}
