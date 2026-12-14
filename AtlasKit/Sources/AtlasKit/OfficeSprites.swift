import Foundation

/// The Office's pixel art as plain data, ported from apps/island/src/office/sprites.ts. Nothing here draws:
/// the app turns these pixels and rectangles into a SwiftUI Canvas, one canvas point per art pixel times a whole scale.

public struct OfficePixel: Equatable {
    public var x: Int
    public var y: Int
    public var rgb: UInt32
}

public struct OfficeRect: Equatable {
    public var x: Int
    public var y: Int
    public var w: Int
    public var h: Int
    public var rgb: UInt32
}

/// Who someone is, for good: derived from the session id alone (same hash as the web office).
public struct OfficeLook: Equatable {
    public var skin: Int
    public var hair: Int
    public var style: Int
    public var pants: Int
    public var hat: Int
}

/// What a desk's monitor shows.
public enum OfficeScreen: String, Equatable {
    case code, read, term, web, team, list, plug, think, wait, done, idle, off
}

public struct OfficeRoomColors {
    public var floor: [UInt32]
    public var wall: UInt32
    public var wallLow: UInt32
    public var trim: UInt32
    public var shade: UInt32
}

public enum OfficeArt {
    public static func hex(_ s: String) -> UInt32 {
        UInt32(s.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0
    }

    // MARK: Palette (the web's C)
    public static let ink = hex("#2b2136")
    public static let cream = hex("#fff4e0")
    public static let paper = hex("#f3e6cd")
    public static let steel0 = hex("#3a394b")
    public static let steel1 = hex("#57566b")
    public static let steel2 = hex("#8d8fa3")
    public static let steel3 = hex("#c9ccd9")
    public static let wood0 = hex("#5f3a2c")
    public static let wood1 = hex("#8c573a")
    public static let wood2 = hex("#b97a4d")
    public static let wood3 = hex("#d79a64")
    public static let wood4 = hex("#ebb981")
    public static let leaf0 = hex("#2f6b4c")
    public static let leaf1 = hex("#4d9960")
    public static let leaf2 = hex("#86c47a")
    public static let clay = hex("#c5643f")
    public static let amber = hex("#ff9f0a")
    public static let green = hex("#30d158")
    public static let red = hex("#e2574c")
    public static let screenDark = hex("#14141f")
    public static let gold = hex("#f2c14e")

    public static func room(dark: Bool) -> OfficeRoomColors {
        dark
            ? OfficeRoomColors(floor: [hex("#6d5147"), hex("#664b42"), hex("#553d37")], wall: hex("#4d4866"),
                               wallLow: hex("#3d3953"), trim: hex("#2c2840"), shade: hex("#211e30"))
            : OfficeRoomColors(floor: [hex("#dcb083"), hex("#d4a576"), hex("#c08f61")], wall: hex("#f1e4cc"),
                               wallLow: hex("#d9c3a0"), trim: hex("#8a6248"), shade: hex("#c9a98a"))
    }

    /// Each agent's colour: [main, shade, light]. Shape and label say it too; colour is never alone.
    public static func accent(_ agent: String) -> [UInt32] {
        let table: [String: [String]] = [
            "claude": ["#d9744f", "#a8512f", "#f0a07c"],
            "codex": ["#2f9f86", "#1f7265", "#6fcbb0"],
            "antigravity": ["#4a86dc", "#335fa8", "#8db7f2"],
            "gemini": ["#a568c9", "#774896", "#cd9ee6"],
            "cursor": ["#6d7488", "#4b5164", "#a3aabd"],
        ]
        return (table[agent] ?? ["#c19a3a", "#8d6e24", "#e6c873"]).map(hex)
    }

    // MARK: Who someone is

    /// FNV-style hash, the same as the web's hash() (UTF-16 units, 32-bit).
    public static func hash(_ s: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for u in s.utf16 { h = (h ^ UInt32(u)) &* 16777619 }
        h ^= h >> 15
        h = h &* 2246822519
        h ^= h >> 13
        return h
    }

    static let skins: [[String]] = [["#f7d6b5", "#e0b08c"], ["#eab98d", "#cc9468"], ["#cb9063", "#a86f47"],
                                    ["#9c6743", "#7c4d31"], ["#6f4733", "#553425"]]
    static let hairs: [[String]] = [["#3a2f3f", "#5a4b60", "#2b2136"], ["#5b3a2b", "#7d543c", "#432a20"],
                                    ["#a3613a", "#c98552", "#7d4528"], ["#dfae58", "#f3cf86", "#b8863c"],
                                    ["#84869a", "#aaaec0", "#63657a"], ["#b4493c", "#d67059", "#87342c"]]
    static let pantsList: [[String]] = [["#46506e", "#363e58"], ["#5d4b45", "#463732"],
                                        ["#3c4a4a", "#2d3938"], ["#6a6480", "#504b64"]]
    static let hats: [[String]] = [["#e0b04a", "#b98730", "#fff4e0"], ["#5e9a6e", "#437552", "#e9dcc0"],
                                   ["#b85c7a", "#8d4159", "#f1cbd6"]]
    public static let hairStyles = 6

    public static func lookFor(_ id: String) -> OfficeLook {
        func n(_ salt: String, _ m: Int) -> Int { Int(hash("\(salt):\(id)") % UInt32(m)) }
        return OfficeLook(skin: n("skin", skins.count), hair: n("hair", hairs.count), style: n("style", hairStyles),
                          pants: n("pants", pantsList.count), hat: n("hat", hats.count))
    }

    // MARK: A person at a desk (16 wide, 15 tall; hair can run lower)

    public static let personW = 16
    public static let personH = 15

    static let headFront = [
        ".....OOOOOO.....", "....OssssssO....", "...OssssssssO...", "...OssssssssO...", "...OssssssssO...",
        "...OsEssssEsO...", "...OsessssesO...", "...OkssssssKO...", "....OssmmssO....", ".....OOOOOO.....",
    ]
    static let bodyType = [
        ["...OttttttttO...", "..OttttttttttO..", ".OttOttttttOttO.", ".OOOOTTTTTTOOOO.", "....OTTTTTTO...."],
        ["...OttttttttO...", "..OttttttttttO..", "..OtOttttttOttO.", "..OOOTTTTTTOOOO.", "....OTTTTTTO...."],
    ]
    static let hairFront: [[String]] = [
        ["", ".....OOOOOO.....", "....OhhhhhhO....", "...OhhHHhhhhO...", "...OhhhhhhhhO...", "...Ohh.hh..hO...", "...Oh......hO..."],
        ["", "....OOOOOOOO....", "...OhhhhhhhhO...", "..OhhHHhhhhhhO..", "..OhhhhhhhhhhO..", "..Ohhhhh..hhhO..", "..Ohh......hhO..",
         "..Ohh......hhO..", "..Ohh......hhO..", "..OhhO....OhhO..", "..OghO....OhgO..", "..OggO....OggO..", "...OO......OO..."],
        ["....OOO.OOOO....", "..OOhhhOhhhhOO..", ".OhhHhhhhHhhhhO.", ".OhhhhhhhhhhhhO.", ".OhhhhhHhhhhhhO.", ".OhhhhhhhhhhhhO.",
         "..Ohhh.hh.hhhO..", "..OgO......OgO..", "...O........O..."],
        ["......OOOO......", ".....OhHhhO.....", "....OOhhhhOO....", "...OhhHHhhhhO...", "...OhhhhhhhhO...", "...Ohhh..hhhO...",
         "...Oh......hO...", "...Og......gO..."],
        [".......OO.......", "......OuuO......", "....OOccccOO....", "...OccCccCccO...", "...OccCccCccO...", "...OuuuuuuuuO...",
         "...Oh.h..h.hO..."],
        ["", "....OOOOOOO.....", "...OhhhhHHhO....", "..OhhhhhhhhhO...", "..OhhhhhhhhhO...", "...Ohhhhhh.hO...",
         "...Ohhh....hO...", "...Oh.......O..."],
    ]

    /// A person sitting at a desk, in art pixels from the sprite's top left. `frame` flips the typing hands.
    public static func person(look: OfficeLook, agent: String, frame: Int, asleep: Bool = false) -> [OfficePixel] {
        let a = accent(agent)
        let skin = skins[look.skin % skins.count].map(hex)
        let hair = hairs[look.hair % hairs.count].map(hex)
        let pants = pantsList[look.pants % pantsList.count].map(hex)
        let hat = hats[look.hat % hats.count].map(hex)
        let pal: [Character: UInt32] = [
            "O": ink, "s": skin[0], "d": skin[1], "e": ink, "E": ink, "k": hex("#f0a08a"), "K": hex("#f0a08a"), "m": hex("#b5604f"),
            "t": a[0], "T": a[1], "w": a[2], "p": pants[0], "P": pants[1],
            "h": hair[0], "H": hair[1], "g": hair[2], "u": hat[1], "c": hat[0], "C": hat[2],
        ]
        var rows = headFront
        if asleep {
            rows = rows.map { String($0.map { $0 == "E" ? "O" : ($0 == "e" ? "s" : $0) }) }
        }
        rows += bodyType[((frame % 2) + 2) % 2]
        var grid: [[Character?]] = rows.map { r in r.map { c in pal[c] == nil ? nil : c } }
        let overlay = hairFront[look.style % hairFront.count]
        for (y, r) in overlay.enumerated() {
            while grid.count <= y { grid.append(Array(repeating: nil, count: personW)) }
            for (x, c) in r.enumerated() where x < personW && c != "." && c != " " && pal[c] != nil { grid[y][x] = c }
        }
        var out: [OfficePixel] = []
        for (y, r) in grid.enumerated() {
            for (x, c) in r.enumerated() {
                if let c, let rgb = pal[c] { out.append(OfficePixel(x: x, y: y, rgb: rgb)) }
            }
        }
        return out
    }

    // MARK: Monitor glass (26 x 16)

    public static let glassW = 26
    public static let glassH = 16

    /// What the glass shows. `f` is a slow frame counter, 0 for a still picture (reduced motion).
    public static func screen(_ what: OfficeScreen, agent: String, f: Int, seed: Int) -> [OfficeRect] {
        let a = accent(agent)
        func n(_ i: Int, _ m: Int) -> Int { Int(hash("\(seed):\(i)") % UInt32(m)) }
        var r: [OfficeRect] = []
        func put(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt32) {
            let ww = min(w, glassW - x)
            if ww > 0 { r.append(OfficeRect(x: x, y: y, w: ww, h: h, rgb: c)) }
        }
        switch what {
        case .code:
            let scroll = f / 14
            let typed = f == 0 ? 14 : f % 14
            put(0, 0, 26, 2, hex("#26263a"))
            put(1, 0, 6, 2, a[0])
            for i in 0..<6 {
                let line = scroll + i
                let yy = 4 + i * 2
                let ind = 2 + n(line, 3) * 2, w1 = 3 + n(line + 50, 5), w2 = 3 + n(line + 90, 7)
                let mx = i == 5 ? typed * 2 : 99
                put(ind, yy, min(w1, mx), 1, [a[2], hex("#c792ea"), hex("#82aaff")][n(line + 7, 3)])
                if mx > w1 { put(ind + w1 + 1, yy, min(w2, mx - w1), 1, [hex("#8fd19e"), hex("#d8dbe8"), gold][n(line + 3, 3)]) }
            }
        case .read:
            put(0, 0, 26, 16, hex("#f4ead6"))
            let at = (f / 3) % 6
            for i in 0..<6 {
                if i == at { put(2, 1 + i * 2, 22, 3, hex("#ffd98a")) }
                put(3, 2 + i * 2, 12 + n(i, 8), 1, i == at ? ink : hex("#9a8f86"))
            }
            put(25, 1 + at * 2, 1, 4, a[0])
        case .term:
            let k = f == 0 ? 20 : f % 24
            put(2, 2, 2, 2, green)
            put(6, 2, min(k * 2, 13), 1, hex("#e6f5e8"))
            let shown = max(0, min(4, (k - 6) / 3))
            for i in 0..<shown { put(2, 5 + i * 2, 6 + n(i + (f / 24) * 5, 14), 1, i == 2 ? gold : hex("#8f9ab0")) }
            if k >= 7 { put(2, 13, 2, 2, green) }
        case .web:
            put(0, 0, 26, 16, hex("#eef3fb"))
            put(0, 0, 26, 3, steel3)
            put(2, 1, 16, 1, steel1)
            put(2, 5, 10, 5, hex("#8db7f2"))
            put(14, 5, 9, 1, steel2)
            put(14, 7, 7, 1, steel2)
            put(14, 9, 8, 1, steel2)
            put(2, 12, 20, 1, steel3)
            put(2, 14, 14, 1, steel3)
        case .team:
            put(0, 0, 26, 16, hex("#26263a"))
            for i in 0..<3 {
                let on = f == 0 || (f / 4 + i) % 3 != 0
                put(3 + i * 7, 5, 5, 5, on ? a[0] : a[1])
                put(4 + i * 7, 11, 3, 2, steel2)
            }
        case .list:
            put(0, 0, 26, 16, hex("#f4ead6"))
            for i in 0..<4 {
                put(3, 2 + i * 3, 2, 2, i < 2 ? green : steel2)
                put(7, 2 + i * 3, 9 + n(i, 8), 1, i < 2 ? hex("#9a8f86") : ink)
            }
        case .plug:
            put(0, 0, 26, 16, hex("#26263a"))
            put(4, 6, 6, 4, steel3)
            put(16, 6, 6, 4, a[2])
            put(10, 7, 6, 2, f % 2 == 0 ? gold : steel2)
        case .think:
            put(0, 0, 26, 16, hex("#26263a"))
            let on = f == 0 ? 3 : (f / 3) % 4
            for i in 0..<3 { put(6 + i * 5, 7, 3, 3, i < on ? a[2] : a[1]) }
        case .wait:
            put(0, 0, 26, 16, hex("#3a2a14"))
            put(11, 3, 4, 7, amber)
            put(11, 12, 4, 2, amber)
        case .done:
            put(0, 0, 26, 16, hex("#14301f"))
            put(6, 8, 3, 3, green)
            put(9, 10, 3, 3, green)
            put(12, 7, 3, 3, green)
            put(15, 4, 3, 3, green)
            put(18, 2, 3, 3, green)
        case .idle:
            put(0, 0, 26, 16, hex("#26263a"))
            put(3, 4, 12, 1, steel1)
            put(3, 7, 18, 1, steel1)
            put(3, 10, 8, 1, steel1)
        case .off:
            put(0, 0, 26, 16, screenDark)
        }
        return r
    }
}
