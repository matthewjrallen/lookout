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
    func copiesLiteralValuesToAnIsolatedPasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let identifier = "résumé 🐚/working copy\n[fixture].swift"
        #expect(LookoutClipboard.copy(identifier, to: board))
        #expect(board.string(forType: .string) == identifier)
        #expect(LookoutClipboard.copy("+added\n-removed\n", to: board))
        #expect(board.string(forType: .string) == "+added\n-removed\n")
    }
}
