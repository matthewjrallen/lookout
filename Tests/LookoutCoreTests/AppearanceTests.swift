import Foundation
@testable import LookoutCore
import Testing

@MainActor
struct AppearanceTests {
    @Test
    func persistsStableIdentifiersAndTheGradientPreference() throws {
        let suite = "LookoutAppearance." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = Preferences(defaults: defaults)
        for theme in ColourTheme.allCases {
            preferences.appearance.lightTheme = theme.id
            preferences.appearance.darkTheme = ColourTheme.native.id
            #expect(defaults.string(forKey: "appearance.lightTheme") == theme.id)
            #expect(Preferences(defaults: defaults).appearance.lightTheme == theme.id)
            #expect(Preferences(defaults: defaults).appearance.darkTheme == "native")
        }
        for mode in AppearanceMode.allCases {
            preferences.appearance.mode = mode
            #expect(defaults.string(forKey: "appearance.mode") == mode.id)
            #expect(Preferences(defaults: defaults).appearance.mode == mode)
        }
        preferences.appearance.gradientBackgrounds = false
        #expect(!Preferences(defaults: defaults).appearance.gradientBackgrounds)
        preferences.appearance.gradientBackgrounds = true
        #expect(Preferences(defaults: defaults).appearance.gradientBackgrounds)
    }

    @Test
    func upgradesExistingProfilesWithoutChangingTheirAppearanceOrOtherSettings() throws {
        let suite = "LookoutAppearanceUpgrade." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["/tmp/lookout-example"], forKey: "monitoredFolders")
        defaults.set(MenuBarIcon.radar.rawValue, forKey: "menuBarIcon")
        defaults.set(false, forKey: "showCount")
        defaults.set(false, forKey: "includesPreReleases")
        defaults.set(900, forKey: "remoteInterval")
        let previous = try #require(defaults.persistentDomain(forName: suite)) as NSDictionary

        let preferences = Preferences(defaults: defaults)
        #expect(preferences.appearance == AppearancePreferences())
        #expect(defaults.persistentDomain(forName: suite) as NSDictionary? == previous)

        preferences.appearance.darkTheme = ColourTheme.cinder.id
        preferences.appearance.mode = .dark
        preferences.appearance.gradientBackgrounds = false
        preferences.appearance = AppearancePreferences()
        #expect(Preferences(defaults: defaults).appearance == AppearancePreferences())
        let restored = try #require(defaults.persistentDomain(forName: suite))
        #expect(restored.filter { !$0.key.hasPrefix("appearance.") } as NSDictionary == previous)
    }

    @Test
    func fallsBackOnAnUnknownThemeOrModeIndependently() throws {
        let suite = "LookoutAppearanceFallback." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("future-theme", forKey: "appearance.theme")
        defaults.set("dark", forKey: "appearance.mode")
        defaults.set(false, forKey: "appearance.gradients")
        var appearance = Preferences(defaults: defaults).appearance
        #expect(appearance.lightTheme == "native" && appearance.darkTheme == "native")
        #expect(appearance.mode == .dark)
        #expect(!appearance.gradientBackgrounds)

        defaults.set("tidal", forKey: "appearance.theme")
        defaults.set("future-mode", forKey: "appearance.mode")
        appearance = Preferences(defaults: defaults).appearance
        #expect(appearance.lightTheme == "tidal" && appearance.darkTheme == "tidal")
        #expect(appearance.mode == .system)
    }
}
