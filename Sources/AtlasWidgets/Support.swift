// Support.swift
// What every widget shares: the entry, the provider (reads the cache only, never the network) and the look.

import SwiftUI
import WidgetKit
import AtlasKit
import AtlasUI

struct AtlasEntry: TimelineEntry {
    let date: Date
    let data: WidgetData

    /// The next event, once its time has not passed yet.
    var nextEvent: (title: String, at: Date)? {
        guard let t = data.nextEventTitle, let a = data.nextEventAt, a > date else { return nil }
        return (t, a)
    }

    var nextReminder: (text: String, at: Date)? {
        guard let t = data.reminderText, let a = data.reminderAt, a > date else { return nil }
        return (t, a)
    }
}

/// Timelines read WidgetData (the App Group cache the app writes). No network, no laptop calls.
struct AtlasProvider: TimelineProvider {
    typealias Entry = AtlasEntry

    func placeholder(in context: Context) -> AtlasEntry {
        return AtlasEntry(date: Date(), data: WidgetData.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (AtlasEntry) -> Void) {
        let data: WidgetData = context.isPreview ? WidgetData.sample : (WidgetData.load() ?? WidgetData.empty)
        completion(AtlasEntry(date: Date(), data: data))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AtlasEntry>) -> Void) {
        let data = WidgetData.load() ?? WidgetData.empty
        let now = Date()
        var dates: [Date] = [now]
        let horizon = now.addingTimeInterval(12 * 3600)
        if let e = data.nextEventAt, e > now, e < horizon { dates.append(e) }
        if let r = data.reminderAt, r > now, r < horizon { dates.append(r) }
        let entries = dates.sorted().map { AtlasEntry(date: $0, data: data) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

extension View {
    /// The owner's theme and mode, as the app last wrote them.
    func atlasWidgetLook(_ data: WidgetData) -> some View {
        self.atlasLook(theme: ThemeId.from(data.theme), mode: ModeId.from(data.mode))
    }

    /// The Dynamic Island is always black, so it always uses the dark look of the chosen theme.
    func islandLook() -> some View {
        let theme = ThemeId.from(WidgetData.load()?.theme)
        return self.atlasLook(theme: theme, mode: ModeId.dark)
    }
}
