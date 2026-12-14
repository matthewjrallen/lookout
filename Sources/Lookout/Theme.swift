import AppKit
import LookoutCore
import SwiftUI

struct ThemePalette {
    let isNative: Bool
    let increasedContrast: Bool
    let reduceTransparency: Bool
    let showsGradient: Bool
    let accent: Color
    let secondaryAccent: Color
    let background: Color
    let secondaryBackground: Color
    let gradientStart: Color
    let gradientEnd: Color
    let card: Color
    let selectedRow: Color
    let hover: Color
    let border: Color
    let primaryText: Color
    let secondaryText: Color
    let focus: Color
    let selectionHighlight: Color

    var usesNativeSurface: Bool { isNative || increasedContrast }
    var accentTint: Color? { isNative ? nil : accent }

    init(_ theme: ColourTheme = .native, dark: Bool = false, increasedContrast: Bool = false,
         reduceTransparency: Bool = false, gradients: Bool = true, imported: ImportedTheme? = nil) {
        isNative = theme == .native && imported == nil
        self.increasedContrast = increasedContrast
        self.reduceTransparency = reduceTransparency
        if let imported, !increasedContrast {
            let base = imported[.canvas]
            let sidebar = imported[.sidebar]
            let raised = imported[.raised]
            let picked = imported[.selected].over(base)
            let hoverSurface = imported[.hover].over(base)
            let tinted = base.blended(with: imported[.accent], amount: 0.055)
            showsGradient = gradients && !reduceTransparency
            let surfaces = [base, sidebar, raised, imported[.surface], picked, hoverSurface]
                + (showsGradient ? [tinted] : [])
            let ink = imported[.text].readable(on: surfaces)
            let accentInk = imported[.accent].readable(on: surfaces, minimum: 3)
            accent = Color(token: accentInk)
            secondaryAccent = Color(token: imported[.accent].readable(on: surfaces))
            background = Color(token: base)
            secondaryBackground = Color(token: sidebar)
            gradientStart = Color(token: tinted)
            gradientEnd = background
            card = Color(token: raised)
            selectedRow = Color(token: picked)
            hover = Color(token: hoverSurface)
            border = Color(token: imported[.stroke])
            primaryText = Color(token: ink)
            secondaryText = Color(token: imported[.secondary].readable(on: surfaces))
            focus = Color(token: imported[.focus].readable(on: surfaces, minimum: 3))
            selectionHighlight = focus
            return
        }
        let colours = theme.colours(dark: dark)
        let surfaces = increasedContrast ? nil : colours
        showsGradient = gradients && !reduceTransparency && surfaces != nil
        accent = colours?.accent ?? Color(nsColor: .controlAccentColor)
        secondaryAccent = accent.opacity(increasedContrast ? 1 : 0.85)
        background = surfaces?.background ?? Color(nsColor: .windowBackgroundColor)
        secondaryBackground = surfaces?.sidebar ?? Color(nsColor: .controlBackgroundColor)
        gradientStart = surfaces?.highlight ?? background
        gradientEnd = background
        card = surfaces?.card ?? Color(nsColor: .controlBackgroundColor)
        selectedRow = surfaces?.selection ?? accent.opacity(increasedContrast ? 0.27 : 0.19)
        hover = surfaces?.highlight ?? Color.primary.opacity(0.10)
        border = surfaces == nil ? Color(nsColor: .separatorColor) : accent.opacity(0.24)
        primaryText = surfaces == nil ? .primary : Color(hex: dark ? 0xF2EEF5 : 0x21242A)
        secondaryText = surfaces == nil ? .secondary : Color(hex: dark ? 0xC1BBC8 : 0x535964)
        focus = accent.opacity(increasedContrast ? 1 : 0.82)
        selectionHighlight = accent.opacity(increasedContrast ? 1 : 0.62)
    }
}

private struct ThemeColours {
    let accent: Color
    let highlight: Color
    let card: Color
    let background: Color
    let sidebar: Color
    let selection: Color

