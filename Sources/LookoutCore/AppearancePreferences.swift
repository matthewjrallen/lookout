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
    public var lightTheme = ColourTheme.native.id
    public var darkTheme = ColourTheme.native.id
    public var mode: AppearanceMode = .system
    public var gradientBackgrounds = true
    public private(set) var importedThemes: [ImportedTheme] = []

    public init() {}

    public func isDark(systemIsDark: Bool) -> Bool {
        mode == .system ? systemIsDark : mode == .dark
    }

    public func selection(dark: Bool) -> String { dark ? darkTheme : lightTheme }

    public func importedTheme(dark: Bool) -> ImportedTheme? {
        let id = selection(dark: dark)
        return importedThemes.first { $0.id == id && $0.scheme == (dark ? .dark : .light) }
    }

    public mutating func importThemes(_ data: Data) throws {
        importedThemes = try ImportedTheme.loadRexCatalogue(data)
        validateSelections()
    }

    public mutating func removeImportedThemes() {
        importedThemes = []
        validateSelections()
    }

    public mutating func restoreDefaults() {
        lightTheme = ColourTheme.native.id
        darkTheme = ColourTheme.native.id
        mode = .system
        gradientBackgrounds = true
    }

    init(defaults: UserDefaults) {
        let legacy = defaults.string(forKey: "appearance.theme").flatMap(ColourTheme.init(rawValue:)) ?? .native
        lightTheme = defaults.string(forKey: "appearance.lightTheme") ?? legacy.id
        darkTheme = defaults.string(forKey: "appearance.darkTheme") ?? legacy.id
        mode = defaults.string(forKey: "appearance.mode").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        gradientBackgrounds = defaults.object(forKey: "appearance.gradients") as? Bool ?? true
        if let data = defaults.data(forKey: "appearance.importedThemes"),
           let decoded = try? JSONDecoder().decode([ImportedTheme].self, from: data),
           ImportedTheme.validCatalogue(decoded) {
            importedThemes = decoded
        }
        validateSelections()
    }

    private mutating func validateSelections() {
        if ColourTheme(rawValue: lightTheme) == nil && importedTheme(dark: false) == nil { lightTheme = ColourTheme.native.id }
        if ColourTheme(rawValue: darkTheme) == nil && importedTheme(dark: true) == nil { darkTheme = ColourTheme.native.id }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(lightTheme, forKey: "appearance.lightTheme")
        defaults.set(darkTheme, forKey: "appearance.darkTheme")
        defaults.set(mode.rawValue, forKey: "appearance.mode")
        defaults.set(gradientBackgrounds, forKey: "appearance.gradients")
        defaults.set(importedThemes.isEmpty ? nil : try? JSONEncoder().encode(importedThemes), forKey: "appearance.importedThemes")
    }
}
