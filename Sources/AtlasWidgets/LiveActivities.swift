// LiveActivities.swift
// Dynamic Island and Lock Screen: a reminder counting down, and Claude working on a task.
// Apple's rules followed: compact, minimal, expanded and Lock Screen views; the minimal view is just the eyes and
// fits a 28 pt circle; animations stay under 2 seconds and stop with Reduce Motion; the island only opens for these.

import SwiftUI
import WidgetKit
import ActivityKit
import AtlasKit
import AtlasUI

// MARK: - Parts

/// "4:59", counting down to the ring time. Never builds an upside-down range.
struct CountdownText: View {
    let ring: Date

    var body: some View {
        if ring > Date() {
            Text(timerInterval: Date()...ring, countsDown: true, showsHours: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text("Now")
        }
    }
}

/// The eyes alone: the logo of Atlas in the island. 12 pt eyes are 19 pt wide, so they fit a 28 pt circle.
struct IslandEyes: View {
    let state: EyesState

    var body: some View {
        AtlasEyes(state: state, size: 12)
            .islandLook()
    }
}

/// A line of island text in the dark look.
struct IslandLine: View {
    let text: String
    var secondary: Bool = false
    var lines: Int = 2
    @Environment(\.look) private var look

    var body: some View {
        Text(text)
            .font(secondary ? look.caption : look.body)
            .foregroundStyle(secondary ? look.palette.ink2 : look.palette.ink)
            .lineLimit(lines)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The four-step bar with the eyes riding its end.
struct WorkBar: View {
    let stage: Int
    let needsYou: Bool
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frac = CGFloat(min(max(stage, 0), 3) + 1) / 4
        let tint = needsYou ? look.needsYou : look.palette.accent
        GeometryReader { geo in
            let w = geo.size.width
            let eyesW: CGFloat = 19
            ZStack(alignment: .bottomLeading) {
                Capsule()
                    .fill(look.palette.line)
                    .frame(height: 4)
                Capsule()
                    .fill(tint)
                    .frame(width: max(4, w * frac), height: 4)
                AtlasEyes(state: needsYou ? .needsYou : .thinking, size: 12)
                    .frame(width: eyesW, height: 12)
                    .offset(x: max(0, min(w * frac - eyesW, w - eyesW)), y: -7)
            }
            .animation(reduceMotion ? nil : Animation.easeInOut(duration: 0.6), value: stage)
        }
        .frame(height: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(stage + 1) of 4")
    }
}

/// Plan, Edit, Test, Check under the bar. The current one is bold; the words carry the state, not colour.
struct StageNames: View {
    let stage: Int
    @Environment(\.look) private var look

    var body: some View {
        HStack {
            ForEach(0..<4, id: \.self) { i in
                Text(WorkStages.names[i])
                    .font(look.caption)
                    .fontWeight(i == stage ? Font.Weight.semibold : Font.Weight.regular)
                    .foregroundStyle(i == stage ? look.palette.ink : look.palette.ink2)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Reminder countdown

struct ReminderLockView: View {
    let text: String
    let ring: Date
    /// It rang, and the app has not run since to take this away.
    let over: Bool
    @Environment(\.look) private var look

    var body: some View {
        let p = look.palette
        HStack(spacing: 12) {
            AtlasEyes(state: .resting, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(look.heading)
                    .foregroundStyle(p.ink)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    Text(over ? "Rang at" : "Rings at")
                    Text(ring, style: .time)
                }
                .font(look.caption)
                .foregroundStyle(p.ink2)
            }
            Spacer(minLength: 0)
            if !over {
                CountdownText(ring: ring)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .foregroundStyle(p.ink)
                    .frame(maxWidth: 90, alignment: .trailing)
            }
        }
        .padding(16)
        .activityBackgroundTint(p.surface)
        .activitySystemActionForegroundColor(p.ink)
        .accessibilityElement(children: .combine)
    }
}

struct ReminderIslandBottom: View {
    let text: String
    let ring: Date
    let over: Bool
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text(over ? "Rang at" : "Reminder at")
                Text(ring, style: .time)
            }
            .font(look.caption)
            .foregroundStyle(look.palette.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReminderLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReminderActivityAttributes.self) { context in
            ReminderLockView(text: context.attributes.text, ring: context.state.ring, over: context.isStale)
                .atlasWidgetLook(WidgetData.load() ?? WidgetData.empty)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandEyes(state: .resting)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        CountdownText(ring: context.state.ring)
                            .font(.title2)
                            .frame(maxWidth: 80, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ReminderIslandBottom(text: context.attributes.text, ring: context.state.ring, over: context.isStale)
                        .islandLook()
                }
            } compactLeading: {
                IslandEyes(state: .resting)
            } compactTrailing: {
                if !context.isStale {
                    CountdownText(ring: context.state.ring)
                        .font(.caption)
                        .frame(maxWidth: 44, alignment: .trailing)
                }
            } minimal: {
                IslandEyes(state: .resting)
            }
            .widgetURL(WidgetRoute.url("home"))
        }
    }
}

// MARK: - Claude working

/// No news any more (the app is closed, or could not update for a while): the views go quiet.
private func isQuiet(_ context: ActivityViewContext<WorkActivityAttributes>) -> Bool {
    return context.isStale || context.state.asleep == true
}

private func workEyes(_ context: ActivityViewContext<WorkActivityAttributes>) -> EyesState {
    if isQuiet(context) { return .resting }
    return context.state.needsYou == nil ? .thinking : .needsYou
}

struct WorkLockView: View {
    let title: String
    let state: WorkActivityAttributes.ContentState
    let quiet: Bool
    @Environment(\.look) private var look

    private var heading: String {
        if quiet { return "Claude was working on" }
        return state.needsYou == nil ? "Claude is working on" : "Claude needs you"
    }

    private var eyes: EyesState {
        if quiet { return .resting }
        return state.needsYou == nil ? .thinking : .needsYou
    }

    var body: some View {
        let p = look.palette
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AtlasEyes(state: eyes, size: 14)
                Text(heading)
                    .font(look.label)
                    .foregroundStyle(quiet || state.needsYou == nil ? p.ink2 : look.needsYou)
                Spacer(minLength: 0)
            }
            Text(title)
                .font(look.heading)
                .foregroundStyle(p.ink)
                .lineLimit(1)
            if quiet {
                Text("Open Atlas to see")
                    .font(look.caption)
                    .foregroundStyle(p.ink2)
            } else if let q = state.needsYou {
                Text(q)
                    .font(look.body)
                    .foregroundStyle(p.ink)
                    .lineLimit(3)
                Text("Open Atlas to answer.")
                    .font(look.caption)
                    .foregroundStyle(p.ink2)
            } else {
                WorkBar(stage: state.stage, needsYou: false)
                StageNames(stage: state.stage)
                Text("Step \(state.stage + 1) of 4: \(state.line)")
                    .font(look.caption)
                    .foregroundStyle(p.ink2)
                    .lineLimit(1)
            }
        }
        .padding(16)
        .activityBackgroundTint(p.surface)
        .activitySystemActionForegroundColor(p.ink)
    }
}

struct WorkIslandBottom: View {
    let state: WorkActivityAttributes.ContentState
    let quiet: Bool
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if quiet {
                Text("Open Atlas to see")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            } else if let q = state.needsYou {
                Text("Claude needs you")
                    .font(look.label)
                    .foregroundStyle(look.needsYou)
                Text(q)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .lineLimit(3)
            } else {
                WorkBar(stage: state.stage, needsYou: false)
                Text(state.line)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            WorkLockView(title: context.attributes.title, state: context.state, quiet: isQuiet(context))
                .atlasWidgetLook(WidgetData.load() ?? WidgetData.empty)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandEyes(state: workEyes(context))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !isQuiet(context) {
                        Text("Step \(context.state.stage + 1) of 4")
                            .font(.caption)
                            .monospacedDigit()
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    WorkIslandBottom(state: context.state, quiet: isQuiet(context))
                        .islandLook()
                }
            } compactLeading: {
                IslandEyes(state: workEyes(context))
            } compactTrailing: {
                if !isQuiet(context) {
                    Text("\(context.state.stage + 1)/4")
                        .font(.caption)
                        .monospacedDigit()
                }
            } minimal: {
                IslandEyes(state: workEyes(context))
            }
            .widgetURL(WidgetRoute.url("home"))
        }
    }
}
