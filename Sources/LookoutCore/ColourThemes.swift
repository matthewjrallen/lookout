import Foundation

public enum ColourTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case native
    case emberCoast = "ember-coast"
    case cobaltCurrent = "cobalt-current"
    case crimsonSignal = "crimson-signal"
    case verdantCircuit = "verdant-circuit"
    case violetFrequency = "violet-frequency"
    case solarFlare = "solar-flare"
    case amberRelay = "amber-relay"
    case tidalDrift = "tidal-drift"
    case roseVoltage = "rose-voltage"
    case graphiteZero = "graphite-zero"

    public var id: String { rawValue }
    public var title: String { rawValue.split(separator: "-").map { $0.capitalized }.joined(separator: " ") }

    public func palette(dark: Bool) -> ThemeColours? {
        Self.catalogue[self].map { dark ? $0.dark : $0.light }
    }

    private static let catalogue: [Self: (light: ThemeColours, dark: ThemeColours)] = [
        .emberCoast: (
            .init(0xF8F3E8, 0xFFFCF5, 0x393E43, 0x247D83),
            .init(0x1C1517, 0x302225, 0xEAD7D0, 0xFF795B, dark: true)
        ),
        .cobaltCurrent: (
            .init(0xEEF4FF, 0xFFFFFF, 0x233653, 0x245BC7),
            .init(0x101827, 0x1B2B44, 0xE1EBFF, 0x5595FF, dark: true)
        ),
        .crimsonSignal: (
            .init(0xFFF0F3, 0xFFFAFB, 0x522631, 0xC82D4F),
            .init(0x201317, 0x382027, 0xF7DEE3, 0xFF5278, dark: true)
        ),
        .verdantCircuit: (
            .init(0xEDF9F0, 0xFAFFFB, 0x214636, 0x16804C),
            .init(0x101D18, 0x1B3327, 0xDBF4E5, 0x48E59A, dark: true)
        ),
        .violetFrequency: (
            .init(0xF4EEFF, 0xFDFBFF, 0x3E2A5D, 0x793DCC),
            .init(0x181326, 0x2C2244, 0xEEE4FF, 0xB68AFF, dark: true)
        ),
        .solarFlare: (
            .init(0xFFF8DF, 0xFFFEF6, 0x50421F, 0x8A6500),
            .init(0x201C10, 0x352D18, 0xF9EDC9, 0xFFD447, dark: true)
        ),
        .amberRelay: (
            .init(0xFFF2E5, 0xFFFCF8, 0x593921, 0xB7520E),
            .init(0x231910, 0x38291C, 0xFFE6D2, 0xFF9A45, dark: true)
        ),
        .tidalDrift: (
            .init(0xE9F9F9, 0xFAFFFF, 0x21454C, 0x087D82),
            .init(0x101F24, 0x19343B, 0xD9F6F6, 0x35D9D0, dark: true)
        ),
        .roseVoltage: (
            .init(0xFDEFF8, 0xFFFAFD, 0x532C49, 0xB52A83),
            .init(0x231525, 0x3C2540, 0xFFE1F2, 0xF778CE, dark: true)
        ),
        .graphiteZero: (
            .init(0xF0F2F5, 0xFCFDFE, 0x303743, 0x526174),
            .init(0x15171B, 0x252930, 0xE4E8EE, 0xC3CEDD, dark: true)
        )
    ]
}

