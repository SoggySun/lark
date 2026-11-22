import SwiftUI

/// The player along the bottom of the window: what's playing, large controls with a scrubber, voice and speed.
struct TransportBar: View {
    @EnvironmentObject var player: SpeechPlayer
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var nav: Navigation
    @EnvironmentObject var books: BookStore
    @ObservedObject private var icon = IconAnimator.shared

    var body: some View {
        let hasItem = state.current != nil
        VStack(spacing: 0) {
            // Progress across the whole window. Click or drag anywhere on it to jump.
            EdgeScrubber(count: player.chunks.count, index: player.index) { i in
                if let item = state.current { state.play(item, from: i) }
            }
            .disabled(!hasItem || player.chunks.isEmpty)

            HStack(spacing: 20) {
                nowPlaying.frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 24) {
                    TransportButton(symbol: "backward.fill", size: 18, help: "Previous passage  ⌥⌘←") { player.skip(by: -1) }
                    PlayButton(playing: player.state == .playing, loading: player.state == .loading || state.isWorking) { togglePlay() }
                    TransportButton(symbol: "forward.fill", size: 18, help: "Next passage  ⌥⌘→") { player.skip(by: 1) }
                }
                .disabled(!hasItem)

                HStack(spacing: 8) {
                    Menu {
                        ForEach(settings.voices) { v in
                            Toggle(v.name, isOn: Binding(get: { v.id == settings.selectedVoiceID },
                                                         set: { if $0 { state.selectVoice(v.id) } }))
                        }
                        Divider()
                        Button("Voice Settings…") { AppDelegate.openSettings(tab: 0) }
                    } label: {
                        BarChip(symbol: "person.wave.2", text: shortName(settings.selectedVoice?.name ?? "Voice"))
                    }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
                    .help("Voice")

                    Menu {
                        ForEach([0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.5, 1.75, 2.0], id: \.self) { s in
                            Toggle(String(format: "%g×", s), isOn: Binding(get: { abs(settings.speed - s) < 0.01 },
                                                                          set: { if $0 { settings.speed = s; player.applySpeed() } }))
                        }
                    } label: {
                        BarChip(symbol: nil, text: String(format: "%g×", settings.speed))
                    }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
                    .help("Speed")

                    TransportButton(symbol: "text.line.last.and.arrowtriangle.forward", size: 14,
                                    tint: settings.autoNextChapter ? Color.accentColor : nil,
                                    help: settings.autoNextChapter ? "Auto next chapter: on" : "Auto next chapter: off") {
                        settings.autoNextChapter.toggle()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .frame(height: 76)
        }
        .background(Palette.sidebar.opacity(0.6))
    }

    private var nowPlaying: some View {
        HStack(spacing: 12) {
            Group {
                if let bid = state.current?.bookID, let book = books.book(bid) {
                    BookCover(book: book, width: 34)
                } else {
                    LarkMark(size: 46, flap: icon.flap)
                }
            }
            .frame(width: 46, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.current?.title ?? "Nothing playing")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(state.current == nil ? .secondary : .primary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(player.lastError == nil ? Color.secondary : Color.red)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { nav.show(state.current?.id) }
    }

    private var subtitle: String {
        if let e = player.lastError { return e }
        guard let c = state.current else { return "Select text anywhere and press ⌥⌘R" }
        if state.isWorking { return state.status }
        guard !player.chunks.isEmpty else { return c.source }
        return "\(c.source) · \(player.index + 1) of \(player.chunks.count) · \(remaining)"
    }

    private var remaining: String {
        guard !player.chunks.isEmpty else { return "" }
        let left = player.chunks[player.index...].reduce(0) { $0 + $1.split(separator: " ").count }
        let mins = max(1, Int((Double(left) / (165 * settings.speed)).rounded()))
        return "\(mins) min left"
    }

    private func togglePlay() {
        if player.state == .idle, let c = state.current { state.resume(c) } else { player.togglePause() }
    }

    /// "Callum - Husky Trickster" → "Callum".
    private func shortName(_ s: String) -> String { s.components(separatedBy: " - ").first ?? s }
}

/// The big round play / pause button.
private struct PlayButton: View {
    let playing: Bool
    let loading: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(LinearGradient(colors: LarkGlyph.goldColors.prefix(2).map { Color(nsColor: $0) },
                                             startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().fill(Color.accentColor).opacity(Settings.shared.accent == "Gold" ? 0 : 1))
                if loading {
                    ProgressView().controlSize(.small).tint(.black)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.85))
                        .offset(x: playing ? 0 : 1.5)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 42, height: 42)
            .scaleEffect(hover ? 1.06 : 1)
            .shadow(color: .black.opacity(0.25), radius: hover ? 8 : 4, y: 2)
        }
        .buttonStyle(PressScale())
        .onHover { hover = $0 }
        .animation(.spring(duration: 0.22, bounce: 0.3), value: hover)
        .help("Play / pause  Space")
    }
}

private struct TransportButton: View {
    let symbol: String
    var size: CGFloat = 17
    var tint: Color? = nil
    var help: String = ""
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? (hover ? Color.primary : Color.primary.opacity(0.78)))
                .frame(width: size + 18, height: size + 18)
                .background(Circle().fill(hover && enabled ? Palette.wash : .clear))
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(PressScale())
        .onHover { hover = $0 }
        .help(help)
    }
}

