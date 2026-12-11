import Foundation

public enum ColourTheme: String, CaseIterable, Identifiable, Sendable {
    case native, cinder, fern, tidal, amethyst, carbon
    case graphite, ember, phosphor, glacier, ultraviolet

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .native: "Native"
        case .cinder: "Cinder"
        case .fern: "Fern"
        case .tidal: "Tidal"
        case .amethyst: "Amethyst"
        case .carbon: "Carbon"
        case .graphite: "Graphite"
        case .ember: "Ember"
        case .phosphor: "Phosphor"
        case .glacier: "Glacier"
        case .ultraviolet: "Ultraviolet"
        }
    }
}

public enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

public struct AppearancePreferences: Equatable, Sendable {
    public var theme: ColourTheme = .native
    public var mode: AppearanceMode = .system
    public var gradientBackgrounds = true

    public init() {}

    init(defaults: UserDefaults) {
        theme = defaults.string(forKey: "appearance.theme").flatMap(ColourTheme.init(rawValue:)) ?? .native
        mode = defaults.string(forKey: "appearance.mode").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        gradientBackgrounds = defaults.object(forKey: "appearance.gradients") as? Bool ?? true
    }

    func save(to defaults: UserDefaults) {
        defaults.set(theme.rawValue, forKey: "appearance.theme")
        defaults.set(mode.rawValue, forKey: "appearance.mode")
        defaults.set(gradientBackgrounds, forKey: "appearance.gradients")
    }
}
