import AppKit
@testable import Lookout
import LookoutCore
import Testing

@MainActor
struct InspectorWindowTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func reusesOnlyTheSameRepositoryWindowAndRestoresTheFrame() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let suite = "LookoutInspectorTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
        }
        let preferences = Preferences(defaults: defaults)
        let monitor = Monitor(preferences: preferences)
        let coordinator = InspectorWindows(monitor: monitor, preferences: preferences,
                                           applications: DeveloperApplications(), frameName: suite)
        let alpha = Repository(path: "/tmp/fixture-a/project")
        let beta = Repository(path: "/tmp/fixture-b/project")

        let first = coordinator.present(alpha)
        #expect(first.isVisible && first.canBecomeKey && first.styleMask.contains(.resizable))
        #expect(first.title == "project — Repository Inspector")
        #expect(coordinator.present(alpha) === first)
        let other = coordinator.present(beta)
        #expect(other !== first)
        other.close()
        first.setContentSize(NSSize(width: 800, height: 550))
        let expected = first.frame
        first.close()
        #expect(!first.isVisible && first.contentViewController == nil)

        let reopened = coordinator.present(alpha)
        defer { reopened.close() }
        #expect(reopened !== first)
        #expect(reopened.frame == expected)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func reusesTheResizablePersonalisationWindowAndClosesItWithItsInspector() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let suite = "LookoutPersonalisationWindowTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
        }
        let preferences = Preferences(defaults: defaults)
        let windows = InspectorWindows(monitor: Monitor(preferences: preferences), preferences: preferences,
                                       applications: DeveloperApplications(), frameName: suite)
        let repository = Repository(path: "/tmp/personalisation-fixture/project")
        let inspector = windows.present(repository)
        defer { if inspector.isVisible { inspector.close() } }
        windows.personalise(repository)
        let editor = try #require(NSApp.windows.first { $0.isVisible && $0.title == "Personalise Repository" })
        #expect(editor.styleMask.contains(.resizable))
        editor.setContentSize(NSSize(width: 790, height: 650))
        #expect(editor.contentRect(forFrameRect: editor.frame).width == 790)
        windows.personalise(repository)
        #expect(NSApp.windows.filter { $0.isVisible && $0.title == "Personalise Repository" } == [editor])
        inspector.close()
        #expect(!editor.isVisible)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func copiesLiteralValuesToAnIsolatedPasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let identifier = "résumé 🐚/working copy\n[fixture].swift"
        #expect(LookoutClipboard.copy(identifier, to: board))
        #expect(board.string(forType: .string) == identifier)
        #expect(LookoutClipboard.copy("+added\n-removed\n", to: board))
        #expect(board.string(forType: .string) == "+added\n-removed\n")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func presentsOneWebsiteEditorOnTheRequestedInspector() throws {
        _ = NSApplication.shared
        let suite = "LookoutWebsiteEditorTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
        }
        let preferences = Preferences(defaults: defaults)
        let windows = InspectorWindows(monitor: Monitor(preferences: preferences), preferences: preferences,
                                       applications: DeveloperApplications(), frameName: suite)
        let repository = Repository(path: "/tmp/website-fixture/project")
        let window = windows.present(repository)
        defer { window.close() }
        windows.editWebsites(for: repository)
        let editor = try #require(window.attachedSheet)
        defer { window.endSheet(editor) }
        #expect(editor.contentView?.fittingSize.width == 460)
        windows.editWebsites(for: repository)
        #expect(window.attachedSheet === editor)
        #expect(preferences.websites(for: repository) == RepositoryWebsites())
    }
}