private struct BarChip: View {
    let symbol: String?
    let text: String
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
            Text(text).font(.system(size: 12, weight: .medium).monospacedDigit()).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Capsule().fill(hover ? Palette.wash.opacity(2.2) : Palette.wash))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(Capsule())
        .onHover { hover = $0 }
    }
}

/// Progress through the piece with labels either side. Click or drag anywhere on it to jump.
struct Scrubber: View {
    let count: Int
    let index: Int
    var leading: String = ""
    var trailing: String = ""
    /// No side labels (for narrow places like the menu bar dropdown).
    var compact = false
    let onSeek: (Int) -> Void
    @State private var hover = false
    @State private var dragIndex: Int?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 10) {
            if !compact {
                Text(dragIndex.map { "\($0 + 1) / \(count)" } ?? leading)
                    .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
            GeometryReader { g in
                let shown = dragIndex ?? index
                let fraction = count > 0 ? Double(shown + 1) / Double(count) : 0
                let h: CGFloat = hover || dragIndex != nil ? 6 : 4
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.hairline.opacity(1.6))
                    Capsule().fill(hover || dragIndex != nil ? Color.accentColor : Color.primary.opacity(0.75))
                        .frame(width: max(h, g.size.width * fraction))
                    if hover || dragIndex != nil {
                        Circle().fill(Color.primary).frame(width: 12, height: 12)
                            .offset(x: max(0, g.size.width * fraction - 6))
                            .shadow(color: .black.opacity(0.3), radius: 2)
                    }
                }
                .frame(height: h)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in if enabled { dragIndex = idx(v.location.x, g.size.width) } }
                    .onEnded { v in
                        if enabled { onSeek(idx(v.location.x, g.size.width)) }
                        dragIndex = nil
                    })
                .onHover { hover = $0 && enabled }
                .animation(.easeOut(duration: 0.12), value: hover)
            }
            .frame(height: 14)
            if !compact {
                Text(trailing).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)
            }
        }
    }

    private func idx(_ x: CGFloat, _ width: CGFloat) -> Int {
        guard count > 0, width > 0 else { return 0 }
        return max(0, min(count - 1, Int((x / width) * CGFloat(count))))
    }
}

/// A progress strip along the full width of the window's bottom bar.
struct EdgeScrubber: View {
    let count: Int
    let index: Int
    let onSeek: (Int) -> Void
    @State private var hover = false
    @State private var hoverX: CGFloat?
    @State private var dragIndex: Int?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        GeometryReader { g in
            let shown = dragIndex ?? index
            let fraction = count > 0 ? CGFloat(shown + 1) / CGFloat(count) : 0
            let active = (hover || dragIndex != nil) && enabled
            let h: CGFloat = active ? 6 : 3
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Palette.hairline.opacity(1.5)).frame(height: h)
                Rectangle().fill(Color.accentColor).frame(width: g.size.width * fraction, height: h)
                if active {
                    Circle().fill(Color.primary).frame(width: 13, height: 13)
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .offset(x: g.size.width * fraction - 6.5, y: h / 2 - 6.5)
                    if let x = hoverX ?? (dragIndex != nil ? g.size.width * fraction : nil) {
                        let i = idx(x, g.size.width)
                        Text("Passage \(i + 1) of \(count)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(.regularMaterial))
                            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                            .fixedSize()
                            .offset(x: min(max(4, x - 50), g.size.width - 110), y: -26)
                    }
                }
            }
            .frame(height: 14, alignment: .top)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = true; hoverX = p.x
                case .ended: hover = false; hoverX = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in if enabled { dragIndex = idx(v.location.x, g.size.width) } }
                .onEnded { v in
                    if enabled { onSeek(idx(v.location.x, g.size.width)) }
                    dragIndex = nil
                })
            .animation(.easeOut(duration: 0.12), value: active)
        }
        .frame(height: 6)
        .zIndex(1)
    }

    private func idx(_ x: CGFloat, _ width: CGFloat) -> Int {
        guard count > 0, width > 0 else { return 0 }
        return max(0, min(count - 1, Int((x / width) * CGFloat(count))))
    }
}
