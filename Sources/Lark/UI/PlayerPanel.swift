import SwiftUI
import AppKit

/// A small always-on-top player that floats over every app and every Space.
@MainActor
final class PlayerPanelController {
    private var panel: NSPanel?

    func show() {
        if panel == nil { panel = makePanel() }
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 130),
                            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let state = AppState.shared
        let view = MiniPlayerView(onClose: { [weak self] in self?.hide() })
            .environmentObject(state)
            .environmentObject(state.settings)
            .environmentObject(state.player)
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        panel.contentView = host

        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 360, y: screen.minY + 20))
        }
        return panel
    }
}

struct MiniPlayerView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var player: SpeechPlayer
    let onClose: () -> Void
    @State private var hover = false

    var body: some View {
        let accent = Accent.color(settings.accent)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(state.current?.title ?? "Canto").font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).opacity(hover ? 1 : 0)
            }
            Text(player.lastError ?? (player.currentText.isEmpty ? state.status : player.currentText))
                .font(.reading(13))
                .foregroundStyle(player.lastError == nil ? Color.primary.opacity(0.85) : .red)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            HStack(spacing: 4) {
                IconButton(symbol: "backward.fill", size: 10) { player.skip(by: -1) }
                IconButton(symbol: player.state == .playing ? "pause.fill" : "play.fill", size: 11, solid: true) {
                    if player.state == .idle, let c = state.current { state.resume(c) } else { player.togglePause() }
                }
                IconButton(symbol: "forward.fill", size: 10) { player.skip(by: 1) }
                Spacer()
                GeometryReader { g in
                    Capsule().fill(Palette.hairline).overlay(alignment: .leading) {
                        Capsule().fill(accent).frame(width: g.size.width * player.progress)
                    }
                }
                .frame(width: 110, height: 2)
            }
        }
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .tint(accent)
        .onHover { hover = $0 }
    }
}
