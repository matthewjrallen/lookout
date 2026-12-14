import AppKit
import SwiftUI

@MainActor
final class SettingsWindow: NSWindow, NSWindowDelegate {
    static let defaultSize = NSSize(width: 900, height: 650)
    static let minimumSize = NSSize(width: 760, height: 530)

    static func make<Content: View>(_ content: Content,
                                    frameName: String = "Lookout Settings Window") -> NSWindow {
        let host = NSHostingController(rootView: content.frame(minWidth: minimumSize.width, minHeight: minimumSize.height))
        host.sizingOptions = []
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: defaultSize),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.contentViewController = host
        window.title = "Lookout Settings"
        window.isReleasedWhenClosed = false
        window.contentMinSize = minimumSize
        window.center()
        window.setFrameUsingName(frameName)
        let frame = visibleFrame(for: window.frame, minimum: window.minSize,
                                 screens: NSScreen.screens.map(\.visibleFrame), primary: NSScreen.main?.visibleFrame)
        window.setFrame(frame, display: false)
        window.setFrameAutosaveName(frameName)
        window.delegate = window
        return window
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let minimum = frameRect(forContentRect: NSRect(origin: .zero, size: Self.minimumSize)).size
        return NSSize(width: max(frameSize.width, minimum.width), height: max(frameSize.height, minimum.height))
    }

    static func visibleFrame(for frame: NSRect, minimum: NSSize, screens: [NSRect], primary: NSRect?) -> NSRect {
        func area(on screen: NSRect) -> CGFloat {
            let overlap = screen.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let closest = screens.max(by: { area(on: $0) < area(on: $1) }) else { return frame }
        let hasOverlap = area(on: closest) > 0
        let screen = hasOverlap ? closest : (primary ?? closest)
        let width = min(max(frame.width, minimum.width), screen.width)
        let height = min(max(frame.height, minimum.height), screen.height)
        let x = hasOverlap ? frame.minX : screen.midX - width / 2
        let y = hasOverlap ? frame.minY : screen.midY - height / 2
        return NSRect(x: min(max(x, screen.minX), screen.maxX - width),
                      y: min(max(y, screen.minY), screen.maxY - height),
                      width: width, height: height)
    }
}
