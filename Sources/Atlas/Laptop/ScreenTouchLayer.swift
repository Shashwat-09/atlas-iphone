import SwiftUI
import UIKit

/// A transparent layer over the picture that turns fingers into plain callbacks (view points).
/// One finger: tap, double tap, long press, drag. Two fingers: move (or scroll) and pinch.
struct ScreenTouchLayer: UIViewRepresentable {
    var onTap: (CGPoint) -> Void
    var onDoubleTap: (CGPoint) -> Void
    var onLongPress: (CGPoint) -> Void
    var onDragStart: (CGPoint) -> Void
    var onDragMove: (CGPoint) -> Void
    var onDragEnd: (CGPoint) -> Void
    /// One finger moved the picture (watch mode): the change in points.
    var onOneFingerMove: (CGSize) -> Void
    /// Two fingers moved: the change in points, and whether a pinch is going on at the same time.
    var onTwoFingerMove: (CGSize, Bool) -> Void
    /// A pinch: where the fingers are and how much the distance changed since last time (1 = no change).
    var onPinch: (CGPoint, CGFloat) -> Void
    /// Only in control mode: one finger sends mouse input; otherwise it moves the picture.
    var control: Bool

    func makeCoordinator() -> Coordinator {
        return Coordinator(self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = UIColor.clear
        view.isMultipleTouchEnabled = true
        let c = context.coordinator

        let doubleTap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.require(toFail: doubleTap)
        let long = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.handleLong(_:)))
        long.minimumPressDuration = 0.5
        let pan1 = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.handlePan1(_:)))
        pan1.minimumNumberOfTouches = 1
        pan1.maximumNumberOfTouches = 1
        let pan2 = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.handlePan2(_:)))
        pan2.minimumNumberOfTouches = 2
        pan2.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.handlePinch(_:)))

        for g in [doubleTap, tap, long, pan1, pan2, pinch] as [UIGestureRecognizer] {
            g.delegate = c
            view.addGestureRecognizer(g)
        }
        c.pan2 = pan2
        c.pinch = pinch
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ScreenTouchLayer
        weak var pan2: UIPanGestureRecognizer?
        weak var pinch: UIPinchGestureRecognizer?
        private var pinching = false

        init(_ parent: ScreenTouchLayer) {
            self.parent = parent
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            let pair: [UIGestureRecognizer?] = [pan2, pinch]
            let a = pair.contains { $0 === gestureRecognizer }
            let b = pair.contains { $0 === other }
            return a && b
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            if g.state == .ended { parent.onTap(g.location(in: g.view)) }
        }

        @objc func handleDoubleTap(_ g: UITapGestureRecognizer) {
            if g.state == .ended { parent.onDoubleTap(g.location(in: g.view)) }
        }

        @objc func handleLong(_ g: UILongPressGestureRecognizer) {
            if g.state == .began { parent.onLongPress(g.location(in: g.view)) }
        }

        @objc func handlePan1(_ g: UIPanGestureRecognizer) {
            let p = g.location(in: g.view)
            if parent.control {
                switch g.state {
                case .began: parent.onDragStart(p)
                case .changed: parent.onDragMove(p)
                case .ended, .cancelled, .failed: parent.onDragEnd(p)
                default: break
                }
            } else if g.state == .changed {
                let t = g.translation(in: g.view)
                g.setTranslation(CGPoint.zero, in: g.view)
                parent.onOneFingerMove(CGSize(width: t.x, height: t.y))
            }
        }

        @objc func handlePan2(_ g: UIPanGestureRecognizer) {
            if g.state == .changed {
                let t = g.translation(in: g.view)
                g.setTranslation(CGPoint.zero, in: g.view)
                parent.onTwoFingerMove(CGSize(width: t.x, height: t.y), pinching)
            }
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began:
                pinching = true
            case .changed:
                pinching = true
                if g.numberOfTouches >= 2 {
                    parent.onPinch(g.location(in: g.view), g.scale)
                }
                g.scale = 1
            case .ended, .cancelled, .failed:
                pinching = false
            default:
                break
            }
        }
    }
}