    init(_ accent: UInt32, _ highlight: UInt32, _ card: UInt32, _ background: UInt32, _ sidebar: UInt32, _ selection: UInt32) {
        self.accent = Color(hex: accent)
        self.highlight = Color(hex: highlight)
        self.card = Color(hex: card)
        self.background = Color(hex: background)
        self.sidebar = Color(hex: sidebar)
        self.selection = Color(hex: selection)
    }

    init(relayAccent: UInt32, surface: UInt32, dark: Bool) {
        accent = Color(hex: relayAccent)
        background = Color(hex: surface)
        // Relay supplies an ink and a surface in each scheme. Derive the remaining surfaces from those values.
        highlight = Color(hex: surface, mixedWith: relayAccent, amount: dark ? 0.13 : 0.10)
        card = Color(hex: surface, mixedWith: relayAccent, amount: dark ? 0.20 : 0.055)
        sidebar = Color(hex: surface, mixedWith: relayAccent, amount: dark ? 0.08 : 0.07)
        selection = Color(hex: surface, mixedWith: relayAccent, amount: dark ? 0.28 : 0.18)
    }
}

private extension ColourTheme {
    func colours(dark: Bool) -> ThemeColours? {
        switch (self, dark) {
        case (.native, _): nil
        case (.cinder, true): ThemeColours(0xF38D61, 0x281A16, 0x32221D, 0x100D0C, 0x211713, 0x41291F)
        case (.fern, true): ThemeColours(0x64DB98, 0x162D23, 0x20382C, 0x0B1511, 0x12251D, 0x234332)
        case (.tidal, true): ThemeColours(0x69BFF5, 0x192D40, 0x20384C, 0x0B121C, 0x142434, 0x254057)
        case (.amethyst, true): ThemeColours(0xD4A0F7, 0x30203B, 0x382642, 0x100C17, 0x22182D, 0x412B50)
        case (.carbon, true): ThemeColours(0xBFC4CF, 0x27292F, 0x303238, 0x101114, 0x1F2126, 0x393C44)
        case (.cinder, false): ThemeColours(0x9C3B19, 0xF3E5DE, 0xFBF5F1, 0xFBF9F7, 0xF3EAE5, 0xEDDBD0)
        case (.fern, false): ThemeColours(0x196741, 0xE4F0E8, 0xF1F8F3, 0xF8FBF9, 0xE8F1EB, 0xD6E9DC)
        case (.tidal, false): ThemeColours(0x17618E, 0xE3EEF6, 0xF1F7FC, 0xF8FAFC, 0xE8F0F6, 0xD8E8F4)
        case (.amethyst, false): ThemeColours(0x753C9D, 0xECE3F3, 0xF7F1FA, 0xFBF9FC, 0xEEE8F4, 0xE6D9F0)
        case (.carbon, false): ThemeColours(0x505A6B, 0xE9EBEF, 0xF4F5F7, 0xFAFAFB, 0xEDEFF2, 0xDEE2E8)
        case (.graphite, _): ThemeColours(relayAccent: dark ? 0xABB5C2 : 0x505866, surface: dark ? 0x1B1B1D : 0xFBFAF8, dark: dark)
        case (.ember, _): ThemeColours(relayAccent: dark ? 0xF0AB87 : 0x9C4629, surface: dark ? 0x211C1A : 0xFCF8F4, dark: dark)
        case (.phosphor, _): ThemeColours(relayAccent: dark ? 0x98CCAA : 0x30664B, surface: dark ? 0x19201C : 0xF7FAF6, dark: dark)
        case (.glacier, _): ThemeColours(relayAccent: dark ? 0x9AC7EF : 0x2B5F89, surface: dark ? 0x18202A : 0xF6F9FC, dark: dark)
        case (.ultraviolet, _): ThemeColours(relayAccent: dark ? 0xC6ACF2 : 0x654492, surface: dark ? 0x201C2A : 0xF9F7FD, dark: dark)
        }
    }
}

private extension Color {
    init(token: ThemeColour) {
        self.init(token.colorSpace == .displayP3 ? .displayP3 : .sRGB, red: token.red, green: token.green,
                  blue: token.blue, opacity: token.alpha)
    }

