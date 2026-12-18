import SwiftUI

/// The mini player. It lives in the tab bar's bottom accessory: full width above the tabs, and a small
/// inline version when scrolling tucks the tab bar away. Tapping it zooms into the reading screen.
struct MiniPlayer: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var player: SpeechPlayer
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let zoom: Namespace.ID

    private var inline: Bool { placement == .inline }

    var body: some View {
        HStack(spacing: 8) {
            Button { state.playerPresented = true } label: {
                HStack(spacing: 10) {
                    LarkMark().frame(width: inline ? 22 : 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.current?.title ?? "Not reading").font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !inline {
                            Text(subtitle).font(.caption).foregroundStyle(Pal.ink.opacity(0.82)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                player.togglePause()
            } label: {
                if player.state == .loading { ProgressView().controlSize(.small).frame(width: 34, height: 34) }
                else { Image(systemName: player.state == .playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 34, height: 34) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.state == .playing ? "Pause" : "Play")

            if !inline {
                Button { player.skip(by: 1) } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 34, height: 34) }
                    .buttonStyle(.plain).accessibilityLabel("Next passage")
            }
        }
        .padding(.horizontal, 14)
        .matchedTransitionSource(id: "player", in: zoom)
        .sensoryFeedback(.impact(weight: .light), trigger: player.state)
    }

    private var subtitle: String {
        guard let item = state.current else { return "" }
        return player.chunks.isEmpty ? item.source : "\(item.source) · \(player.index + 1) of \(player.chunks.count)"
    }
}

/// The reading screen: the passage being spoken is lit word by word, tap any passage to jump to it.
struct NowReadingView: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var player: SpeechPlayer
    @EnvironmentObject private var settings: Settings
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?

    var body: some View {
        ZStack {
            Pal.paper.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                passages
                controls
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: player.state)
        .sensoryFeedback(.selection, trigger: player.index)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.headline).frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Close")
            Spacer()
            VStack(spacing: 2) {
                Text(state.current?.title ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Pal.ink).lineLimit(1)
                Text(state.current?.source ?? "").font(.caption).foregroundStyle(Pal.ink.opacity(0.82)).lineLimit(1)
            }
            Spacer()
            Menu {
                Section("Voice") {
                    Picker("Voice", selection: Binding(get: { settings.selectedVoice?.id }, set: { state.selectVoice($0) })) {
                        ForEach(settings.voices) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                Section("Speed") {
                    Picker("Speed", selection: Binding(get: { settings.speed }, set: { settings.speed = $0; player.applySpeed() })) {
                        ForEach([0.8, 1.0, 1.15, 1.3, 1.5], id: \.self) { Text(String(format: "%g×", $0)).tag($0) }
                    }
                }
                if state.current?.nextURL != nil {
                    Button { Task { await state.playNextChapter() } } label: { Label("Next chapter", systemImage: "forward.end") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: Passages

    private var passages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(Array(player.chunks.enumerated()), id: \.offset) { i, text in
                        passage(i, text).id(i)
                            .onTapGesture { player.jump(to: i) }
                    }
                }
                .padding(.horizontal, 26).padding(.vertical, 90)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onChange(of: player.index) { _, i in withAnimation(.smooth(duration: 0.6)) { proxy.scrollTo(i, anchor: .center) } }
            .onAppear { proxy.scrollTo(player.index, anchor: .center) }
        }
    }

    @ViewBuilder private func passage(_ i: Int, _ text: String) -> some View {
        if i == player.index {
            if settings.wordHighlight {
                KaraokePassage(text: text, fontSize: 24, lineSpacing: 9)
            } else {
                Text(text).font(.system(size: 24, design: .rounded)).lineSpacing(9).foregroundStyle(Pal.ink)
            }
        } else {
            Text(text).font(.system(size: 24, design: .rounded)).lineSpacing(9)
                .foregroundStyle(Pal.ink.opacity(i < player.index ? 0.42 : 0.66))
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 14) {
            Slider(value: Binding(get: { scrub ?? Double(player.index) }, set: { scrub = $0 }),
                   in: 0...Double(max(1, player.chunks.count - 1))) { editing in
                // Only jump when you let go, so dragging doesn't request audio for every passage it passes.
                if !editing, let v = scrub { player.jump(to: Int(v.rounded())); scrub = nil }
            }
            .tint(Pal.accent)
            HStack {
                Text("Passage \((scrub.map { Int($0.rounded()) } ?? player.index) + 1)").contentTransition(.numericText())
                Spacer()
                Text("\(player.chunks.count) in this chapter")
            }
            .font(.caption).foregroundStyle(Pal.ink.opacity(0.82)).monospacedDigit()

            GlassEffectContainer(spacing: 22) {
                HStack(spacing: 22) {
                    roundButton("backward.fill", size: 58) { player.skip(by: -1) }
                    Button { player.togglePause() } label: {
                        Group {
                            if player.state == .loading { ProgressView().tint(Pal.paper) }
                            else { Image(systemName: player.state == .playing ? "pause.fill" : "play.fill").font(.system(size: 30)) }
                        }
                        .foregroundStyle(Pal.paper).frame(width: 82, height: 82)
                        .glassEffect(.regular.tint(Pal.accent).interactive(), in: Circle())
                    }.buttonStyle(.plain)
                    roundButton("forward.fill", size: 58) { player.skip(by: 1) }
                }
            }
            if let e = player.lastError {
                Text(e).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 18)
    }

    private func roundButton(_ symbol: String, size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Pal.ink).frame(width: size, height: size)
                .glassEffect(.regular.interactive(), in: Circle())
        }.buttonStyle(.plain)
    }
}
