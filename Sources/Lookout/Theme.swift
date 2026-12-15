import AppKit
import LookoutCore
import SwiftUI

struct ThemePalette {
    let isNative: Bool
    let increasedContrast: Bool
    let reduceTransparency: Bool
    let status: StatusAccessibility
    private let dark: Bool
    private let colours: ThemeColours?
    private let gradients: Bool

    var usesNativeSurface: Bool { colours == nil }
    var showsGradient: Bool { gradients && !reduceTransparency && colours != nil }
    var accentTint: Color? { colours.map { Color(token: $0.accent) } }
    var accent: Color { accentTint ?? Color(nsColor: .controlAccentColor) }
    var accentText: Color { colours.map { Color(token: $0.accentText) } ?? .white }
    var secondaryAccent: Color { colours.map { Color(token: $0.accentLabel) } ?? accent }
    var background: Color { colours.map { Color(token: $0.background) } ?? Color(nsColor: .windowBackgroundColor) }
    var secondaryBackground: Color { colours.map { Color(token: $0.sidebar) } ?? Color(nsColor: .controlBackgroundColor) }
    var gradientStart: Color { colours.map { Color(token: $0.gradientStart) } ?? background }
    var gradientEnd: Color { colours.map { Color(token: $0.gradientEnd) } ?? background }
    var card: Color { colours.map { Color(token: $0.raised) } ?? Color(nsColor: .controlBackgroundColor) }
    var input: Color { colours.map { Color(token: $0.input) } ?? card }
    var selectedRow: Color { colours.map { Color(token: $0.selection) } ?? accent.opacity(increasedContrast ? 0.27 : 0.19) }
    var selectedText: Color { colours.map { Color(token: $0.selectionText) } ?? .primary }
    var hover: Color { colours.map { Color(token: $0.hover) } ?? Color.primary.opacity(0.10) }
    var pressed: Color { colours.map { Color(token: $0.pressed) } ?? accent.opacity(0.22) }
    var border: Color { colours.map { Color(token: $0.border) } ?? Color(nsColor: .separatorColor) }
    var divider: Color { colours.map { Color(token: $0.divider) } ?? border }
    var primaryText: Color { colours.map { Color(token: $0.text) } ?? .primary }
    var secondaryText: Color { colours.map { Color(token: $0.secondaryText) } ?? .secondary }
    var mutedText: Color { colours.map { Color(token: $0.mutedText) } ?? .secondary }
    var focus: Color { colours.map { Color(token: $0.focus) } ?? accent }
    var selectionHighlight: Color { focus }

    init(_ theme: ColourTheme = .native, dark: Bool = false, increasedContrast: Bool = false,
         reduceTransparency: Bool = false, gradients: Bool = true, status: StatusAccessibility = .init()) {
        isNative = theme == .native
        self.dark = dark
        self.status = status
        self.increasedContrast = increasedContrast
        self.reduceTransparency = reduceTransparency
        self.gradients = gradients
        colours = increasedContrast ? nil : theme.palette(dark: dark)
    }

    func git(_ role: GitStatusInk) -> Color {
        if status.palette != .standard {
            let colours: [String]
            switch status.palette {
            case .redGreen:
                colours = dark ? ["75D7EE", "9ABCFF", "D3A7FF", "F8D081", "FF9B69", "D4D9E1"]
                               : ["005B6C", "193E97", "631F86", "765100", "9D3400", "444B55"]
            case .blueYellow:
                colours = dark ? ["92E5B6", "C9F0FF", "F0A7EF", "F3C4A6", "FF8A9B", "E0E0E0"]
                               : ["075B39", "134D5D", "862772", "633D2D", "A12B47", "444444"]
            default:
                colours = dark ? ["8FFFD0", "A0D1FF", "E1BDFC", "FFE291", "FFB3BA", "F4F4F4"]
                               : ["005039", "00467D", "5D1C7A", "614000", "96152E", "262626"]
            }
            let index = GitStatusInk.allCases.firstIndex(of: role) ?? 0
            if let ink = Color(repositoryHex: colours[index]) { return ink }
        }
        if let colours { return Color(token: colours.git(role)) }
        switch role {
        case .clean: return .green
        case .incoming: return .blue
        case .outgoing: return .purple
        case .modified: return .orange
        case .conflict: return .red
        case .unknown: return .secondary
        }
    }
}

private extension Color {
    init(token: ThemeColour) {
        self.init(.sRGB, red: token.red, green: token.green, blue: token.blue)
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
        let palette = ThemePalette(appearance.selection(dark: dark), dark: dark,
                                   increasedContrast: contrast == .increased, reduceTransparency: reduceTransparency,
                                   gradients: appearance.gradientBackgrounds, status: preferences.statusAccessibility)
        content
            .tint(palette.accentTint)
            .environment(\.themePalette, palette)
            .foregroundStyle(palette.primaryText, palette.secondaryText)
            .background {
                if !palette.usesNativeSurface { ThemeBackground(palette: palette) }
            }
            .background {
                WindowAppearance(mode: appearance.mode, blendsTitleBar: blendsTitleBar,
                                 titleBarColour: palette.usesNativeSurface ? nil : NSColor(palette.showsGradient ? palette.gradientStart : palette.background))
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
        else { Rectangle().fill(palette.divider).frame(height: 1 / scale).accessibilityHidden(true) }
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

extension View {
    func themedProminentButton(destructive: Bool = false) -> some View {
        modifier(ThemedProminentButton(destructive: destructive))
    }
}

private struct ThemedProminentButton: ViewModifier {
    let destructive: Bool
    @Environment(\.themePalette) private var palette

    func body(content: Content) -> some View {
        if palette.usesNativeSurface || destructive {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(AccentButtonStyle(palette: palette))
        }
    }
}

private struct AccentButtonStyle: ButtonStyle {
    let palette: ThemePalette
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        return configuration.label
            .fontWeight(.medium)
            .foregroundStyle(enabled ? (pressed ? palette.primaryText : palette.accentText) : palette.mutedText)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(enabled ? (pressed ? palette.pressed : palette.accent) : palette.input,
                        in: .rect(cornerRadius: 6))
    }
}

// Small controls embedded in rows still need a visible hit area and keyboard focus.
struct CompactActionStyle: ButtonStyle {
    @Environment(\.themePalette) private var palette
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .contentShape(RoundedRectangle(cornerRadius: 5))
            .modifier(ThemeRowBackground(selected: false, base: palette.input, cornerRadius: 5))
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 5)
                if configuration.isPressed { shape.fill(palette.pressed.opacity(0.35)).allowsHitTesting(false) }
                if focused { shape.strokeBorder(palette.selectionHighlight).allowsHitTesting(false) }
            }
            .opacity(enabled ? 1 : 0.55)
    }
}
