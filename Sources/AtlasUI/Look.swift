// Look.swift
// The four Atlas themes (Notebook, Halo, Native, Quiet), each in light and dark, as one value you read from the
// environment. Colours are copied from the web app's themes (apps/island/src/styles/themes.css, phone-*.css).
// Dark is Apple black (#000000) for the page in every theme.

import SwiftUI

// MARK: - Ids

public enum ThemeId: String, CaseIterable {
    case notebook, halo, native, quiet

    /// Unknown ids (and the removed "clay" theme) become Notebook, the default.
    public static func from(_ id: String?) -> ThemeId {
        guard let id = id else { return .notebook }
        return ThemeId(rawValue: id.lowercased()) ?? .notebook
    }
}

public enum ModeId: String {
    case light, dark, system

    public static func from(_ id: String?) -> ModeId {
        guard let id = id else { return .system }
        return ModeId(rawValue: id.lowercased()) ?? .system
    }
}

// MARK: - Colour helper

extension Color {
    /// 0xRRGGBB in sRGB.
    init(atlasHex hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - Palette

public struct Palette {
    public let page: Color
    public let surface: Color
    public let surface2: Color
    public let ink: Color
    public let ink2: Color
    public let accent: Color
    public let onAccent: Color
    public let line: Color
    public let eyes: Color
    public let good: Color
    public let warn: Color
    public let bad: Color
    public let isDark: Bool

    public init(page: Color, surface: Color, surface2: Color, ink: Color, ink2: Color, accent: Color,
                onAccent: Color, line: Color, eyes: Color, good: Color, warn: Color, bad: Color, isDark: Bool) {
        self.page = page
        self.surface = surface
        self.surface2 = surface2
        self.ink = ink
        self.ink2 = ink2
        self.accent = accent
        self.onAccent = onAccent
        self.line = line
        self.eyes = eyes
        self.good = good
        self.warn = warn
        self.bad = bad
        self.isDark = isDark
    }
}

// MARK: - Look

public struct Look {
    public let theme: ThemeId
    public let palette: Palette
    /// Page title (largest).
    public let title: Font
    /// Headings inside a page.
    public let heading: Font
    public let body: Font
    public let caption: Font
    /// Small section labels (sentence case, semibold).
    public let label: Font
    /// Corner radius for surfaces and buttons in this theme.
    public let radius: CGFloat
    /// The orange of "Atlas needs you" (eyes, brows). Chosen to stay visible on this theme's page.
    public let needsYou: Color

    public init(theme: ThemeId, palette: Palette, title: Font, heading: Font, body: Font, caption: Font,
                label: Font, radius: CGFloat, needsYou: Color) {
        self.theme = theme
        self.palette = palette
        self.title = title
        self.heading = heading
        self.body = body
        self.caption = caption
        self.label = label
        self.radius = radius
        self.needsYou = needsYou
    }

    /// Builds the look for a theme in light or dark.
    public static func make(theme: ThemeId, isDark: Bool) -> Look {
        let p = Look.paletteFor(theme: theme, isDark: isDark)
        let orange = isDark ? Color(atlasHex: 0xFF9F0A) : Color(atlasHex: 0xB85400)
        switch theme {
        case .notebook:
            // Headings in New York (the system serif); body in the system face.
            return Look(theme: theme, palette: p,
                        title: Font.system(.title, design: .serif, weight: .semibold),
                        heading: Font.system(.title3, design: .serif, weight: .semibold),
                        body: Font.system(.body),
                        caption: Font.system(.footnote),
                        label: Font.system(.footnote, design: .default, weight: .semibold),
                        radius: 8, needsYou: orange)
        case .halo:
            return Look(theme: theme, palette: p,
                        title: Font.system(.title2, design: .default, weight: .semibold),
                        heading: Font.system(.headline, design: .default, weight: .semibold),
                        body: Font.system(.body),
                        caption: Font.system(.footnote),
                        label: Font.system(.footnote, design: .default, weight: .semibold),
                        radius: 24, needsYou: orange)
        case .native:
            return Look(theme: theme, palette: p,
                        title: Font.system(.title, design: .default, weight: .bold),
                        heading: Font.system(.headline, design: .default, weight: .semibold),
                        body: Font.system(.body),
                        caption: Font.system(.footnote),
                        label: Font.system(.footnote, design: .default, weight: .regular),
                        radius: 14, needsYou: orange)
        case .quiet:
            return Look(theme: theme, palette: p,
                        title: Font.system(.title2, design: .default, weight: .regular),
                        heading: Font.system(.headline, design: .default, weight: .regular),
                        body: Font.system(.body),
                        caption: Font.system(.footnote),
                        label: Font.system(.footnote, design: .default, weight: .medium),
                        radius: 4, needsYou: orange)
        }
    }

    // Values: themes.css notebook dark 19-36 / light 49-66, halo 81-98 / 110-127, native 142-159 / 171-188,
    // quiet 203-226 / light block right after. Dark pages are all #000000 (Apple black).
    static func paletteFor(theme: ThemeId, isDark: Bool) -> Palette {
        func c(_ hex: UInt32, _ o: Double = 1) -> Color { return Color(atlasHex: hex, opacity: o) }
        switch (theme, isDark) {
        case (.notebook, false):
            return Palette(page: c(0xFFFFFF), surface: c(0xF1F0EC), surface2: c(0xE6E4DE),
                           ink: c(0x141414), ink2: c(0x5D5D58), accent: c(0x1D3FFF), onAccent: c(0xFFFFFF),
                           line: c(0x141414, 0.14), eyes: c(0x141414),
                           good: c(0x17702F), warn: c(0x8A5300), bad: c(0xB3261E), isDark: false)
        case (.notebook, true):
            return Palette(page: c(0x000000), surface: c(0x1C1C1E), surface2: c(0x2C2C2E),
                           ink: c(0xF5F5F7), ink2: c(0x98989F), accent: c(0x409CFF), onAccent: c(0x000000),
                           line: c(0xF5F5F7, 0.14), eyes: c(0xF5F5F7),
                           good: c(0x30D158), warn: c(0xFFD60A), bad: c(0xFF6961), isDark: true)
        case (.halo, false):
            return Palette(page: c(0xECEEF2), surface: c(0xFFFFFF), surface2: c(0xF3F4F7),
                           ink: c(0x0E0F12), ink2: c(0x555A65), accent: c(0x0E0F12), onAccent: c(0xFFFFFF),
                           line: c(0x10121C, 0.12), eyes: c(0x0E0F12),
                           good: c(0x17702F), warn: c(0x8A5300), bad: c(0xB3261E), isDark: false)
        case (.halo, true):
            return Palette(page: c(0x000000), surface: c(0x181A1F), surface2: c(0x262930),
                           ink: c(0xF2F3F5), ink2: c(0xA4A9B4), accent: c(0xF2F3F5), onAccent: c(0x0E0F12),
                           line: c(0xFFFFFF, 0.12), eyes: c(0xF2F3F5),
                           good: c(0x3DDC84), warn: c(0xFFD60A), bad: c(0xFF6961), isDark: true)
        case (.native, false):
            return Palette(page: c(0xF2F2F7), surface: c(0xFFFFFF), surface2: c(0xE5E5EA),
                           ink: c(0x000000), ink2: c(0x505055), accent: c(0x0050C8), onAccent: c(0xFFFFFF),
                           line: c(0x3C3C43, 0.2), eyes: c(0x0050C8),
                           good: c(0x17702F), warn: c(0x8A5300), bad: c(0xB3261E), isDark: false)
        case (.native, true):
            return Palette(page: c(0x000000), surface: c(0x1C1C1E), surface2: c(0x2C2C2E),
                           ink: c(0xFFFFFF), ink2: c(0xAEAEB2), accent: c(0x6BB0FF), onAccent: c(0x000000),
                           line: c(0xFFFFFF, 0.14), eyes: c(0x6BB0FF),
                           good: c(0x30D158), warn: c(0xFF9F0A), bad: c(0xFF6961), isDark: true)
        case (.quiet, false):
            return Palette(page: c(0xFFFFFF), surface: c(0xFFFFFF), surface2: c(0xF4F4F4),
                           ink: c(0x111111), ink2: c(0x5E5E5E), accent: c(0x111111), onAccent: c(0xFFFFFF),
                           line: c(0x111111, 0.14), eyes: c(0x111111),
                           good: c(0x17702F), warn: c(0x8A5300), bad: c(0xB3261E), isDark: false)
        case (.quiet, true):
            return Palette(page: c(0x000000), surface: c(0x161616), surface2: c(0x1F1F1F),
                           ink: c(0xEDEDED), ink2: c(0x9A9A9A), accent: c(0xEDEDED), onAccent: c(0x0F0F0F),
                           line: c(0xEDEDED, 0.14), eyes: c(0xEDEDED),
                           good: c(0x3DDC84), warn: c(0xFFD60A), bad: c(0xFF8A80), isDark: true)
        }
    }
}

// MARK: - Notebook index colours

/// The coloured paper tabs of Notebook (phone-glass.css 57-61): pastel for light, bright for dark.
struct IndexColor {
    let light: Color
    let bright: Color
}

let notebookIndexColors: [IndexColor] = [
    IndexColor(light: Color(atlasHex: 0xFFE95C), bright: Color(atlasHex: 0xFFD60A)),
    IndexColor(light: Color(atlasHex: 0xFFC7DC), bright: Color(atlasHex: 0xFF375F)),
    IndexColor(light: Color(atlasHex: 0xCDF2C4), bright: Color(atlasHex: 0x30D158)),
    IndexColor(light: Color(atlasHex: 0xC8DCFF), bright: Color(atlasHex: 0x409CFF)),
    IndexColor(light: Color(atlasHex: 0xBFEEE4), bright: Color(atlasHex: 0x64D2FF)),
]

// MARK: - Environment

private struct LookKey: EnvironmentKey {
    static let defaultValue: Look = Look.make(theme: .notebook, isDark: false)
}

extension EnvironmentValues {
    public var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

private struct AtlasLookModifier: ViewModifier {
    let theme: ThemeId
    let mode: ModeId
    @Environment(\.colorScheme) private var systemScheme

    private var isDark: Bool {
        switch mode {
        case .light: return false
        case .dark: return true
        case .system: return systemScheme == .dark
        }
    }

    private var preferred: ColorScheme? {
        switch mode {
        case .light: return ColorScheme.light
        case .dark: return ColorScheme.dark
        case .system: return nil
        }
    }

    func body(content: Content) -> some View {
        let look = Look.make(theme: theme, isDark: isDark)
        return content
            .environment(\.look, look)
            .tint(look.palette.accent)
            .preferredColorScheme(preferred)
    }
}

public extension View {
    /// Sets the theme and light/dark mode for everything below. `.system` follows the iPhone.
    /// Put it on the root view; read the result with `@Environment(\.look)`.
    func atlasLook(theme: ThemeId, mode: ModeId) -> some View {
        modifier(AtlasLookModifier(theme: theme, mode: mode))
    }
}
