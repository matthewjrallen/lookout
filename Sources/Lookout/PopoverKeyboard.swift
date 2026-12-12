import AppKit
import Combine
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleLookout = Self("toggleLookout")
}

enum PopoverKey {
    case previous, next, editor, finder, terminal, inspect, search, escape

    init?(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "l" {
            self = .search
            return
        }
        if modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "i" {
            self = .inspect
            return
        }
        switch (event.keyCode, modifiers) {
        case (126, []): self = .previous
        case (125, []): self = .next
        case (36, []), (76, []): self = .editor
        case (36, .command), (76, .command): self = .finder
        case (36, .option), (76, .option): self = .terminal
        case (53, []): self = .escape
        default: return nil
        }
    }
}

@MainActor
final class PopoverKeyboard {
    let keys = PassthroughSubject<PopoverKey, Never>()
    let presented = PassthroughSubject<Void, Never>()
    let opened = PassthroughSubject<Void, Never>()

    func handle(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard window.isKeyWindow, event.window === window,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
              let key = PopoverKey(event: event) else { return event }
        if !event.isARepeat || key == .previous || key == .next { keys.send(key) }
        return nil
    }
}
