// TalkLive.swift
// A talk being recorded, in the Dynamic Island and on the Lock Screen: the time and Stop. No title and no words of the
// talk ever go here. The app starts, updates and ends it (Talks/TalkIsland.swift); the widget extension draws it.

import Foundation
import AppIntents

#if canImport(ActivityKit)
import ActivityKit

public struct TalkActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Now minus the sound so far: the clock counts up from here. Nil while it is paused.
        public var since: Date?
        /// Seconds of sound so far, shown while it is paused.
        public var seconds: Double
        /// Paused by a call or another app, not by the person.
        public var micTaken: Bool

        public init(since: Date?, seconds: Double, micTaken: Bool = false) {
            self.since = since
            self.seconds = seconds
            self.micTaken = micTaken
        }
    }

    public init() {}
}
#endif

/// What Stop on the Lock Screen does. The app sets it at launch; in the widget extension it stays empty.
@MainActor
public enum TalkStop {
    public static var action: (@MainActor () -> Void)?

    static func run() { action?() }
}

/// Stop in the Live Activity. A LiveActivityIntent runs in the app itself, which is awake while it records.
public struct StopTalkIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Stop recording"
    public static var isDiscoverable: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        await TalkStop.run()
        return .result()
    }
}
