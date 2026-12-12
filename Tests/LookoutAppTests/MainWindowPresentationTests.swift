import AppKit
@testable import Lookout
import LookoutCore
import SwiftUI
import Testing

@MainActor
struct MainWindowPresentationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func repeatedWindowHandoffsKeepSharedViewStateAndRestoreTheFrame() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "LookoutStandaloneWindow." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
        }
        let preferences = Preferences(defaults: defaults)
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repository = fixture.appendingPathComponent("Field Notes")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-C", repository.path, "init", "--quiet", "--initial-branch=main"]
        git.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
        try git.run()
        git.waitUntilExit()
        try #require(git.terminationStatus == 0)
        try "Fixture note\n".write(to: repository.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        _ = preferences.add([fixture])
        let monitor = Monitor(preferences: preferences)
        monitor.start()
        defer { monitor.willSleep() }
        for _ in 0..<100 {
            if monitor.repositories.first?.tree?.changed == 1 { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        let monitored = try #require(monitor.repositories.first)
        try #require(monitored.tree?.changed == 1)
        preferences.setFavourite(monitored, true)
        let keyboard = PopoverKeyboard()
        let state = MainRepositoryState()
        let popover = PopoverPresentation(keyboard: keyboard)
        popover.popover.animates = false
        defer { popover.stop() }
        let anchorWindow = NSWindow(contentRect: NSRect(x: 55, y: 65, width: 320, height: 120),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        anchorWindow.isReleasedWhenClosed = false
        anchorWindow.orderFrontRegardless()
        defer { anchorWindow.close() }
        let anchor = try #require(anchorWindow.contentView)
        var dockRequests = 0
        var closeCount = 0
        let standalone = MainWindowPresentation(keyboard: keyboard, frameName: suite,
                                                dockAction: { dockRequests += 1 }, closed: { closeCount += 1 })
        defer { standalone.window?.close() }

        func content(_ windowMode: Bool) -> some View {
            ThemedScene(preferences: preferences) {
                PopoverView(monitor: monitor, updates: Updates(preferences: preferences), preferences: preferences,
                            applications: DeveloperApplications(), keyboard: keyboard, dismiss: {}, addFolder: {},
                            settings: {}, about: {}, editWebsites: { _ in }, inspect: { _ in }, interaction: state,
                            standalone: windowMode, undock: {})
            }
        }
        popover.popover.contentViewController = NSHostingController(rootView: content(false))
        var savedSize: NSSize?
        for cycle in 0..<20 {
            popover.toggle(relativeTo: anchor, preservingSelection: true)
            try #require(popover.popover.isShown)
            let query = cycle.isMultiple(of: 2) ? "Field" : "Notes"
            state.query = query
            state.filter = .favourites
            state.focusedRepository = monitored.id
            state.expandedRepository = monitored.id
            if cycle == 0, let popoverWindow = popover.popover.contentViewController?.view.window {
                try await Task.sleep(for: .milliseconds(120))
                try LookoutNativeCapture.write(popoverWindow, named: "menu-bar", version: "0.4.0")
            }
            #expect(app.setActivationPolicy(.regular))
            popover.closeForWindowPresentation()
            state.isStandalone = true
            standalone.present(content(true))
            let window = try #require(standalone.window)
            #expect(window.isVisible)
            #expect(!popover.popover.isShown)
            #expect(window.styleMask.contains([.resizable, .miniaturizable, .closable]))
            #expect(state.query == query)
            #expect(state.filter == .favourites)
            #expect(state.focusedRepository == monitored.id)
            #expect(state.expandedRepository == monitored.id)

            standalone.present(content(true))
            #expect(standalone.window === window)
            if let savedSize { #expect(window.frame.size == savedSize) }
            if cycle == 0 {
                window.setContentSize(NSSize(width: 650, height: 450))
                savedSize = window.frame.size
                try await Task.sleep(for: .milliseconds(120))
                try LookoutNativeCapture.write(window, named: "standalone", version: "0.4.0")
                let item = try #require(window.toolbar?.items.first { $0.label == "Dock to Menu Bar" })
                let action = try #require(item.action)
                #expect(app.sendAction(action, to: item.target, from: item))
                #expect(dockRequests == 1)
            }

            window.performClose(nil)
            state.isStandalone = false
            #expect(app.setActivationPolicy(.accessory))
            #expect(standalone.window == nil)
            #expect(anchorWindow.isVisible)
            #expect(!popover.popover.isShown)
        }
        #expect(closeCount == 20)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func captureRealNotificationsSettingsContentWithNoPermissionRequest() async throws {
        let suite = "LookoutNotificationsSettings." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let monitor = Monitor(preferences: preferences)
        let service = NotificationService(monitor: monitor, preferences: preferences, delivery: NoNotifications(), defaults: defaults)
        let navigation = SettingsNavigation()
        navigation.page = .notifications
        let host = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            SettingsView(preferences: preferences, monitor: monitor, updates: Updates(preferences: preferences),
                         login: LoginRegistration(), applications: DeveloperApplications(), addFolder: {},
                         navigation: navigation, notifications: service)
        })
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 860, height: 470),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 860, height: 470))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        var text = ""
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(75))
            text = LookoutNativeCapture.text(window)
            if text.contains("Send Test Notification") { break }
        }
        #expect(text.contains("Enable Lookout notifications"))
        #expect(text.contains("Send Test Notification"))
        try LookoutNativeCapture.write(window, named: "notifications-settings", version: "0.4.0")
    }

    private final class NoNotifications: NotificationDelivery {
        func permission() async -> NotificationPermission { .notRequested }
        func requestPermission() async { Issue.record("Settings opening must not request permission.") }
        func submit(_ notification: LocalNotification) async throws { Issue.record("Settings opening must not submit.") }
    }
}
