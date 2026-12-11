import AppKit
@testable import Lookout
import Testing

@MainActor
struct PopoverPresentationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func nativePopoverWaitsForActivationAndRepeatsPresentationWithoutStaleRequests() async throws {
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
        var openings = 0
        var openedWithKeyWindow = true
        let observation = keyboard.opened.sink {
            openings += 1
            openedWithKeyWindow = openedWithKeyWindow && applicationActive &&
                presentation.popover.contentViewController?.view.window?.isKeyWindow == true
        }
        defer { observation.cancel() }

        presentation.toggle(relativeTo: anchor)
        #expect(activationRequests == 1)
        #expect(!presentation.popover.isShown)
        presentation.toggle(relativeTo: anchor)
        applicationActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: app)
        #expect(!presentation.popover.isShown)

        for expected in 1...3 {
            if expected == 1 { applicationActive = false }
            presentation.toggle(relativeTo: anchor)
            if expected == 1 {
                #expect(activationRequests == 2)
                #expect(!presentation.popover.isShown)
                applicationActive = true
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: app)
            }
            try await until("opening \(expected)") { presentation.popover.isShown }
            #expect(openings <= expected)
            #expect(openedWithKeyWindow)
            if expected == 1 {
                presentation.toggle(relativeTo: anchor)
            } else if expected == 2 {
                presentation.popover.performClose(nil)
            } else {
                presentation.closeForWindowPresentation()
            }
            try await until("closing \(expected)") { !presentation.popover.isShown }
        }

        let destination = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 140),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        destination.isReleasedWhenClosed = false
        defer { destination.close() }
        destination.makeKeyAndOrderFront(nil)
        try await until("destination ordered front") { destination.isVisible }
        #expect(!presentation.popover.isShown)
        #expect(openings <= 3)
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
