import Foundation

/// The Office's floor plan: two columns of desks under a wall, in art pixels. The phone draws it at a whole
/// number of canvas points per art pixel so the pixels stay crisp. Pure numbers, no drawing.
public struct OfficeLayout: Equatable {
    public static let width = 128
    public static let cols = 2
    public static let cellW = 64
    public static let cellH = 58
    public static let wallH = 28
    public static let bottom = 6
    /// Always a room for at least this many, so an empty office still looks like one.
    public static let minDesks = 4

    public let slots: Int
    public let rows: Int
    public var height: Int { OfficeLayout.wallH + rows * OfficeLayout.cellH + OfficeLayout.bottom }

    public init(desks: Int) {
        let need = max(desks, OfficeLayout.minDesks)
        rows = (need + OfficeLayout.cols - 1) / OfficeLayout.cols
        slots = rows * OfficeLayout.cols
    }

    /// Top left of a desk's cell.
    public func origin(of slot: Int) -> (x: Int, y: Int) {
        (x: (slot % OfficeLayout.cols) * OfficeLayout.cellW,
         y: OfficeLayout.wallH + (slot / OfficeLayout.cols) * OfficeLayout.cellH)
    }

    /// Which desk is under an art-pixel point, if any (only the first `desks` count).
    public func slot(atX x: Double, y: Double, desks: Int) -> Int? {
        guard x >= 0, y >= Double(OfficeLayout.wallH), x < Double(OfficeLayout.width) else { return nil }
        let col = Int(x) / OfficeLayout.cellW
        let row = (Int(y) - OfficeLayout.wallH) / OfficeLayout.cellH
        guard row >= 0, row < rows else { return nil }
        let slot = row * OfficeLayout.cols + col
        return slot < desks ? slot : nil
    }

    /// Whole canvas points per art pixel that fit the width (at least 1).
    public static func scale(forWidth w: Double) -> Int {
        max(1, Int(w / Double(width)))
    }
}

public enum OfficeDaypart: String, Equatable {
    case dawn, day, dusk, night

    public static func of(hour: Int) -> OfficeDaypart {
        switch hour {
        case 5..<8: return .dawn
        case 8..<17: return .day
        case 17..<20: return .dusk
        default: return .night
        }
    }

    public var sky: UInt32 {
        switch self {
        case .dawn: return OfficeArt.hex("#f6c9a0")
        case .day: return OfficeArt.hex("#8fd0f0")
        case .dusk: return OfficeArt.hex("#e8896a")
        case .night: return OfficeArt.hex("#1f2548")
        }
    }
}

/// Everything that moves, as a function of time, so a still picture (reduced motion) is just time 0.
public enum OfficeMotion {
    /// The typing hands flip a few times a second while working.
    public static func hands(time: Double, state: OfficeDeskState) -> Int {
        state == .working || state == .helping ? Int(time * 6) % 2 : 0
    }

    /// The monitor's slow frame counter (0 for a still picture).
    public static func screenFrame(time: Double, moving: Bool) -> Int {
        moving ? Int(time * 6) % 240 + 1 : 0
    }

    /// A person needing you bobs a pixel; a quiet one sleeps; others are still.
    public static func bob(time: Double, state: OfficeDeskState) -> Int {
        state == .waiting && Int(time * 3) % 2 == 0 ? -1 : 0
    }

    /// The little bubble over a head, blinking.
    public static func bubble(for state: OfficeDeskState, time: Double) -> String? {
        switch state {
        case .waiting: return Int(time * 2) % 2 == 0 ? "!" : "?"
        case .done: return "ok"
        case .quiet: return Int(time) % 2 == 0 ? "z" : "Z"
        default: return nil
        }
    }

    /// Eyes shut every few seconds.
    public static func blinking(time: Double, seed: Int) -> Bool {
        let t = time + Double(seed % 7)
        return t.truncatingRemainder(dividingBy: 4.5) < 0.15
    }
}
