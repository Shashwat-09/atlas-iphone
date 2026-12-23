import Foundation
import ActivityKit
import AtlasKit
import AtlasUI

/// The Live Activity of a talk being recorded: started with it (Atlas is on screen then), updated when it pauses, goes
/// on, and with every part, ended with it. When Live Activities are switched off, iOS's orange microphone dot remains.
@MainActor
enum TalkIsland {
    private static var activity: Activity<TalkActivityAttributes>?

    /// Parts come every minute; without news for this long the app is gone and the island says so.
    private static let staleAfter: TimeInterval = 180

    static func start(flow: TalkFlow, seconds: Double) {
        end()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity<TalkActivityAttributes>.request(
            attributes: TalkActivityAttributes(), content: content(flow, seconds), pushType: nil)
    }

    static func update(flow: TalkFlow, seconds: Double) {
        guard let a = activity else { return }
        let c = content(flow, seconds)
        Task { await a.update(c) }
    }

    static func end() {
        guard let a = activity else { return }
        activity = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// Ends what an earlier run of the app left behind.
    static func sweep() {
        let mine = activity?.id
        for a in Activity<TalkActivityAttributes>.activities where a.id != mine {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// For the last moment of the app: waits a second at most, away from the main actor.
    static func endAndWait() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for a in Activity<TalkActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    private static func content(_ flow: TalkFlow, _ seconds: Double) -> ActivityContent<TalkActivityAttributes.ContentState> {
        let now = Date()
        let on = flow.phase == .recording
        // Paused, there is no news to wait for: the person or the call ends it.
        let state = TalkActivityAttributes.ContentState(since: on ? now.addingTimeInterval(-seconds) : nil,
                                                        seconds: seconds, micTaken: flow.phase == .cut)
        return ActivityContent(state: state, staleDate: on ? now.addingTimeInterval(staleAfter) : nil)
    }
}
