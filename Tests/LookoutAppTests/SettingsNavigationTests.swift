import AppKit
import Testing
@testable import Lookout

@MainActor
struct SettingsNavigationTests {
    @Test func categoryLabelsSymbolsAndKeywords() {
        let pages = SettingsNavigation.Page.allCases
        #expect(pages.map(\.title) == [
            "General", "Appearance", "Monitoring", "Exclusions", "Developer Tools", "Git Operations", "GitHub",
            "Branches & Stashes", "Repositories", "Keyboard Shortcuts", "Notifications", "Import & Export", "Updates"
        ])
        for page in pages {
            #expect(NSImage(systemSymbolName: page.icon.symbol, accessibilityDescription: nil) != nil)
            #expect(page.matches(page.title))
            #expect(page.matches("  "))
        }
        let searches: [(String, SettingsNavigation.Page)] = [
            (" TERMINAL ", .tools), ("stash", .branches), ("reminder", .notifications),
            ("Sparkle", .updates), ("theme", .appearance), ("remote fetch", .folders),
            ("operation history", .git), ("monitorÉd folders", .folders), ("recovery snapshot", .transfer)
        ]
        for (query, match) in searches {
            #expect(pages.filter { $0.matches(query) } == [match])
        }
        #expect(pages.filter { $0.matches("unknown preference xyz") }.isEmpty)
    }

    @Test func selectionPersistsAndProgrammaticNavigationClearsSearch() throws {
        let domain = "LookoutSettingsNavigation." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(false, forKey: "includesPreReleases")
        let navigation = SettingsNavigation(defaults: defaults)
        #expect(navigation.page == .general)
        navigation.select(.branches)
        #expect(SettingsNavigation(defaults: defaults).page == .branches)
        navigation.query = "stash"
        navigation.select(.notifications)
        #expect(navigation.query.isEmpty)
        #expect(SettingsNavigation(defaults: defaults).page == .notifications)
        #expect(!defaults.bool(forKey: "includesPreReleases"))
        defaults.set("unknown-category", forKey: "settingsSelectedCategory")
        #expect(SettingsNavigation(defaults: defaults).page == .general)
    }

    @Test func settingsFrameFitsConnectedDisplays() {
        let primary = NSRect(x: 0, y: 0, width: 1440, height: 850)
        let secondary = NSRect(x: -1024, y: 0, width: 1024, height: 738)
        let saved = NSRect(x: -1000, y: 60, width: 900, height: 650)
        let minimum = NSSize(width: 760, height: 492)
        #expect(SettingsWindow.visibleFrame(for: saved, minimum: minimum, screens: [primary, secondary], primary: primary) == saved)
        let restored = SettingsWindow.visibleFrame(for: saved, minimum: minimum, screens: [primary], primary: primary)
        #expect(primary.contains(restored))
        #expect(restored.size == saved.size)
        #expect(restored.midX == primary.midX)
        let small = NSRect(x: 1350, y: 770, width: 100, height: 90)
        let clamped = SettingsWindow.visibleFrame(for: small, minimum: minimum, screens: [primary], primary: primary)
        #expect(primary.contains(clamped))
        #expect(clamped.size == minimum)
    }
}
