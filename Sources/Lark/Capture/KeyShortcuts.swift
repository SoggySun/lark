import AppKit

/// Standard Mac shortcuts for Lark's windows: ⌘W ⌘Q ⌘M ⌘N ⌘O ⌘, ⌘⌫ and Space to play/pause.
///
/// Lark lives in the menu bar, and SwiftUI's built-in menu commands only act on SwiftUI-managed
/// windows, so these are handled here, before the menus see the key press.
@MainActor
enum KeyShortcuts {
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event) ? nil : event
        }
    }

    /// True while the user is typing in a text field (so ⌘⌫ and Space edit text instead).
    private static var isTyping: Bool {
        guard let r = NSApp.keyWindow?.firstResponder else { return false }
        return r is NSText || r is NSTextView
    }

    private static func handle(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let isDelete = e.keyCode == 51 || e.keyCode == 117

        if flags == .command {
            switch key {
            case "w":
                guard let w = NSApp.keyWindow else { return false }
                w.performClose(nil)
                return true
            case "q":
                NSApp.terminate(nil)
                return true
            case "m":
                guard let w = NSApp.keyWindow, w.styleMask.contains(.miniaturizable) else { return false }
                w.miniaturize(nil)
                return true
            case "h":
                NSApp.hide(nil)
                return true
            case "n":
                AppDelegate.openMain(composing: true)
                return true
            case "o":
                AppDelegate.openMain()
                BookImport.choose()
                return true
            case ",":
                AppDelegate.openSettings()
                return true
            default:
                if isDelete, !isTyping {
                    Navigation.shared.deleteRequest += 1
                    return true
                }
                return false
            }
        }

        // Space plays and pauses, unless you're typing.
        if flags.isEmpty, e.keyCode == 49, !isTyping, NSApp.keyWindow != nil {
            let state = AppState.shared
            if state.player.state == .idle, let c = state.current { state.resume(c) } else { state.player.togglePause() }
            return true
        }
        return false
    }
}
