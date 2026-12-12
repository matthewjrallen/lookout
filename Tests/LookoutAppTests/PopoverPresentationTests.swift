import AppKit
@testable import Lookout
import Testing

@MainActor
struct PopoverPresentationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func nativePopoverOpensWithoutActivationAndIgnoresLateNotifications() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let host = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 140),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.orderFrontRegardless()
        defer { host.close() }
        let anchor = try #require(host.contentView)
        let keyboard = PopoverKeyboard()
        var applicationActive = false
        var activationRequests = 0
        let presentation = PopoverPresentation(keyboard: keyboard, isApplicationActive: { applicationActive },
                                               requestActivation: { activationRequests += 1 })
        presentation.popover.animates = false
        presentation.popover.contentViewController = NSViewController()
        presentation.popover.contentViewController?.view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 100))
        defer { presentation.stop() }
        var keyboardOpenings = 0
        let observation = keyboard.opened.sink {
            keyboardOpenings += 1
            #expect(applicationActive)
            #expect(presentation.popover.contentViewController?.view.window?.isKeyWindow == true)
        }
        defer { observation.cancel() }
        var presentations = 0
        let presentationObservation = keyboard.presented.sink { presentations += 1 }
        defer { presentationObservation.cancel() }

        presentation.toggle(relativeTo: anchor)
        #expect(activationRequests == 1)
        try #require(presentation.popover.isShown, "The first click must show the popover without an activation notification.")
        #expect(keyboardOpenings == 0)
        #expect(presentations == 1)
        presentation.toggle(relativeTo: anchor)
        try await until("closing before activation") { !presentation.popover.isShown }
        applicationActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: app)
        #expect(!presentation.popover.isShown)
        #expect(keyboardOpenings == 0)
        #expect(presentations == 1)

        for cycle in 0..<20 {
            applicationActive = cycle.isMultiple(of: 2)
            let expectedRequests = activationRequests + (applicationActive ? 0 : 1)
            let previousOpenings = keyboardOpenings
            presentation.toggle(relativeTo: anchor)
            try #require(presentation.popover.isShown, Comment(rawValue: "opening \(cycle)"))
            #expect(activationRequests == expectedRequests)
            #expect(presentations == cycle + 2)
            applicationActive = true
            for _ in 0..<2 {
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: app)
            }
            #expect(keyboardOpenings <= previousOpenings + 1)

            switch cycle % 3 {
            case 0: presentation.toggle(relativeTo: anchor)
            case 1: presentation.popover.performClose(nil)
            default: presentation.closeForWindowPresentation()
            }
            try await until("closing \(cycle)") { !presentation.popover.isShown }
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: app)
            #expect(!presentation.popover.isShown)
        }

        let destination = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 140),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        destination.isReleasedWhenClosed = false
        defer { destination.close() }
        destination.makeKeyAndOrderFront(nil)
        try await until("destination ordered front") { destination.isVisible }
        #expect(!presentation.popover.isShown)
        #expect(presentation.popover.behavior == .transient)
    }

    private func until(_ phase: String, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(condition(), Comment(rawValue: phase))
    }
}
