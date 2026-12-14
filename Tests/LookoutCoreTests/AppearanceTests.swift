import Foundation
@testable import LookoutCore
import Testing

@MainActor
struct AppearanceTests {
    @Test func persistsMatchingAndIndependentSelections() throws {
        let suite = "LookoutAppearance." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)

        #expect(preferences.appearance == AppearancePreferences())
        #expect(defaults.persistentDomain(forName: suite) == nil)
        preferences.appearance.family = .emberCoast
        #expect(preferences.appearance.selection(dark: false) == .emberCoast)
        #expect(preferences.appearance.selection(dark: true) == .emberCoast)
        preferences.appearance.setSeparateThemes(true, activeDark: false)
        #expect(preferences.appearance.lightTheme == .emberCoast)
        #expect(preferences.appearance.darkTheme == .emberCoast)
        preferences.appearance.darkTheme = .cobaltCurrent
        preferences.appearance.gradientBackgrounds = false
        let restored = Preferences(defaults: defaults).appearance
        #expect(restored == preferences.appearance)
        #expect(restored.isDark(systemIsDark: true))
        #expect(!restored.isDark(systemIsDark: false))
        #expect(restored.selection(dark: true) == .cobaltCurrent)
        #expect(restored.selection(dark: false) == .emberCoast)
        preferences.appearance.setSeparateThemes(false, activeDark: true)
        #expect(preferences.appearance.family == .cobaltCurrent)
        #expect(!preferences.appearance.usesSeparateThemes)
    }

    @Test func migratesStoredIdentifiersWithoutReadingSourceFiles() throws {
        let suite = "LookoutAppearanceUpgrade." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["/tmp/lookout-example"], forKey: "monitoredFolders")
        defaults.set(false, forKey: "includesPreReleases")
        defaults.set("rex/coastal-linen", forKey: "appearance.lightTheme")
        defaults.set("rex/velvet-dusk", forKey: "appearance.darkTheme")
        defaults.set(Data("old cached catalogue".utf8), forKey: "appearance.importedThemes")
        defaults.set("dark", forKey: "appearance.mode")
        defaults.set(false, forKey: "appearance.gradients")

        let appearance = Preferences(defaults: defaults).appearance
        #expect(appearance.selection(dark: false) == .emberCoast)
        #expect(appearance.selection(dark: true) == .violetFrequency)
        #expect(appearance.usesSeparateThemes)
        #expect(appearance.isDark(systemIsDark: false))
        #expect(!appearance.gradientBackgrounds)
        #expect(Preferences(defaults: defaults).appearance == appearance)
        #expect(defaults.object(forKey: "appearance.importedThemes") == nil)
        #expect(defaults.stringArray(forKey: "monitoredFolders") == ["/tmp/lookout-example"])
        #expect(!defaults.bool(forKey: "includesPreReleases"))
        let preferences = Preferences(defaults: defaults)
        preferences.appearance = AppearancePreferences()
        #expect(Preferences(defaults: defaults).appearance == AppearancePreferences())
        #expect(defaults.stringArray(forKey: "monitoredFolders") == ["/tmp/lookout-example"])
    }

    @Test func migratesOlderThemesAndFallsBackIndependently() throws {
        let suite = "LookoutAppearanceFallback." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("tidal", forKey: "appearance.theme")
        defaults.set("unknown-mode", forKey: "appearance.mode")
        let migrated = Preferences(defaults: defaults).appearance
        #expect(migrated.family == .tidalDrift)
        #expect(migrated.mode == .system)
        #expect(migrated.selection(dark: false) == .tidalDrift)
        #expect(migrated.selection(dark: true) == .tidalDrift)

        defaults.set("rex/future-palette", forKey: "appearance.lightTheme")
        defaults.set("carbon", forKey: "appearance.darkTheme")
        defaults.set(true, forKey: "appearance.usesSeparateThemes")
        let fallback = Preferences(defaults: defaults).appearance
        #expect(fallback.lightTheme == .native)
        #expect(fallback.darkTheme == .graphiteZero)
    }

    @Test(arguments: ColourTheme.allCases, [false, true])
    func contrastAndSemanticInk(_ theme: ColourTheme, dark: Bool) throws {
        if theme == .native {
            #expect(theme.palette(dark: dark) == nil)
            return
        }
        let p = try #require(theme.palette(dark: dark))
        let surfaces = [p.background, p.secondaryBackground, p.sidebar, p.raised, p.input,
                        p.selection, p.hover, p.pressed, p.gradientStart, p.gradientEnd]
        for surface in surfaces {
            for foreground in [p.text, p.secondaryText, p.mutedText, p.accentLabel] {
                #expect(foreground.contrast(against: surface) >= 4.5)
            }
            #expect(p.focus.contrast(against: surface) >= 3)
            #expect(p.border.contrast(against: surface) >= 3)
            for role in GitStatusInk.allCases {
                #expect(p.git(role).contrast(against: surface) >= 4.5)
            }
        }
        #expect(p.accentText.contrast(against: p.accent) >= 4.5)
        #expect(p.selectionText.contrast(against: p.selection) >= 4.5)
        let clean = p.git(.clean)
        let error = p.git(.conflict)
        #expect(clean.green > clean.red)
        #expect(error.red > error.green)
        #expect(p.git(.incoming).blue > p.git(.incoming).red)
    }

    @Test func emberCoastRetainsSuppliedColourPair() throws {
        let light = try #require(ColourTheme.emberCoast.palette(dark: false))
        let dark = try #require(ColourTheme.emberCoast.palette(dark: true))
        #expect(light.background == ThemeColour(hex: 0xF8F3E8))
        #expect(light.accent == ThemeColour(hex: 0x247D83))
        #expect(dark.background == ThemeColour(hex: 0x1C1517))
        #expect(dark.accent == ThemeColour(hex: 0xFF795B))
    }
}
