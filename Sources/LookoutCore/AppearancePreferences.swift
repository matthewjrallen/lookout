import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public struct AppearancePreferences: Codable, Equatable, Sendable {
    public var family: ColourTheme = .native
    public var lightTheme: ColourTheme = .native
    public var darkTheme: ColourTheme = .native
    public var usesSeparateThemes = false
    public var mode: AppearanceMode = .system
    public var gradientBackgrounds = true

    public init() {}

    public func isDark(systemIsDark: Bool) -> Bool {
        mode == .system ? systemIsDark : mode == .dark
    }

    public func selection(dark: Bool) -> ColourTheme {
        usesSeparateThemes ? (dark ? darkTheme : lightTheme) : family
    }

    public mutating func setSeparateThemes(_ separate: Bool, activeDark: Bool) {
        guard usesSeparateThemes != separate else { return }
        if separate {
            lightTheme = family
            darkTheme = family
        } else {
            family = selection(dark: activeDark)
        }
        usesSeparateThemes = separate
    }

    init(defaults: UserDefaults) {
        let oldSingle = defaults.string(forKey: "appearance.theme")
        let savedLight = defaults.string(forKey: "appearance.lightTheme")
        let savedDark = defaults.string(forKey: "appearance.darkTheme")
        let savedFamily = defaults.string(forKey: "appearance.family")
        mode = defaults.string(forKey: "appearance.mode").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        gradientBackgrounds = defaults.object(forKey: "appearance.gradients") as? Bool ?? true
        lightTheme = Self.migrate(savedLight ?? savedFamily ?? oldSingle)
        darkTheme = Self.migrate(savedDark ?? savedFamily ?? oldSingle)
        let oldSplit = lightTheme != darkTheme
        usesSeparateThemes = defaults.object(forKey: "appearance.usesSeparateThemes") as? Bool ?? oldSplit
        family = savedFamily.map { Self.migrate($0) } ?? (mode == .dark ? darkTheme : lightTheme)

        let hasOldCatalogue = defaults.object(forKey: "appearance.importedThemes") != nil
        if hasOldCatalogue || (savedFamily == nil && (savedLight != nil || savedDark != nil || oldSingle != nil)) {
            save(to: defaults)
            if hasOldCatalogue { defaults.removeObject(forKey: "appearance.importedThemes") }
        }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(family.id, forKey: "appearance.family")
        defaults.set(lightTheme.id, forKey: "appearance.lightTheme")
        defaults.set(darkTheme.id, forKey: "appearance.darkTheme")
        defaults.set(usesSeparateThemes, forKey: "appearance.usesSeparateThemes")
        defaults.set(mode.rawValue, forKey: "appearance.mode")
        defaults.set(gradientBackgrounds, forKey: "appearance.gradients")
    }

    static func migrate(_ id: String?) -> ColourTheme {
        guard let id else { return .native }
        if let theme = ColourTheme(rawValue: id) { return theme }
        return switch id {
        case "cinder", "ember", "rex/cinder-peak", "rex/coastal-linen", "rex/charcoal-atelier": .emberCoast
        case "glacier", "rex/alpine-milk", "rex/cobalt-foundry", "rex/ink-meridian", "rex/ivory-gallery",
             "rex/merino-dark", "rex/merino-light", "rex/midnight-tundra", "rex/porcelain-morning": .cobaltCurrent
        case "rex/newsprint-fog", "rex/oxblood-library", "rex/static-noir": .crimsonSignal
        case "fern", "phosphor", "rex/glacier-mint", "rex/juniper-smoke", "rex/misty-forest", "rex/moss-cathedral",
             "rex/orchard-breeze", "rex/phosphor-archive", "rex/polar-aurora": .verdantCircuit
        case "amethyst", "ultraviolet", "rex/lavender-postcard", "rex/velvet-dusk", "rex/whitby-bay": .violetFrequency
        case "rex/buttercream-diner", "rex/cathode-amber", "rex/saffron-nightfall", "rex/sunlit-parchment": .solarFlare
        case "rex/ember-hollow", "rex/peach-veranda", "rex/roasted-umber",
             "rex/sonoran-dusk", "rex/terracotta-noon": .amberRelay
        case "tidal", "rex/abyssal-trench", "rex/basalt-shore", "rex/petrol-lagoon": .tidalDrift
        case "rex/heliotrope-haze", "rex/neon-arcade", "rex/nocturne-rose": .roseVoltage
        case "carbon", "graphite", "rex/silver-point-dark", "rex/silver-point-light": .graphiteZero
        default: .native
        }
    }
}
