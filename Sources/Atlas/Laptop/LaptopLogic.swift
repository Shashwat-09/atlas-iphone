import Foundation
import CoreGraphics
import AtlasKit

/// The words of the Laptop tab and the full screen.
enum LaptopWords {
    /// "On and unlocked" / "Locked". Only for a laptop that answers.
    static func status(locked: Bool) -> String {
        return locked ? "Locked" : "On and unlocked"
    }

    /// "just now", "5 min ago", "2 h ago", "3 days ago".
    static func seen(_ last: Date?, now: Date = Date()) -> String {
        guard let last = last else { return "not seen yet" }
        let s = max(0, now.timeIntervalSince(last))
        if s < 45 { return "just now" }
        if s < 90 * 60 { return "\(max(1, Int((s + 30) / 60))) min ago" }
        if s < 36 * 3600 { return "\(Int((s + 1800) / 3600)) h ago" }
        return "\(Int(s / 86400)) days ago"
    }

    /// "Can't reach your laptop. Last seen 10 min ago."
    static func offline(_ last: Date?, now: Date = Date()) -> String {
        guard last != nil else { return "Can't reach your laptop." }
        return "Can't reach your laptop. Last seen \(seen(last, now: now))."
    }

    /// "Charging, 82%" / "Battery 78%". Nil without a reading.
    static func battery(percent: Int?, charging: Bool) -> String? {
        guard let p = percent else { return nil }
        let n = min(100, max(0, p))
        return charging ? "Charging, \(n)%" : "Battery \(n)%"
    }

    static func nowPlaying(title: String, artist: String) -> String {
        return artist.isEmpty ? title : "\(title) · \(artist)"
    }

    /// What the laptop said, or a calm line.
    static func error(_ e: Error) -> String {
        if let a = e as? AtlasError {
            switch a {
            case .laptop(let m): return m
            case .notConnected: return "Can't reach your laptop."
            case .timeout: return "Your laptop didn't answer."
            default: return "That didn't work."
            }
        }
        return "That didn't work."
    }

    /// The laptop's own words from a reply like {"ok":false,"error":"..."}.
    static func reply(_ r: [String: Any], fallback: String = "That didn't work.") -> String {
        if let e = JSON.string(r["error"]), !e.trimmingCharacters(in: .whitespaces).isEmpty { return e }
        return fallback
    }
}

/// Where the picture sits in the view and which point of it a finger is on (the same maths as Android's ViewMap).
enum ScreenFit {
    static let minZoom: CGFloat = 1
    static let maxZoom: CGFloat = 5
    /// Points of two-finger movement that make one scroll notch.
    static let pointsPerNotch: CGFloat = 30

    /// The picture fitted (letterboxed, centred) inside a view, before any zoom.
    static func fit(view: CGSize, picture: CGSize) -> CGRect? {
        if view.width <= 0 || view.height <= 0 || picture.width <= 0 || picture.height <= 0 { return nil }
        let s = min(view.width / picture.width, view.height / picture.height)
        let w = picture.width * s
        let h = picture.height * s
        return CGRect(x: (view.width - w) / 2, y: (view.height - h) / 2, width: w, height: h)
    }

    /// A touch at `p` (view points) -> x, y in 0...1 of the picture, or nil on the black bars outside it. The picture
    /// is scaled by `zoom` about the view centre and moved by `pan`, like scaleEffect then offset.
    static func toPicture(_ p: CGPoint, view: CGSize, picture: CGSize, zoom: CGFloat, pan: CGSize, clamped: Bool) -> CGPoint? {
        guard let f = fit(view: view, picture: picture) else { return nil }
        let z: CGFloat = zoom <= 0 ? 1 : zoom
        let cx = view.width / 2
        let cy = view.height / 2
        let qx = (p.x - cx - pan.width) / z + cx
        let qy = (p.y - cy - pan.height) / z + cy
        let x = (qx - f.minX) / f.width
        let y = (qy - f.minY) / f.height
        if clamped {
            return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
        }
        if x < 0 || x > 1 || y < 0 || y > 1 { return nil }
        return CGPoint(x: x, y: y)
    }

    static func clampZoom(_ z: CGFloat) -> CGFloat {
        return min(maxZoom, max(minZoom, z))
    }

    /// Keeps the zoomed picture covering the view: the most you can move it is half of the extra size.
    static func clampPan(_ pan: CGFloat, viewSize: CGFloat, zoom: CGFloat) -> CGFloat {
        let room = max(0, viewSize * (zoom - 1) / 2)
        return min(room, max(-room, pan))
    }
}

/// The keys of the key row, in order: the label the owner sees, and the name the laptop knows.
enum ScreenKeys {
    static let keys: [(label: String, name: String)] = [
        ("Enter", "enter"),
        ("Backspace", "backspace"),
        ("Esc", "esc"),
        ("Tab", "tab"),
        ("Up", "up"),
        ("Down", "down"),
        ("Left", "left"),
        ("Right", "right"),
        ("Copy", "ctrl+c"),
        ("Paste", "ctrl+v"),
        ("Undo", "ctrl+z"),
        ("Switch app", "alt+tab"),
    ]
}

/// The weights of the connected button group: the pressed button grows, the others make room.
enum ButtonGroupScale {
    static func of(count: Int, pressed: Int?) -> [CGFloat] {
        var out: [CGFloat] = []
        for i in 0..<count {
            if let p = pressed, p >= 0, p < count {
                out.append(i == p ? 1.2 : 0.9)
            } else {
                out.append(1)
            }
        }
        return out
    }
}
