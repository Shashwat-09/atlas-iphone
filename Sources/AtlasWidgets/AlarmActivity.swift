// AlarmActivity.swift
// The system alarm's snooze countdown (iOS 26 AlarmKit). After "Snooze 10 Minutes", AlarmKit counts down to the next
// ring as a Live Activity that this extension draws: Lock Screen and Dynamic Island, in the chosen theme.
// AlarmKit fills the state (alert, countdown or paused); the reminder text is the alarm's own title.

#if canImport(AlarmKit)
import SwiftUI
import WidgetKit
import ActivityKit
import AlarmKit
import AtlasUI

/// The three states AlarmKit reports, reduced to what Atlas shows.
enum AtlasAlarmPhase {
    /// Snoozed: counting down to the next ring.
    case snoozed(Date)
    /// Paused, with this many seconds left.
    case paused(TimeInterval)
    /// Ringing now.
    case ringing

    @available(iOS 26.0, *)
    init(_ state: AlarmPresentationState) {
        switch state.mode {
        case .countdown(let c):
            self = .snoozed(c.fireDate)
        case .paused(let p):
            self = .paused(max(0, p.totalCountdownDuration - p.previouslyElapsedDuration))
        case .alert:
            self = .ringing
        @unknown default:
            self = .ringing
        }
    }

    var eyes: EyesState {
        switch self {
        case .snoozed, .paused: return .resting
        case .ringing: return .needsYou
        }
    }

    /// Minutes and seconds, "9:41".
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The time left on the snooze, or the state in one word.
struct AtlasAlarmTime: View {
    let phase: AtlasAlarmPhase

    var body: some View {
        switch phase {
        case .snoozed(let at):
            CountdownText(ring: at)
        case .paused(let left):
            Text(AtlasAlarmPhase.clock(left))
                .monospacedDigit()
        case .ringing:
            Text("Now")
        }
    }
}

/// One line under the title: when it rings again, or the state.
struct AtlasAlarmStatus: View {
    let phase: AtlasAlarmPhase

    var body: some View {
        switch phase {
        case .snoozed(let at):
            HStack(spacing: 4) {
                Text("Snoozed, rings at")
                Text(at, style: .time)
            }
        case .paused:
            Text("Paused")
        case .ringing:
            Text("Ringing")
        }
    }
}

struct AtlasAlarmLockView: View {
    let title: LocalizedStringResource
    let phase: AtlasAlarmPhase
    @Environment(\.look) private var look

    var body: some View {
        let p = look.palette
        HStack(spacing: 12) {
            AtlasEyes(state: phase.eyes, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(look.heading)
                    .foregroundStyle(p.ink)
                    .lineLimit(2)
                AtlasAlarmStatus(phase: phase)
                    .font(look.caption)
                    .foregroundStyle(p.ink2)
            }
            Spacer(minLength: 0)
            AtlasAlarmTime(phase: phase)
                .font(.system(.title, design: .rounded).weight(.semibold))
                .foregroundStyle(p.ink)
                .frame(maxWidth: 90, alignment: .trailing)
        }
        .padding(16)
        .activityBackgroundTint(p.surface)
        .activitySystemActionForegroundColor(p.ink)
        .accessibilityElement(children: .combine)
    }
}

struct AtlasAlarmIslandBottom: View {
    let title: LocalizedStringResource
    let phase: AtlasAlarmPhase
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
                .lineLimit(2)
            AtlasAlarmStatus(phase: phase)
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// AlarmKit asks for this when an alarm counts down (the snooze): its ContentState is AlarmPresentationState.
@available(iOS 26.0, *)
struct AtlasAlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<AtlasAlarmMeta>.self) { context in
            AtlasAlarmLockView(title: context.attributes.presentation.alert.title,
                               phase: AtlasAlarmPhase(context.state))
                .atlasWidgetLook(WidgetData.load() ?? WidgetData.empty)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandEyes(state: AtlasAlarmPhase(context.state).eyes)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AtlasAlarmTime(phase: AtlasAlarmPhase(context.state))
                        .font(.title2)
                        .frame(maxWidth: 80, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    AtlasAlarmIslandBottom(title: context.attributes.presentation.alert.title,
                                           phase: AtlasAlarmPhase(context.state))
                        .islandLook()
                }
            } compactLeading: {
                IslandEyes(state: AtlasAlarmPhase(context.state).eyes)
            } compactTrailing: {
                AtlasAlarmTime(phase: AtlasAlarmPhase(context.state))
                    .font(.caption)
                    .frame(maxWidth: 44, alignment: .trailing)
            } minimal: {
                IslandEyes(state: AtlasAlarmPhase(context.state).eyes)
            }
            .widgetURL(WidgetRoute.url("home"))
        }
    }
}
#endif
