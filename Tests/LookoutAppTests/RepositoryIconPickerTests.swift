import AppKit
import LookoutCore
import SwiftUI
import Testing
@testable import Lookout

@MainActor
struct RepositoryIconPickerTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func rendersLightAndDarkWithRecommendedAndSelectedIcons() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let key = "Lookout.IconPicker." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        let root = FileManager.default.temporaryDirectory.appending(path: key, directoryHint: .isDirectory)
        let project = root.appending(path: "Trail Guide", directoryHint: .isDirectory)
        defer { defaults.removePersistentDomain(forName: key); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try draw(size: 180, glyph: "map.fill", colour: .systemTeal).write(to: project.appending(path: "apple-touch-icon.png"))
        try draw(size: 64, glyph: "leaf.fill", colour: .systemGreen).write(to: project.appending(path: "favicon.png"))

        let preferences = Preferences(defaults: defaults)
        let library = RepositoryIconLibrary(directory: root.appending(path: "managed"))
        let theme = project.appending(path: "wp-content/themes/trail", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: theme, withIntermediateDirectories: true)
        try draw(size: 256, glyph: "sun.max.fill", colour: .systemOrange).write(to: theme.appending(path: "site-icon.png"))
        var repository = Repository(path: project.path)
        var tree = WorkingTree()
        tree.branch = "main"
        repository.tree = tree
        let gallery = await library.discovery(path: project.path, websites: .init())
        let alternate = try #require(gallery.candidates.first { $0.origin.location == "favicon.png" })
        var display = RepositoryDisplayPreferences()
        display.mode = .expanded
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        for (name, mode) in [("light", AppearanceMode.light), ("dark", .dark)] {
            preferences.appearance.mode = mode
            let selection: RepositoryIconChoice? = mode == .dark ? .image(alternate) : nil
            window.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) {
                RepositoryIconPicker(repository: repository, appearance: .init(), websites: .init(), display: display,
                                     initial: selection, choose: { _ in }, cancel: {}, library: library)
            })
            window.setContentSize(NSSize(width: 790, height: 655))
            window.center()
            window.makeKeyAndOrderFront(nil)
            try await waitFor("favicon.png", in: window)
            let seen = LookoutNativeCapture.text(window)
            for label in ["Choose Repository Icon", "Repository Row Preview", "Recommended", "Local Files", "WordPress Themes", "Use Selected Icon"] {
                #expect(seen.localizedCaseInsensitiveContains(label), Comment(rawValue: seen))
            }
            if selection != nil { #expect(seen.localizedCaseInsensitiveContains("Manual")) }
            try LookoutNativeCapture.write(window, named: "icon-picker-" + name, version: "0.7.2")
        }
    }

    private func waitFor(_ text: String, in window: NSWindow) async throws {
        var seen = ""
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(150))
            seen = LookoutNativeCapture.text(window)
            if seen.localizedCaseInsensitiveContains(text) { return }
        }
        Issue.record("Missing \(text). Visible text was \(seen)")
    }

    private func draw(size: Int, glyph: String, colour: NSColor) throws -> Data {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            colour.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.width * 0.22, yRadius: bounds.height * 0.22).fill()
            let config = NSImage.SymbolConfiguration(pointSize: bounds.width * 0.5, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            NSImage(systemSymbolName: glyph, accessibilityDescription: nil)?.withSymbolConfiguration(config)?
                .draw(in: bounds.insetBy(dx: bounds.width * 0.23, dy: bounds.height * 0.23))
            return true
        }
        let tiff = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
