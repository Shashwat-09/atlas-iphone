import SwiftUI
import AtlasKit

/// Draws the pixel Office into a SwiftUI Canvas: the room, each desk with its person and monitor, and the
/// names. The art data and the layout come from AtlasKit (OfficeArt, OfficeLayout); this file only paints.
struct OfficePainter {
    let floor: OfficeFloor
    let layout: OfficeLayout
    let dark: Bool
    let time: Double
    let moving: Bool
    let hour: Int

    /// Whole points per art pixel, and where the art starts so it sits centred.
    static func metrics(width: CGFloat) -> (s: CGFloat, ox: CGFloat) {
        let s = CGFloat(OfficeLayout.scale(forWidth: Double(width)))
        return (s, max(0, (width - CGFloat(OfficeLayout.width) * s) / 2))
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    func paint(_ g: inout GraphicsContext, size: CGSize) {
        let (s, ox) = OfficePainter.metrics(width: size.width)
        func r(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ rgb: UInt32, _ alpha: Double = 1) {
            let rect = CGRect(x: ox + CGFloat(x) * s, y: CGFloat(y) * s, width: CGFloat(w) * s, height: CGFloat(h) * s)
            g.fill(Path(rect), with: .color(OfficePainter.color(rgb).opacity(alpha)))
        }
        func text(_ t: String, _ x: Double, _ y: Double, size pt: CGFloat, _ rgb: UInt32, weight: Font.Weight = .semibold, anchor: UnitPoint = .center) {
            let label = Text(t).font(.system(size: pt * s, weight: weight, design: .rounded)).foregroundColor(OfficePainter.color(rgb))
            g.draw(label, at: CGPoint(x: ox + CGFloat(x) * s, y: CGFloat(y) * s), anchor: anchor)
        }
        let room = OfficeArt.room(dark: dark)
        drawRoom(r: r, text: text, room: room)
        let ink = dark ? OfficeArt.cream : OfficeArt.ink
        for slot in 0..<layout.slots {
            let o = layout.origin(of: slot)
            let desk = slot < floor.desks.count ? floor.desks[slot] : nil
            drawDesk(r: r, text: text, desk: desk, slot: slot, x: o.x, y: o.y, room: room, ink: ink)
        }
    }

    private func drawRoom(r: (Int, Int, Int, Int, UInt32, Double) -> Void,
                          text: (String, Double, Double, CGFloat, UInt32, Font.Weight, UnitPoint) -> Void,
                          room: OfficeRoomColors) {
        let W = OfficeLayout.width, wall = OfficeLayout.wallH
        // Floor, in a quiet checker.
        r(0, wall, W, layout.height - wall, room.floor[0], 1)
        var y = wall
        while y < layout.height {
            var x = 0
            while x < W {
                if ((x / 8) + ((y - wall) / 8)) % 2 == 0 { r(x, y, 8, min(8, layout.height - y), room.floor[1], 1) }
                x += 8
            }
            y += 8
        }
        // Wall, skirting and trim.
        r(0, 0, W, wall, room.wall, 1)
        r(0, wall - 9, W, 7, room.wallLow, 1)
        r(0, wall - 2, W, 2, room.trim, 1)
        // Two windows, lit by the time of day.
        let sky = OfficeDaypart.of(hour: hour).sky
        for wx in [10, 92] {
            r(wx - 1, 3, 28, 18, room.trim, 1)
            r(wx, 4, 26, 16, sky, 1)
            r(wx + 12, 4, 2, 16, room.trim, 1)
            r(wx, 11, 26, 1, room.trim, 1)
            if OfficeDaypart.of(hour: hour) == .night { r(wx + 4, 7, 1, 1, OfficeArt.cream, 1); r(wx + 19, 14, 1, 1, OfficeArt.cream, 1) }
        }
        // The whiteboard: working, needs you, done.
        let c = OfficeLogic.counts(floor)
        r(44, 4, 40, 16, room.trim, 1)
        r(45, 5, 38, 14, OfficeArt.paper, 1)
        let items: [(Int, UInt32)] = [(c.working, OfficeArt.green), (c.asking, OfficeArt.amber), (c.done, OfficeArt.steel2)]
        for (i, item) in items.enumerated() {
            let x = 48 + i * 12
            r(x, 8, 4, 4, item.1, 1)
            text("\(item.0)", Double(x + 5), 10, 4.2, OfficeArt.ink, .bold, .leading)
        }
        r(48, 14, 32, 1, room.wallLow, 1)
        // A plant in the corner.
        r(121, 14, 3, 6, OfficeArt.leaf1, 1)
        r(118, 10, 4, 8, OfficeArt.leaf0, 1)
        r(123, 11, 3, 7, OfficeArt.leaf2, 1)
        r(119, 18, 7, 6, OfficeArt.clay, 1)
        _ = text
    }

    private func drawDesk(r: (Int, Int, Int, Int, UInt32, Double) -> Void,
                          text: (String, Double, Double, CGFloat, UInt32, Font.Weight, UnitPoint) -> Void,
                          desk: OfficeDesk?, slot: Int, x: Int, y: Int, room: OfficeRoomColors, ink: UInt32) {
        let state = desk?.state ?? .idle
        let agent = desk?.agent.agent ?? ""
        let seed = Int(OfficeArt.hash(desk?.id ?? "empty\(slot)") % 1000)
        // A soft light under someone who needs you.
        if state == .waiting, desk != nil {
            r(x + 2, y + 2, 60, 54, OfficeArt.amber, 0.16 + (moving ? 0.08 * Double(Int(time * 2) % 2) : 0))
        }
        // The chair back, then the person, then the desk in front of them.
        r(x + 35, y + 17, 18, 8, OfficeArt.steel1, 1)
        if let desk {
            let asleep = state == .quiet || OfficeMotion.blinking(time: moving ? time : 0, seed: seed)
            let bob = moving ? OfficeMotion.bob(time: time, state: state) : 0
            let hands = moving ? OfficeMotion.hands(time: time, state: state) : 0
            let px = OfficeArt.person(look: OfficeArt.lookFor(desk.id), agent: agent, frame: hands, asleep: asleep)
            for p in px where p.y < 16 { r(x + 36 + p.x, y + 8 + bob + p.y, 1, 1, p.rgb, 1) }
        }
        // Desk top, front and legs.
        r(x + 2, y + 24, 60, 12, OfficeArt.wood0, 1)
        r(x + 3, y + 24, 58, 10, OfficeArt.wood3, 1)
        r(x + 3, y + 24, 58, 2, OfficeArt.wood4, 1)
        r(x + 2, y + 36, 60, 5, OfficeArt.wood1, 1)
        r(x + 2, y + 40, 60, 1, OfficeArt.wood0, 1)
        r(x + 5, y + 41, 4, 5, OfficeArt.wood0, 1)
        r(x + 55, y + 41, 4, 5, OfficeArt.wood0, 1)
        // Keyboard and a mug.
        r(x + 37, y + 29, 14, 3, OfficeArt.steel3, 1)
        r(x + 37, y + 31, 14, 1, OfficeArt.steel2, 1)
        r(x + 56, y + 27, 4, 4, OfficeArt.cream, 1)
        r(x + 56, y + 27, 4, 1, OfficeArt.clay, 1)
        // The monitor: what the agent is doing.
        r(x + 3, y + 5, 30, 21, OfficeArt.steel0, 1)
        r(x + 15, y + 26, 6, 2, OfficeArt.steel1, 1)
        let what: OfficeScreen = desk.map { OfficeLogic.onScreen($0) } ?? .off
        let f = OfficeMotion.screenFrame(time: time, moving: moving && (state == .working || state == .helping))
        for rect in OfficeArt.screen(what, agent: agent, f: f, seed: seed) {
            r(x + 5 + rect.x, y + 7 + rect.y, rect.w, rect.h, rect.rgb, 1)
        }
        guard let desk else { return }
        // The bubble over the head.
        if let b = OfficeMotion.bubble(for: state, time: moving ? time : 0) {
            let shown = b == "ok" ? "\u{2713}" : b
            let tint: UInt32 = state == .waiting ? OfficeArt.amber : state == .done ? OfficeArt.green : OfficeArt.steel2
            text(shown, Double(x + 44), Double(y + 4), 5.5, tint, .bold, .center)
        }
        // Name and state, in the agent's own colour for the dot.
        let name = OfficeLogic.deskName(desk)
        text(String(name.prefix(16)), Double(x + 32), Double(y + 47), 4, ink, .semibold, .top)
        let tint: UInt32 = state == .waiting ? OfficeArt.amber : state == .working ? OfficeArt.green : OfficeArt.steel2
        text(OfficeLogic.stateLabel[state] ?? "", Double(x + 32), Double(y + 52), 3.4, tint, .medium, .top)
    }
}