    init(hex: UInt32, mixedWith other: UInt32 = 0, amount: Double = 0) {
        func channel(_ shift: Int) -> Double {
            let base = Double(hex >> shift & 255)
            let mix = Double(other >> shift & 255)
            return (base + (mix - base) * amount) / 255
        }
        self.init(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }
}

private enum ThemePaletteKey: EnvironmentKey {
    static let defaultValue = ThemePalette()
}

extension EnvironmentValues {
    var themePalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}

struct ThemedScene<Content: View>: View {
    let preferences: Preferences
    var blendsTitleBar = false
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let appearance = preferences.appearance
        let dark = appearance.isDark(systemIsDark: scheme == .dark)
        let legacy = ColourTheme(rawValue: appearance.selection(dark: dark)) ?? .native
        let palette = ThemePalette(legacy, dark: dark,
                                   increasedContrast: contrast == .increased, reduceTransparency: reduceTransparency,
                                   gradients: appearance.gradientBackgrounds, imported: appearance.importedTheme(dark: dark))
        content
            .tint(palette.accentTint)
            .environment(\.themePalette, palette)
            .foregroundStyle(palette.primaryText, palette.secondaryText)
            .background {
                if !palette.usesNativeSurface { ThemeBackground(palette: palette) }
            }
            .background {
                WindowAppearance(mode: appearance.mode, blendsTitleBar: blendsTitleBar,
                                 titleBarColour: palette.usesNativeSurface ? nil : NSColor(palette.gradientStart))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

extension AppearanceMode {
    var windowAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

private struct WindowAppearance: NSViewRepresentable {
    let mode: AppearanceMode
    let blendsTitleBar: Bool
    let titleBarColour: NSColor?

    func makeNSView(context: Context) -> AppearanceView { AppearanceView() }

    func updateNSView(_ view: AppearanceView, context: Context) {
        view.mode = mode
        view.blendsTitleBar = blendsTitleBar
        view.titleBarColour = titleBarColour
        view.applyAppearance()
    }

    final class AppearanceView: NSView {
        var mode: AppearanceMode = .system
        var blendsTitleBar = false
        var titleBarColour: NSColor?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
        }

        func applyAppearance() {
            guard let window else { return }
            let appearance = mode.windowAppearance
            if window.appearance?.name != appearance?.name { window.appearance = appearance }
            if blendsTitleBar {
                window.titlebarAppearsTransparent = titleBarColour != nil
                let colour = titleBarColour ?? .windowBackgroundColor
                if window.backgroundColor != colour { window.backgroundColor = colour }
            }
        }
    }
}

struct ThemeBackground: View {
    let palette: ThemePalette
    var transparentNative = false

    var body: some View {
        if palette.showsGradient {
            LinearGradient(colors: [palette.gradientStart, palette.gradientEnd],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else if !transparentNative || !palette.usesNativeSurface || palette.reduceTransparency {
            palette.background
        }
    }
}

struct ThemeDivider: View {
    @Environment(\.themePalette) private var palette
    @Environment(\.displayScale) private var scale

    var body: some View {
        if palette.usesNativeSurface { Divider() }
        else { Rectangle().fill(palette.border).frame(height: 1 / scale).accessibilityHidden(true) }
    }
}

struct ThemeRowBackground: ViewModifier {
    let selected: Bool
    var base: Color = .clear
    var cornerRadius: CGFloat = 7
    @Environment(\.themePalette) private var palette
    @ViewState<Bool> private var hovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        content
            .background {
                shape.fill(selected ? palette.selectedRow : hovered ? palette.hover : base)
                if selected && (!palette.isNative || palette.increasedContrast) {
                    shape.strokeBorder(palette.selectionHighlight, lineWidth: palette.increasedContrast ? 2 : 1)
                }
            }
            .onHover { hovered = $0 }
    }
}

struct InspectorRowBackground: ViewModifier {
    let selected: Bool
    @Environment(\.themePalette) private var palette
    @ViewState<Bool> private var hovered = false

    func body(content: Content) -> some View {
        content
            .onHover { hovered = $0 }
            .listRowBackground(Group {
                if !palette.usesNativeSurface {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(selected ? palette.selectedRow : hovered ? palette.hover : .clear)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(palette.selectionHighlight)
                            }
                        }
                }
            })
    }
}
