// Haptics.swift
// Only Apple's standard haptics, each used for what Apple means it for. If the iPhone cannot play haptics
// (or System Haptics is off, which the feedback generators respect), Atlas stays still too.

import SwiftUI
import UIKit
import CoreHaptics

@MainActor
public enum Haptics {
    /// False on devices without a Taptic Engine (some iPads, the Simulator on a Mac without one).
    private static let canPlay: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    /// A to-do was ticked: a light tap.
    public static func tick() {
        guard canPlay else { return }
        light.impactOccurred()
        light.prepare()
    }

    /// The thumb moved onto another tab, or the tab changed: a soft selection tick.
    public static func tabTick() {
        guard canPlay else { return }
        selection.selectionChanged()
        selection.prepare()
    }

    /// Atlas starts listening: a firm tap.
    public static func listenStart() {
        guard canPlay else { return }
        medium.impactOccurred()
        medium.prepare()
    }

    /// An answer is ready, something was saved, the laptop unlocked.
    public static func success() {
        guard canPlay else { return }
        notification.notificationOccurred(.success)
        notification.prepare()
    }

    /// Atlas needs you.
    public static func warning() {
        guard canPlay else { return }
        notification.notificationOccurred(.warning)
        notification.prepare()
    }

    /// Something failed.
    public static func error() {
        guard canPlay else { return }
        notification.notificationOccurred(.error)
        notification.prepare()
    }

    /// Wakes the Taptic Engine ahead of a press (call when a touch begins). Does nothing without haptics.
    public static func prepareForTouch() {
        guard canPlay else { return }
        selection.prepare()
    }
}
