// LiveTypes.swift
// What the app and the widget extension both need to know about Live Activities (Dynamic Island, Lock Screen).
// The app starts and updates them while it runs (no push on a free Apple ID); the extension only draws them.

import Foundation

/// The four steps of "Claude is working on a task".
public enum WorkStages {
    public static let names: [String] = ["Plan", "Edit", "Test", "Check"]
    public static let verbs: [String] = ["Planning", "Editing", "Testing", "Checking"]

    /// 0...3 from the tool Claude used last. `previous` keeps the bar from going backwards.
    public static func stage(forTool tool: String, previous: Int) -> Int {
        let t = tool.lowercased()
        var s = previous
        if t.contains("edit") || t.contains("write") || t.contains("patch") {
            s = max(previous, 1)
        } else if t.contains("bash") || t.contains("test") || t.contains("shell") || t.contains("run") {
            s = max(previous, 2)
        } else if t.contains("read") || t.contains("grep") || t.contains("glob") || t.contains("search") {
            s = previous >= 2 ? 3 : previous
        }
        return min(max(s, 0), 3)
    }

    public static func verb(_ stage: Int) -> String {
        return verbs[min(max(stage, 0), verbs.count - 1)]
    }
}

#if canImport(ActivityKit)
import ActivityKit

/// A reminder counting down to its ring time.
public struct ReminderActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var ring: Date
        public var snoozed: Bool

        public init(ring: Date, snoozed: Bool = false) {
            self.ring = ring
            self.snoozed = snoozed
        }
    }

    /// The reminder text.
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

/// Claude working on a task on the laptop.
public struct WorkActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// 0...3: Plan, Edit, Test, Check.
        public var stage: Int
        public var line: String
        /// Set while Claude waits for an answer.
        public var needsYou: String?
        /// True once Atlas stopped following the work (the app is closed): the views say "Open Atlas to see".
        public var asleep: Bool?

        public init(stage: Int, line: String, needsYou: String? = nil, asleep: Bool? = nil) {
            self.asleep = asleep
            self.stage = stage
            self.line = line
            self.needsYou = needsYou
        }
    }

    /// The task title.
    public var title: String

    public init(title: String) {
        self.title = title
    }
}
#endif
