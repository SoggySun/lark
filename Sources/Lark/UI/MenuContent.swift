import SwiftUI

/// The panel that drops down from the bird in the menu bar.
struct MenuContent: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var player: SpeechPlayer

    var body: some View {
        let accent = Accent.color(settings.accent)
        VStack(alignment: .leading, spacing: 14) {
            nowReading

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                SourceTile(symbol: "text.cursor", title: "Selection", keys: "⌥⌘R") { Task { await state.readSmart() } }
                SourceTile(symbol: "safari", title: "Browser Tab", keys: nil) { Task { await state.readBrowserTab() } }
                SourceTile(symbol: "macwindow", title: "Window", keys: "⌥⌘W") { Task { await state.readWindow() } }
                SourceTile(symbol: "doc.on.clipboard", title: "Clipboard", keys: nil) { Task { await state.readClipboard() } }
            }

            HStack(spacing: 6) {
                Menu {
                    ForEach(settings.voices) { v in
                        Toggle(v.name, isOn: Binding(get: { v.id == settings.selectedVoiceID },
                                                     set: { if $0 { state.selectVoice(v.id) } }))
                    }
                } label: {
                    Chip(symbol: "waveform", text: shortName(settings.selectedVoice?.name ?? "Voice"))
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()

                Menu {
                    ForEach([0.8, 1.0, 1.2, 1.35, 1.5, 1.75, 2.0], id: \.self) { s in
                        Toggle(String(format: "%g×", s), isOn: Binding(get: { abs(settings.speed - s) < 0.01 },
                                                                      set: { if $0 { settings.speed = s; player.applySpeed() } }))
                    }
                } label: {
                    Chip(symbol: "gauge.with.dots.needle.50percent", text: String(format: "%g×", settings.speed))
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()

                Spacer()
            }

            Rectangle().fill(Palette.hairline).frame(height: 1)

            HStack(spacing: 2) {
                Button { AppDelegate.openMain() } label: { Text("Open Canto").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(QuietButtonStyle())
                Spacer()
                FooterIcon(symbol: "pip", help: "Mini player") { AppDelegate.showPlayer() }
                FooterIcon(symbol: "gearshape", help: "Settings") { AppDelegate.openSettings() }
                FooterIcon(symbol: "power", help: "Quit Canto") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
        .tint(accent)
        .accentColor(accent)
    }

    @ViewBuilder private var nowReading: some View {
        if let item = state.current {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(item.source).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let e = player.lastError {
                    Text(e).font(.system(size: 11.5)).foregroundStyle(.red).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !player.currentText.isEmpty {
                    Text(player.currentText)
                        .font(.reading(12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Click or drag to jump to any passage.
                Scrubber(count: player.chunks.count, index: player.index, compact: true) { i in state.play(item, from: i) }
                    .disabled(player.chunks.isEmpty)
                HStack {
                    Text(player.chunks.isEmpty ? "" : "\(player.index + 1) of \(player.chunks.count)")
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary)
                        .frame(width: 60, alignment: .leading)
                    Spacer()
                    IconButton(symbol: "backward.fill", size: 11) { player.skip(by: -1) }
                    ZStack {
                        IconButton(symbol: player.state == .playing ? "pause.fill" : "play.fill", size: 12, solid: true) {
                            player.state == .idle ? state.resume(item) : player.togglePause()
                        }
                        if player.state == .loading { ProgressView().controlSize(.mini).allowsHitTesting(false) }
                    }
                    IconButton(symbol: "forward.fill", size: 11) { player.skip(by: 1) }
                    Spacer()
                    Color.clear.frame(width: 60, height: 1)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.wash))
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("Canto").font(.system(size: 13, weight: .semibold))
                Text("Select text anywhere and press ⌥⌘R.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
    }

    /// "Callum - Husky Trickster" → "Callum".
    private func shortName(_ s: String) -> String {
        s.components(separatedBy: " - ").first ?? s
    }
}

private struct SourceTile: View {
    let symbol: String
    let title: String
    let keys: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(hover ? Color.accentColor : Color.primary.opacity(0.75))
                    Spacer()
                    if let keys { Text(keys).font(.system(size: 10)).foregroundStyle(.tertiary) }
                }
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hover ? Palette.wash.opacity(2) : Palette.wash))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(hover ? Palette.hairline : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

private struct Chip: View {
    let symbol: String
    let text: String
    @State private var hover = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(hover ? Palette.wash.opacity(2) : Palette.wash))
        .contentShape(Capsule())
        .onHover { hover = $0 }
    }
}

private struct FooterIcon: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(hover ? Color.primary : Color.secondary)
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Palette.wash : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}
