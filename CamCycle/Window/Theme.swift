import SwiftUI

/// The colours of one appearance. Every colour in the window is read from
/// the palette in the environment; nothing else in the UI names a colour, so
/// the dark and light looks cannot drift apart control by control.
struct Palette {
    let rail: Color
    let sidebar: Color
    let content: Color
    let card: Color
    let cardBorder: Color
    let hover: Color
    let selected: Color
    let control: Color
    let accent: Color
    let accentHover: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let success: Color
    let warning: Color
    let danger: Color
    let previewBackground: Color
}

/// Design tokens: two palettes, and the spacing, radii and type the panes
/// share. Kept in one file so a change in rhythm is a change in one place.
enum Theme {

    static let dark = Palette(
        rail: Color(hex: 0x1e1f22), sidebar: Color(hex: 0x2b2d31), content: Color(hex: 0x313338),
        card: Color(hex: 0x2b2d31), cardBorder: Color(hex: 0x1e1f22),
        hover: Color(hex: 0x35373c), selected: Color(hex: 0x404249), control: Color(hex: 0x1e1f22),
        accent: Color(hex: 0x5865f2), accentHover: Color(hex: 0x4752c4),
        textPrimary: Color(hex: 0xf2f3f5), textSecondary: Color(hex: 0xb5bac1), textMuted: Color(hex: 0x949ba4),
        success: Color(hex: 0x23a55a), warning: Color(hex: 0xf0b232), danger: Color(hex: 0xf23f43),
        previewBackground: Color(hex: 0x000000))

    static let light = Palette(
        rail: Color(hex: 0xe3e5e8), sidebar: Color(hex: 0xf2f3f5), content: Color(hex: 0xffffff),
        card: Color(hex: 0xf2f3f5), cardBorder: Color(hex: 0xe3e5e8),
        hover: Color(hex: 0xe3e5e8), selected: Color(hex: 0xd7d9dc), control: Color(hex: 0xffffff),
        accent: Color(hex: 0x5865f2), accentHover: Color(hex: 0x4752c4),
        textPrimary: Color(hex: 0x313338), textSecondary: Color(hex: 0x4e5058), textMuted: Color(hex: 0x5c5e66),
        success: Color(hex: 0x248046), warning: Color(hex: 0xc48a00), danger: Color(hex: 0xda373c),
        previewBackground: Color(hex: 0x000000))

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let control: CGFloat = 6
        static let card: CGFloat = 8
        static let preview: CGFloat = 12
        static let pill: CGFloat = 999
    }

    enum Typography {
        static let title = Font.system(size: 20, weight: .bold)
        /// Rendered uppercase with 0.6 pt tracking by `GroupHeader`.
        static let groupHeader = Font.system(size: 11, weight: .semibold)
        static let cardTitle = Font.system(size: 14, weight: .semibold)
        static let body = Font.system(size: 13)
        static let secondary = Font.system(size: 12)
        static let caption = Font.system(size: 11)
        static let kbd = Font.system(size: 11, weight: .semibold, design: .monospaced)
        static let value = Font.system(size: 12).monospacedDigit()
    }

    /// Layout constants that several views must agree on.
    enum Layout {
        static let sidebarWidth: CGFloat = 220
        /// Room for the traffic lights, which sit over the sidebar.
        static let titleBarInset: CGFloat = 38
        static let contentMaxWidth: CGFloat = 900
        static let collapsedPreviewHeight: CGFloat = 36
        static let minimumPreviewHeight: CGFloat = 180
    }

    /// The one animation the window uses. Nil under Reduce Motion, which
    /// SwiftUI treats as "change without animating".
    static func motion(reduce: Bool) -> Animation? {
        reduce ? nil : .easeOut(duration: 0.15)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Theme.dark
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    /// `0xRRGGBB` in sRGB.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1)
    }
}
