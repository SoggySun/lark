import AppKit

/// Handles the right-click → Services → “Read with Lark” menu items in every app.
final class ServiceProvider: NSObject {

    @objc func readText(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, clean: false, error: error)
    }

    @objc func readTextCleaned(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, clean: true, error: error)
    }

    private func handle(_ pboard: NSPasteboard, clean: Bool, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string), !text.isBlank else {
            error.pointee = "Canto didn't receive any text." as NSString
            return
        }
        Task { @MainActor in
            await AppState.shared.read(text: text, clean: clean, source: "Right-click")
        }
    }
}
