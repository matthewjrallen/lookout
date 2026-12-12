import AppKit
import LookoutCore
import SwiftUI

@MainActor
final class MainWindowPresentation: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let keyboard: PopoverKeyboard
    private let frameName: NSWindow.FrameAutosaveName
    private let dockAction: () -> Void
    private let closed: () -> Void
    private var keyboardMonitor: Any?
    private(set) var window: NSWindow?
    private let dockItem = NSToolbarItem.Identifier("DockToMenuBar")

    init(keyboard: PopoverKeyboard, frameName: NSWindow.FrameAutosaveName = "Lookout Main Window",
         dockAction: @escaping () -> Void, closed: @escaping () -> Void) {
        self.keyboard = keyboard
        self.frameName = frameName
        self.dockAction = dockAction
        self.closed = closed
    }

    func present<Content: View>(_ content: @autoclosure () -> Content) {
        if window == nil {
            let host = NSHostingController(rootView: content())
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = "Lookout"
            window.identifier = NSUserInterfaceItemIdentifier("LookoutMain")
            window.setAccessibilityIdentifier("lookoutMainWindow")
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 500, height: 380)
            window.setContentSize(NSSize(width: 740, height: 600))
            window.toolbar = makeToolbar()
            window.center()
            if window.setFrameUsingName(frameName) { restoreVisibleFrame(window) }
            window.delegate = self
            self.window = window
            keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
                guard let self, let window else { return event }
                return self.keyboard.handle(event, in: window)
            }
        }
        bringForward()
    }

    func bringForward() {
        guard let window else { return }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func toggleVisibility() {
        guard let window else { return }
        if NSApp.isActive, window.isKeyWindow, window.isVisible, !window.isMiniaturized {
            window.orderOut(nil)
        } else {
            bringForward()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { keyboard.opened.send(()) }

    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResize(_ notification: Notification) { saveFrame() }

    func windowWillClose(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        saveFrame()
        removeKeyboardMonitor()
        self.window = nil
        closed()
    }

    func stop() {
        saveFrame()
        window?.delegate = nil
        removeKeyboardMonitor()
    }

    private func saveFrame() {
        if let window, !window.isMiniaturized, !window.styleMask.contains(.fullScreen) {
            window.saveFrame(usingName: frameName)
        }
    }

    private func removeKeyboardMonitor() {
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor); self.keyboardMonitor = nil }
    }

    private func restoreVisibleFrame(_ window: NSWindow) {
        let frame = window.frame
        let visible = NSScreen.screens.map(\.visibleFrame).max { lhs, rhs in
            let left = lhs.intersection(frame)
            let right = rhs.intersection(frame)
            return left.width * left.height < right.width * right.height
        }
        guard let visible else { return }
        let target = visible.intersects(frame) ? visible : (NSScreen.main?.visibleFrame ?? visible)
        var adjusted = frame
        adjusted.size.width = min(max(window.minSize.width, adjusted.width), target.width)
        adjusted.size.height = min(max(window.minSize.height, adjusted.height), target.height)
        adjusted.origin.x = min(max(frame.minX, target.minX), target.maxX - adjusted.width)
        adjusted.origin.y = min(max(frame.minY, target.minY), target.maxY - adjusted.height)
        window.setFrame(adjusted, display: false)
    }

    private func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "LookoutMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        return toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, dockItem] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, dockItem] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == dockItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = "Dock to Menu Bar"
        item.paletteLabel = item.label
        item.toolTip = item.label
        item.image = NSImage(systemSymbolName: "macwindow.and.cursorarrow", accessibilityDescription: item.label)
        item.target = self
        item.action = #selector(dock)
        return item
    }

    @objc private func dock() { dockAction() }
}

@Observable
final class MainRepositoryState {
    var query = ""
    var filter = RepositoryFilter.all
    var focusedRepository: String?
    var expandedRepository: String?
    var revealCurrent = false
    var isStandalone = false
}
