// HomeWidgets.swift
// Home Screen: Today (medium) and Next reminder (small).

import SwiftUI
import WidgetKit
import AppIntents
import AtlasKit
import AtlasUI

// MARK: - Today (medium)

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AtlasToday", provider: AtlasProvider()) { entry in
            TodayWidgetView(entry: entry)
                .atlasWidgetLook(entry.data)
        }
        .configurationDisplayName("Today")
        .description("Your next event, three to-dos you can tick, and your next reminder.")
        .supportedFamilies([.systemMedium])
    }
}

struct TodayWidgetView: View {
    let entry: AtlasEntry
    @Environment(\.look) private var look

    var body: some View {
        let p = look.palette
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.date, format: Date.FormatStyle().weekday(.abbreviated).day())
                    .font(look.heading)
                    .foregroundStyle(p.ink)
                if let e = entry.nextEvent {
                    Text(e.title)
                        .font(look.caption)
                        .foregroundStyle(p.ink)
                        .lineLimit(2)
                    Text(e.at, style: .time)
                        .font(look.caption)
                        .foregroundStyle(p.ink2)
                } else {
                    Text("No events left")
                        .font(look.caption)
                        .foregroundStyle(p.ink2)
                }
                Spacer(minLength: 0)
                if let r = entry.nextReminder {
                    Text("Reminder")
                        .font(look.caption)
                        .foregroundStyle(p.ink2)
                    Text(r.text)
                        .font(look.caption)
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                    Text(r.at, style: .time)
                        .font(look.caption)
                        .foregroundStyle(p.ink2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 4) {
                if entry.data.todos.isEmpty {
                    HStack(spacing: 8) {
                        AtlasEyes(state: entry.data.updated == Date.distantPast ? .off : .happy, size: 14)
                        Text(entry.data.updated == Date.distantPast ? "Open Atlas to fill this in" : "Nothing left to do")
                            .font(look.caption)
                            .foregroundStyle(p.ink2)
                    }
                } else {
                    ForEach(Array(entry.data.todos.prefix(3)), id: \.id) { t in
                        HStack(spacing: 6) {
                            Button(intent: TickTodoIntent(id: t.id)) {
                                Image(systemName: "circle")
                                    .font(.system(size: 20, weight: .regular))
                                    .foregroundStyle(p.accent)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Tick \(t.text)")
                            Text(t.text)
                                .font(look.body)
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                        }
                    }
                    if entry.data.todosLeft > 3 {
                        Text("\(entry.data.todosLeft - 3) more")
                            .font(look.caption)
                            .foregroundStyle(p.ink2)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .widgetURL(WidgetRoute.url("home"))
        .containerBackground(p.page, for: .widget)
    }
}

// MARK: - Next reminder (small)

struct NextReminderWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AtlasNextReminder", provider: AtlasProvider()) { entry in
            NextReminderView(entry: entry)
                .atlasWidgetLook(entry.data)
        }
        .configurationDisplayName("Next reminder")
        .description("The next thing Atlas will remind you about.")
        .supportedFamilies([.systemSmall])
    }
}

struct NextReminderView: View {
    let entry: AtlasEntry
    @Environment(\.look) private var look

    private func relativeLine(_ at: Date) -> Text {
        return Text("in ") + Text(at, style: .relative)
    }

    var body: some View {
        let p = look.palette
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AtlasEyes(state: .resting, size: 12)
                Text("Next reminder")
                    .font(look.label)
                    .foregroundStyle(p.ink2)
            }
            Spacer(minLength: 0)
            if let r = entry.nextReminder {
                Text(r.text)
                    .font(look.heading)
                    .foregroundStyle(p.ink)
                    .lineLimit(3)
                Text(r.at, style: .time)
                    .font(look.body)
                    .foregroundStyle(p.ink)
                relativeLine(r.at)
                    .font(look.caption)
                    .foregroundStyle(p.ink2)
                    .lineLimit(1)
            } else {
                Text("Nothing coming up")
                    .font(look.heading)
                    .foregroundStyle(p.ink)
                Text("Reminders you set show here.")
                    .font(look.caption)
                    .foregroundStyle(p.ink2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetRoute.url("home"))
        .containerBackground(p.page, for: .widget)
    }
}