public struct ThemeColour: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(hex: UInt32) {
        self.init(Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255, Double(hex & 255) / 255)
    }

    private init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public func blended(with other: Self, amount: Double) -> Self {
        .init(red + (other.red - red) * amount, green + (other.green - green) * amount, blue + (other.blue - blue) * amount)
    }

    public func contrast(against background: Self) -> Double {
        let a = luminance
        let b = background.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func readable(on surfaces: [Self], minimum: Double = 4.5) -> Self {
        func score(_ colour: Self) -> Double { surfaces.map { colour.contrast(against: $0) }.min() ?? minimum }
        if score(self) >= minimum { return self }
        let white = Self(hex: 0xFFFFFF)
        let black = Self(hex: 0)
        let endpoint = score(white) > score(black) ? white : black
        for step in 1...64 {
            let candidate = blended(with: endpoint, amount: Double(step) / 64)
            if score(candidate) >= minimum { return candidate }
        }
        return endpoint
    }

    private var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

public enum GitStatusInk: CaseIterable, Hashable, Sendable {
    case clean, incoming, outgoing, modified, conflict, unknown

    private func base(dark: Bool) -> ThemeColour {
        let hex: UInt32
        switch self {
        case .clean: hex = dark ? 0x74DDA5 : 0x17663C
        case .incoming: hex = dark ? 0x83BBFF : 0x214E9B
        case .outgoing: hex = dark ? 0xCAA4FF : 0x674199
        case .modified: hex = dark ? 0xFFBD78 : 0x8A4D16
        case .conflict: hex = dark ? 0xFFA0A9 : 0xA52C43
        case .unknown: hex = dark ? 0xB8C0CB : 0x525B69
        }
        return ThemeColour(hex: hex)
    }

    func colour(dark: Bool, surfaces: [ThemeColour]) -> ThemeColour {
        base(dark: dark).readable(on: surfaces)
    }
}

public struct ThemeColours: Sendable {
    public let background, surface, text, accent: ThemeColour
    public let secondaryBackground, sidebar, raised, input: ThemeColour
    public let secondaryText, mutedText, accentText, accentLabel: ThemeColour
    public let selection, selectionText, hover, pressed: ThemeColour
    public let border, divider, focus, gradientStart, gradientEnd: ThemeColour
    private let gitInks: [GitStatusInk: ThemeColour]

    init(_ canvas: UInt32, _ panel: UInt32, _ ink: UInt32, _ tint: UInt32, dark: Bool = false) {
        let base = ThemeColour(hex: canvas)
        let panel = ThemeColour(hex: panel)
        let ink = ThemeColour(hex: ink)
        let accent = ThemeColour(hex: tint)

        background = base
        surface = panel
        text = ink
        self.accent = accent
        secondaryBackground = base.blended(with: panel, amount: 0.66)
        sidebar = base.blended(with: dark ? panel : accent, amount: dark ? 0.5 : 0.055)
        raised = panel
        input = panel.blended(with: base, amount: 0.22)
        gradientStart = base.blended(with: panel, amount: dark ? 0.32 : 0.26)
        gradientEnd = base.blended(with: accent, amount: dark ? 0.045 : 0.033)
        selection = panel.blended(with: accent, amount: dark ? 0.17 : 0.12)
        hover = base.blended(with: accent, amount: dark ? 0.09 : 0.065)
        pressed = panel.blended(with: accent, amount: dark ? 0.20 : 0.15)

        let surfaces = [base, panel, secondaryBackground, sidebar, input, gradientStart, gradientEnd, selection, hover, pressed]
        secondaryText = ink.blended(with: base, amount: 0.24).readable(on: surfaces)
        mutedText = ink.blended(with: base, amount: 0.38).readable(on: surfaces)
        accentText = base.readable(on: [accent])
        accentLabel = accent.readable(on: surfaces)
        selectionText = ink.readable(on: [selection])
        border = ink.blended(with: panel, amount: 0.43).readable(on: surfaces, minimum: 3)
        divider = panel.blended(with: ink, amount: 0.18)
        focus = accent.readable(on: surfaces, minimum: 3)
        gitInks = Dictionary(uniqueKeysWithValues: GitStatusInk.allCases.map { ($0, $0.colour(dark: dark, surfaces: surfaces)) })
    }

    public func git(_ ink: GitStatusInk) -> ThemeColour { gitInks[ink] ?? secondaryText }
}
