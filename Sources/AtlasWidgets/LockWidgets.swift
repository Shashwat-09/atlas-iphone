// LockWidgets.swift
// Lock Screen: next event beside the date, to-dos left under the time, next reminder.

import SwiftUI
import WidgetKit
import AtlasKit
import AtlasUI

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AtlasLock", provider: AtlasProvider()) { entry in
            LockWidgetView(entry: entry)
        }
        .configurationDisplayName("Atlas")
        .description("Your next event, to-dos left, or next reminder.")
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}

struct LockWidgetView: View {
    let entry: AtlasEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(WidgetRoute.url("home"))
            .containerBackground(Color.clear, for: .widget)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline:
            inline
        case .accessoryCircular:
            circular
        default:
            rectangular
        }
    }

    @ViewBuilder
    private var inline: some View {
        if let e = entry.nextEvent {
            Text("\(e.title) ") + Text(e.at, style: .time)
        } else {
            Text("Atlas")
        }
    }

    private var circular: some View {
        let left = entry.data.todosLeft
        let done = entry.data.todosDoneToday
        let total = left + done
        let frac: Double = total == 0 ? 1.0 : Double(done) / Double(total)
        return ZStack {
            AccessoryWidgetBackground()
            Circle()
                .trim(from: 0, to: CGFloat(frac))
                .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(3)
                .widgetAccentable()
            VStack(spacing: 1) {
                AtlasEyes(state: left == 0 ? .happy : .resting, size: 9)
                Text("\(left)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(left) to-dos left")
    }

    @ViewBuilder
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Next reminder")
                .font(.caption2)
                .widgetAccentable()
            if let r = entry.nextReminder {
                Text(r.text)
                    .font(.headline)
                    .lineLimit(1)
                Text(r.at, style: .time)
                    .font(.caption)
            } else {
                Text("Nothing coming up")
                    .font(.headline)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
