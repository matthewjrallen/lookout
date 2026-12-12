import AppKit

@MainActor
final class PopoverPresentation: NSObject, NSPopoverDelegate {
    let popover = NSPopover()
    private let keyboard: PopoverKeyboard
    private let isApplicationActive: @MainActor () -> Bool
    private let requestActivation: @MainActor () -> Void
    private weak var presentedWindow: NSWindow?
    private var previousApplication: NSRunningApplication?
    private var restoreOnClose = false
    private var closing = false
    private var didRequestKey = false
    private var didSendOpened = false
    private var keyboardMonitor: Any?
    private var trackingMenus: Set<ObjectIdentifier> = []

    init(keyboard: PopoverKeyboard, isApplicationActive: (@MainActor () -> Bool)? = nil,
         requestActivation: (@MainActor () -> Void)? = nil) {
        self.keyboard = keyboard
        self.isApplicationActive = isApplicationActive ?? { NSApp.isActive }
        self.requestActivation = requestActivation ?? { NSApp.activate() }
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(windowBecameKey(_:)),
                           name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationDidBecomeActive),
                           name: NSApplication.didBecomeActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(applicationDidResignActive),
                           name: NSApplication.didResignActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(menuBeganTracking(_:)),
                           name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuEndedTracking(_:)),
                           name: NSMenu.didEndTrackingNotification, object: nil)
    }

    func toggle(relativeTo anchor: NSView) {
        guard !closing else { return }
        if popover.isShown {
            dismiss()
            return
        }
        guard anchor.window != nil else { return }

        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApplication = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        didRequestKey = false
        didSendOpened = false
        if !isApplicationActive() { requestActivation() }
        // Activation is a request. Showing the popover must work even if AppKit declines it.
        keyboard.presented.send(())
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    @objc private func applicationDidBecomeActive() {
        focusShownPopover()
    }

    func dismiss() {
        guard popover.isShown, !closing else {
            if !closing { previousApplication = nil }
            return
        }
        restoreOnClose = true
        popover.performClose(nil)
    }

    // Clear the restoration request before opening another Lookout interface.
    func closeForWindowPresentation() {
        previousApplication = nil
        restoreOnClose = false
        if popover.isShown, !closing { popover.close() }
    }

    @objc private func applicationDidResignActive() {
        closeForWindowPresentation()
    }

    func popoverDidShow(_ notification: Notification) {
        focusShownPopover()
    }

    private func focusShownPopover() {
        guard popover.isShown, !closing, isApplicationActive(), trackingMenus.isEmpty,
              let window = popover.contentViewController?.view.window else { return }
        presentedWindow = window
        if !didRequestKey, !didSendOpened, !window.isKeyWindow {
            didRequestKey = true
            window.makeKey()
        }
        publishOpenedIfKey(window)
    }

    @objc private func windowBecameKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === popover.contentViewController?.view.window else { return }
        publishOpenedIfKey(window)
    }

    @objc private func menuBeganTracking(_ notification: Notification) {
        if let menu = notification.object as? NSMenu { trackingMenus.insert(ObjectIdentifier(menu)) }
    }

    @objc private func menuEndedTracking(_ notification: Notification) {
        if let menu = notification.object as? NSMenu { trackingMenus.remove(ObjectIdentifier(menu)) }
        if !didSendOpened { focusShownPopover() }
    }

    private func publishOpenedIfKey(_ window: NSWindow) {
        guard popover.isShown, !closing, isApplicationActive(), trackingMenus.isEmpty,
              window.isKeyWindow, !didSendOpened else { return }
        didSendOpened = true
        presentedWindow = window
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard let self, let window, window.isKeyWindow, event.window === window, self.popover.isShown,
                  self.trackingMenus.isEmpty,
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  let key = PopoverKey(event: event) else { return event }
            if !event.isARepeat || key == .previous || key == .next { self.keyboard.keys.send(key) }
            return nil
        }
        keyboard.opened.send(())
    }

    func popoverWillClose(_ notification: Notification) {
        closing = true
        removeKeyboardMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        let previous = restoreOnClose ? previousApplication : nil
        previousApplication = nil
        restoreOnClose = false
        closing = false
        let ownWindowVisible = NSApp.windows.contains {
            $0 !== presentedWindow && $0.isVisible && $0.canBecomeKey
        }
        presentedWindow = nil
        if isApplicationActive(), !ownWindowVisible, let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate()
        }
    }

    func stop() {
        closeForWindowPresentation()
        removeKeyboardMonitor()
        NotificationCenter.default.removeObserver(self)
    }

    private func removeKeyboardMonitor() {
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
            self.keyboardMonitor = nil
        }
    }
}
