import Foundation
@testable import LookoutCore
import Testing

@MainActor
struct RexThemesTests {
    @Test func importAndPersistIndependentSelections() throws {
        let suite = "LookoutImportedThemes." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = Preferences(defaults: defaults)
        let light = record("test-light", "Light Test", scheme: "light")
        let dark = record("test-dark", "Dark Test", scheme: "dark", useCSS: false)
        try preferences.appearance.importThemes(JSONSerialization.data(withJSONObject: [light, dark]))
        let imported = preferences.appearance.importedThemes
        #expect(imported.map(\.id) == ["rex/test-dark", "rex/test-light"])
        #expect(imported.first?[.canvas].colorSpace == .displayP3)
        #expect(imported.last?[.canvas].colorSpace == .sRGB)
        preferences.appearance.lightTheme = "rex/test-light"
        preferences.appearance.darkTheme = "rex/test-dark"
        var restored = Preferences(defaults: defaults).appearance
        #expect(restored.importedTheme(dark: false)?.scheme == .light)
        #expect(restored.importedTheme(dark: true)?.scheme == .dark)
        #expect(restored.isDark(systemIsDark: true))
        #expect(!restored.isDark(systemIsDark: false))
        restored.mode = .light
        #expect(!restored.isDark(systemIsDark: true))
        restored.mode = .dark
        #expect(restored.isDark(systemIsDark: false))
        restored.restoreDefaults()
        #expect(restored.importedThemes == imported)
        #expect(restored.lightTheme == "native" && restored.darkTheme == "native")
        preferences.appearance.removeImportedThemes()
        #expect(Preferences(defaults: defaults).appearance == AppearancePreferences())
    }

    @Test func rejectsDuplicateAndIncompleteThemes() throws {
        let sample = record("test", "Test", scheme: "light")
        let duplicate = try JSONSerialization.data(withJSONObject: [sample, sample])
        #expect(throws: ImportedTheme.ImportError.self) { try ImportedTheme.loadRexCatalogue(duplicate) }
        let partial = try JSONSerialization.data(withJSONObject: [["id": "partial", "name": "Partial", "appearance": "dark"]])
        #expect(throws: ImportedTheme.ImportError.self) { try ImportedTheme.loadRexCatalogue(partial) }
    }

    @Test func colourContrastAndSpace() throws {
        let canvas = try #require(ThemeColour(css: "3 8 11"))
        let muted = try #require(ThemeColour(css: "rgb(54 59 63 / 0.5)"))
        #expect(muted.alpha == 0.5)
        #expect(muted.contrast(against: canvas) < 4.5)
        #expect(muted.readable(on: [canvas]).contrast(against: canvas) >= 4.5)
        #expect(ThemeColour(css: "276 7 8") == nil)
        let p3 = ThemeColour(.displayP3, 1, 0, 0)
        #expect(p3.blended(with: .init(.displayP3, 0, 0, 0), amount: 0.1).colorSpace == .displayP3)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_REX_TEST_FILE"] != nil))
    func installedCatalogue() throws {
        let path = try #require(ProcessInfo.processInfo.environment["LOOKOUT_REX_TEST_FILE"])
        let catalogue = try ImportedTheme.loadRexCatalogue(Data(contentsOf: URL(fileURLWithPath: path)))
        #expect(catalogue.count == 41)
        #expect(catalogue.filter { $0.scheme == .light }.count == 14)
        #expect(catalogue.filter { $0.scheme == .dark }.count == 27)
        for theme in catalogue {
            #expect(theme[.canvas].colorSpace == .sRGB)
            let surfaces = [theme[.canvas], theme[.raised], theme[.sidebar], theme[.selected].over(theme[.canvas])]
            for source in [theme[.text], theme[.secondary]] {
                let ink = source.readable(on: surfaces)
                #expect(surfaces.allSatisfy { ink.contrast(against: $0) >= 4.5 })
            }
        }
    }

    private func record(_ id: String, _ name: String, scheme: String, useCSS: Bool = true) -> [String: Any] {
        let roles = ImportedTheme.Role.allCases
        var record: [String: Any] = ["id": id, "name": name, "appearance": scheme]
        if useCSS {
            record["cssVariables"] = Dictionary(uniqueKeysWithValues: roles.map { ("--super-" + $0.keys.css, "22 33 44") })
        } else {
            let channels: [String: Any] = ["colorSpace": "display-p3", "red": 0.52, "green": 0.34, "blue": 0.25, "alpha": 1]
            record["semantic"] = Dictionary(uniqueKeysWithValues: roles.map { ($0.keys.semantic, channels) })
        }
        return record
    }
}
