// Eyes.swift
// Atlas's eyes: the one signature element. Ported from the web app (apps/island/src/island/Eyes.tsx).
// Shape changes with every state, so colour is never the only signal. With Reduce Motion on they hold still poses.
// They are decoration: the state is always written somewhere next to them, so VoiceOver skips them.

import SwiftUI

public enum EyesState {
    /// Blinks now and then and looks around.
    case resting
    /// Eyes open wider and move with `level` (0...1).
    case listening
    /// Looks up and to the side.
    case thinking
    /// Bounces gently while Atlas speaks.
    case answering
    /// Brows up, in orange, until answered.
    case needsYou
    /// Closed: the laptop is off.
    case off
    /// A quick smile after ticking a to-do.
    case happy
}

/// Where the eyes are, as a multiple of one unit (size / 18).
private struct EyePose: Equatable {
    var scaleX: CGFloat
    var scaleY: CGFloat
    var x: CGFloat
    var y: CGFloat
}

/// The eye shape of each theme, in units (size / 18).
private struct EyeShape {
    let w: CGFloat
    let h: CGFloat
    let r: CGFloat
    let gap: CGFloat
    let tiltLeft: Double
    let tiltRight: Double
    let glow: Bool
}

private struct SmileArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.9))
        return p
    }
}

public struct AtlasEyes: View {
    public let state: EyesState
    public let size: CGFloat
    public let level: Double

    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var blink = false
    @State private var gaze: CGFloat = 0
    @State private var bounce = false

    /// `size` is the height of the eyes' box in points (20 in a Live Activity up to 96 on a big empty screen).
    public init(state: EyesState, size: CGFloat = 56, level: Double = 0) {
        self.state = state
        self.size = size
        self.level = level
    }

    private var shape: EyeShape {
        switch look.theme {
        case .notebook:
            return EyeShape(w: 3.5, h: 13, r: 2, gap: 7, tiltLeft: -3, tiltRight: 4, glow: false)
        case .halo:
            // Larger and glowing.
            return EyeShape(w: 6.5, h: 15, r: 3.25, gap: 7, tiltLeft: 0, tiltRight: 0, glow: true)
        case .native:
            return EyeShape(w: 5, h: 12, r: 3, gap: 6, tiltLeft: 0, tiltRight: 0, glow: false)
        case .quiet:
            // Plain round dots.
            return EyeShape(w: 5, h: 5, r: 2.5, gap: 7, tiltLeft: 0, tiltRight: 0, glow: false)
        }
    }

    private var pose: EyePose {
        let s = shape
        switch state {
        case .resting:
            return EyePose(scaleX: 1, scaleY: blink ? 0.1 : 1, x: gaze * s.w * 2.2, y: 0)
        case .listening:
            let l = CGFloat(min(max(level, 0), 1))
            return EyePose(scaleX: 1.08 + 0.1 * l, scaleY: 1.1 + 0.4 * l, x: 0, y: -l * 1.2)
        case .thinking:
            return EyePose(scaleX: 1, scaleY: 0.85, x: 3, y: -2.5)
        case .answering:
            return EyePose(scaleX: 1, scaleY: bounce ? 0.8 : 1, x: 0, y: bounce ? 1.2 : -1.2)
        case .needsYou:
            return EyePose(scaleX: 1, scaleY: 0.8, x: 0, y: -2)
        case .off:
            return EyePose(scaleX: 1, scaleY: 0.16, x: 0, y: 2)
        case .happy:
            return EyePose(scaleX: 1, scaleY: 1, x: 0, y: -1)
        }
    }

    private var eyeColor: Color {
        switch state {
        case .needsYou: return look.needsYou
        case .off: return look.palette.ink2
        default: return look.palette.eyes
        }
    }

    private var motion: Animation? {
        if reduceMotion { return nil }
        switch state {
        case .listening: return Animation.interactiveSpring(response: 0.18, dampingFraction: 0.7)
        case .resting: return Animation.spring(response: 0.6, dampingFraction: 0.8)
        default: return Animation.spring(response: 0.38, dampingFraction: 0.62)
        }
    }

    public var body: some View {
        let u = size / 18
        let p = pose
        let c = eyeColor
        let s = shape
        return HStack(spacing: s.gap * u) {
            eye(index: 0, unit: u, pose: p, color: c, shape: s)
            eye(index: 1, unit: u, pose: p, color: c, shape: s)
        }
        .offset(x: p.x * u, y: p.y * u)
        .animation(motion, value: p)
        .frame(width: size * 1.6, height: size)
        .accessibilityHidden(true)
        .task(id: state) {
            await runLoop()
        }
    }

    @ViewBuilder
    private func eye(index: Int, unit u: CGFloat, pose p: EyePose, color c: Color, shape s: EyeShape) -> some View {
        ZStack {
            if state == .happy {
                SmileArc()
                    .stroke(c, style: StrokeStyle(lineWidth: max(1.5, s.w * u * 0.7), lineCap: .round))
                    .frame(width: max(s.w, 5) * u * 1.8, height: max(s.w, 5) * u * 1.0)
                    .offset(y: s.w * u * 0.6)
            } else {
                RoundedRectangle(cornerRadius: s.r * u, style: .continuous)
                    .fill(c)
                    .frame(width: s.w * u, height: s.h * u)
                    .scaleEffect(x: p.scaleX, y: p.scaleY)
            }
            if state == .needsYou {
                Capsule()
                    .fill(c)
                    .frame(width: max(s.w, 4) * u * 1.7, height: max(1.5, 1.4 * u))
                    .rotationEffect(.degrees(index == 0 ? -14 : 14))
                    .offset(y: -(s.h * u * p.scaleY / 2) - 3 * u)
            }
        }
        .rotationEffect(.degrees(index == 0 ? s.tiltLeft : s.tiltRight))
        .shadow(color: s.glow ? c.opacity(0.55) : Color.clear, radius: s.glow ? 5 * u : 0)
    }

    // MARK: Motion loops (none when Reduce Motion is on)

    @MainActor
    private func runLoop() async {
        blink = false
        bounce = false
        if state != .resting { gaze = 0 }
        if reduceMotion { gaze = 0; return }
        switch state {
        case .resting:
            await restLoop()
        case .answering:
            await bounceLoop()
        default:
            break
        }
    }

    @MainActor
    private func restLoop() async {
        var last: CGFloat = 0
        while !Task.isCancelled {
            let wait = Double.random(in: 1.2...3.4)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if Task.isCancelled { break }
            if Double.random(in: 0...1) < 0.35 {
                blink = true
                try? await Task.sleep(nanoseconds: 130_000_000)
                blink = false
            } else {
                let toMiddle = last != 0 && Double.random(in: 0...1) < 0.15
                let reach = CGFloat.random(in: 0.7...1.0)
                let next: CGFloat = toMiddle ? 0 : (last > 0 ? -reach : reach)
                gaze = next
                last = next
            }
        }
        blink = false
        gaze = 0
    }

    @MainActor
    private func bounceLoop() async {
        while !Task.isCancelled {
            bounce = true
            try? await Task.sleep(nanoseconds: 280_000_000)
            if Task.isCancelled { break }
            bounce = false
            try? await Task.sleep(nanoseconds: 280_000_000)
        }
        bounce = false
    }
}
