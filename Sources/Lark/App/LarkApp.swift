import SwiftUI
import AppKit
import Carbon.HIToolbox

@main
struct LarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var icon = IconAnimator.shared

    init() {
        // Build-time helper: `Lark --write-icon out.png` renders the Finder icon and exits.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--write-icon"), i + 1 < args.count {
            AppIcon.writePNG(to: args[i + 1])
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environmentObject(state)
                .environmentObject(state.settings)
                .environmentObject(state.player)
        } label: {
            Image(nsImage: LarkGlyph.menuBarImage(flap: icon.flap))
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { AppDelegate.openSettings() }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("New Reading") { AppDelegate.openMain(composing: true) }.keyboardShortcut("n")
                Button("Add Books…") { AppDelegate.openMain(); BookImport.choose() }.keyboardShortcut("o")
                Divider()
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
            }
            CommandGroup(after: .pasteboard) {
                Button("Delete") { Navigation.shared.deleteRequest += 1 }.keyboardShortcut(.delete, modifiers: .command)
            }
            CommandMenu("Playback") {
                Button("Play / Pause") { AppState.shared.player.togglePause() }
                Button("Next Passage") { AppState.shared.player.skip(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                Button("Previous Passage") { AppState.shared.player.skip(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                Divider()
                Button("Next Chapter") { Task { await AppState.shared.playNextChapter() } }
            }
            CommandGroup(before: .windowArrangement) {
                Button("Minimize") { NSApp.keyWindow?.miniaturize(nil) }.keyboardShortcut("m")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services = ServiceProvider()
    let playerPanel = PlayerPanelController()
    let mainWindow = MainWindowController()
    static private(set) weak var shared: AppDelegate?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)
        KeyShortcuts.start()
        CachePolicy.apply()
        if !SecureStore.isAvailable {
            let a = NSAlert()
            a.messageText = "Canto can't open its secure storage"
            a.informativeText = SecureStore.Unavailable.keychain.localizedDescription
            a.runModal()
        }
        AudioCache.encryptExisting()
        _ = BookStore.shared   // loads the bookshelf, which encrypts older book files in the background
        CloudSync.shared.start()  // does nothing until Sign in with Apple is set up and you've signed in
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        let state = AppState.shared
        IconAnimator.shared.start(observing: state.player)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { state.settings.ensureNaturalVoices() }
        // When reading starts: show it in the main window if it's open; otherwise the mini player, if turned on.
        state.onShowPlayer = { [weak self] in
            guard let self else { return }
            if self.mainWindow.isVisible { Navigation.shared.show(state.current?.id) }
            else if state.settings.showPlayerWhileReading { self.playerPanel.show() }
        }

        let mods = cmdKey | optionKey
        HotKeys.shared.register(keyCode: kVK_ANSI_R, modifiers: mods) { Task { await state.readSmart() } }
        HotKeys.shared.register(keyCode: kVK_ANSI_W, modifiers: mods) { Task { await state.readWindow() } }
        HotKeys.shared.register(keyCode: kVK_ANSI_P, modifiers: mods) { state.player.togglePause() }
        HotKeys.shared.register(keyCode: kVK_ANSI_Period, modifiers: mods) { state.player.stop() }
        HotKeys.shared.register(keyCode: kVK_RightArrow, modifiers: mods) { state.player.skip(by: 1) }
        HotKeys.shared.register(keyCode: kVK_LeftArrow, modifiers: mods) { state.player.skip(by: -1) }

        // Accessibility is only requested when you first read from another app (no prompt at every launch).
        mainWindow.show(composing: state.library.items.isEmpty)
    }

    /// Clicking the Dock icon brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    let settingsWindow = SettingsWindowController()
    static func openSettings(tab: Int = 0) { shared?.settingsWindow.show(tab: tab) }
    static func openMain(composing: Bool = false) { shared?.mainWindow.show(composing: composing) }
    static func showPlayer() { shared?.playerPanel.show() }
}
