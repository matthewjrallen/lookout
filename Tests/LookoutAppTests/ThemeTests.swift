import AppKit
@testable import Lookout
import LookoutCore
import SwiftUI
import Testing

@MainActor
struct ThemeTests {
    @Test
    func themeIdentifiersAreStableAndUnique() {
        let ids = ColourTheme.allCases.map(\.id)
        let publishedIDs = ["native", "ember-coast", "cobalt-current", "crimson-signal", "verdant-circuit", "violet-frequency",
                            "solar-flare", "amber-relay", "tidal-drift", "rose-voltage", "graphite-zero"]
        #expect(ids == publishedIDs)
        #expect(Set(ids).count == ids.count)
    }

    @Test(arguments: ColourTheme.allCases, [false, true])
    func palettesProvideReadableTextAndRespectAccessibility(theme: ColourTheme, dark: Bool) {
        let palette = ThemePalette(theme, dark: dark)
        let reduced = ThemePalette(theme, dark: dark, reduceTransparency: true)
        let contrast = ThemePalette(theme, dark: dark, increasedContrast: true)
        let flat = ThemePalette(theme, dark: dark, gradients: false)
        #expect(palette.showsGradient == (theme != .native))
        #expect(!reduced.showsGradient && !contrast.showsGradient && !flat.showsGradient)
        #expect(contrast.usesNativeSurface)
        #expect((palette.accentTint == nil) == (theme == .native))

        var environment = EnvironmentValues()
        environment.colorScheme = dark ? .dark : .light
        let tokens = [palette.accent, palette.secondaryAccent, palette.background, palette.secondaryBackground,
                      palette.gradientStart, palette.gradientEnd, palette.card, palette.selectedRow, palette.hover,
                      palette.border, palette.primaryText, palette.secondaryText, palette.focus, palette.selectionHighlight]
        #expect(tokens.allSatisfy { $0.resolve(in: environment).opacity > 0 })
        guard theme != .native else { return }
        for background in [palette.background, palette.secondaryBackground, palette.gradientStart, palette.card, palette.selectedRow] {
            for text in [palette.primaryText, palette.secondaryText] {
                let values = [text, background].map { luminance($0.resolve(in: environment)) }.sorted()
                #expect((values[1] + 0.05) / (values[0] + 0.05) >= 4.5)
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func existingWindowsFollowAppearanceAndSystemWithoutRecreation() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let suite = "LookoutThemeWindows." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let first = makeWindow(preferences)
        let second = makeWindow(preferences)
        defer { first.close(); second.close() }
        let firstHost = first.contentViewController
        let secondHost = second.contentViewController

        for mode: AppearanceMode in [.dark, .light, .system] {
            preferences.appearance.mode = mode
            preferences.appearance.family = mode == .dark ? .verdantCircuit : .emberCoast
            for _ in 0..<25 {
                if [first, second].allSatisfy({ $0.appearance?.name == mode.windowAppearance?.name }) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            for window in [first, second] {
                #expect(window.isVisible)
                #expect(window.appearance?.name == mode.windowAppearance?.name)
                let expected = mode.windowAppearance ?? app.effectiveAppearance
                #expect(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
                        == expected.bestMatch(from: [.aqua, .darkAqua]))
            }
            #expect(first.contentViewController === firstHost)
            #expect(second.contentViewController === secondHost)
        }
    }

    private func makeWindow(_ preferences: Preferences) -> NSWindow {
        let host = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            Text("Appearance review").padding()
        })
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        return window
    }

    private func luminance(_ colour: Color.Resolved) -> Float {
        0.2126 * colour.linearRed + 0.7152 * colour.linearGreen + 0.0722 * colour.linearBlue
    }
}
