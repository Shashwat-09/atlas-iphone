// TalkActivity.swift
// "Recording a talk" in the Dynamic Island and on the Lock Screen: a red dot, the time, and Stop.

import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents
import AtlasKit
import AtlasUI

/// The time of the talk: counting while it records, still while it is paused.
private struct TalkClockText: View {
    let state: TalkActivityAttributes.ContentState

    var body: some View {
        if let since = state.since {
            Text(timerInterval: since...since.addingTimeInterval(TalkRules.maxSeconds + 3600), countsDown: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text(TalkWords.clock(state.seconds))
                .monospacedDigit()
        }
    }
}

private struct TalkDot: View {
    let on: Bool
    let size: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        Image(systemName: on ? "circle.fill" : "pause.fill")
            .font(.system(size: size))
            .foregroundStyle(on ? look.palette.bad : look.palette.ink2)
            .accessibilityLabel(on ? "Recording" : "Paused")
    }
}

/// `quiet`: no news for minutes, so the app is closed.
private func talkLine(_ s: TalkActivityAttributes.ContentState, quiet: Bool) -> String {
    if quiet { return "Open Atlas to see" }
    if s.since != nil { return "Recording a talk" }
    return s.micTaken ? "Paused: the microphone is in use" : "Paused"
}

private struct TalkStopButton: View {
    @Environment(\.look) private var look

    var body: some View {
        Button(intent: StopTalkIntent()) {
            Text("Stop")
                .font(look.body.weight(.semibold))
                .foregroundStyle(look.palette.onAccent)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(look.palette.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop recording")
    }
}

private struct TalkLockView: View {
    let state: TalkActivityAttributes.ContentState
    let quiet: Bool
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 12) {
            TalkDot(on: state.since != nil && !quiet, size: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(talkLine(state, quiet: quiet))
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
                if !quiet {
                    TalkClockText(state: state)
                        .font(.system(.title, design: .rounded).weight(.semibold))
                        .foregroundStyle(look.palette.ink)
                        .frame(maxWidth: 130, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            if !quiet { TalkStopButton() }
        }
        .padding(16)
        .activityBackgroundTint(look.palette.surface)
        .activitySystemActionForegroundColor(look.palette.ink)
    }
}

struct TalkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TalkActivityAttributes.self) { context in
            TalkLockView(state: context.state, quiet: context.isStale)
                .atlasWidgetLook(WidgetData.load() ?? WidgetData.empty)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TalkDot(on: context.state.since != nil && !context.isStale, size: 14)
                        .islandLook()
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        TalkClockText(state: context.state)
                            .font(.title2)
                            .frame(maxWidth: 100, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        IslandLine(text: talkLine(context.state, quiet: context.isStale))
                        if !context.isStale { TalkStopButton() }
                    }
                    .islandLook()
                }
            } compactLeading: {
                TalkDot(on: context.state.since != nil && !context.isStale, size: 11)
                    .islandLook()
            } compactTrailing: {
                if !context.isStale {
                    TalkClockText(state: context.state)
                        .font(.caption)
                        .frame(maxWidth: 56, alignment: .trailing)
                }
            } minimal: {
                TalkDot(on: context.state.since != nil && !context.isStale, size: 11)
                    .islandLook()
            }
            .widgetURL(WidgetRoute.url("talk.recording"))
        }
    }
}
