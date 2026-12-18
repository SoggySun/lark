import SwiftUI

/// The text set like a book. Click any passage to hear it from there.
struct ReaderView: View {
    let item: ReadingItem
    @EnvironmentObject var player: SpeechPlayer
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @State private var showEarlier = false

    /// True when this item is the one loaded in the player.
    private var isLive: Bool { state.current?.id == item.id && player.chunks.count == item.chunks.count }
    private var current: Int { isLive ? player.index : (item.isFinished ? -1 : item.position) }
    private var chunks: [String] { item.chunks }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header.padding(.bottom, Spacing.section)

                    let firstShown = hiddenCount
                    if firstShown > 0 {
                        Button { withAnimation(.easeOut(duration: 0.2)) { showEarlier = true } } label: {
                            Text("\(firstShown) earlier passage\(firstShown == 1 ? "" : "s") hidden · Show")
                        }
                        .buttonStyle(QuietButtonStyle())
                        .padding(.bottom, 14)
                    }

                    ForEach(firstShown..<chunks.count, id: \.self) { i in
                        PassageView(text: chunks[i],
                                    role: i == current ? .current : (i < current ? .read : .upcoming),
                                    loading: isLive && i == current && player.state == .loading,
                                    karaoke: isLive && i == current && settings.wordHighlight && player.state != .idle,
                                    onTap: { state.play(item, from: i) })
                            .equatable()
                            .id(i)
                    }

                    footer.padding(.top, 34)
                }
                .padding(.horizontal, Spacing.gutter + 16)
                .padding(.top, Spacing.top)
                .padding(.bottom, Spacing.bottom + 24)
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            .onChange(of: player.index) { _, i in
                guard isLive else { return }
                withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
            .onAppear {
                if current > 0 { proxy.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
        }
    }

    private var hiddenCount: Int {
        guard settings.hideReadPassages, !showEarlier, current > 1 else { return 0 }
        return current - 1 // keep the one just before for context
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.source.uppercased())
                .font(.system(size: 10.5, weight: .semibold)).tracking(1.4)
                .foregroundStyle(.secondary)
            Text(item.title)
                .font(.reading(30, weight: .semibold))
                .tracking(-0.3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Text(meta).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Button(settings.hideReadPassages ? "Show Read" : "Hide Read") {
                    settings.hideReadPassages.toggle(); showEarlier = false
                }
                if let u = item.url, let url = URL(string: u) {
                    Button { NSWorkspace.shared.open(url) } label: { Label("Open Page", systemImage: "arrow.up.right") }
                }
                if item.nextURL != nil {
                    Button { Task { await state.playNextChapter() } } label: { Label("Next Chapter", systemImage: "arrow.right") }
                }
            }
            .buttonStyle(QuietButtonStyle())
            .labelStyle(.titleOnly)
            Rectangle().fill(Palette.hairline).frame(height: 1).padding(.top, 8)
        }
    }

    private var footer: some View {
        VStack(alignment: .center, spacing: 10) {
            Rectangle().fill(Palette.hairline).frame(width: 40, height: 1)
            if item.nextURL != nil {
                Text(settings.autoNextChapter ? "The next chapter follows automatically." : "Auto next chapter is off.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var meta: String {
        let words = item.wordCount
        let mins = max(1, Int((Double(words) / (165 * settings.speed)).rounded()))
        return "\(words.formatted()) words · \(mins) min"
    }
}

struct PassageView: View, Equatable {
    enum Role { case current, read, upcoming }
    let text: String
    let role: Role
    let loading: Bool
    var karaoke = false
    let onTap: () -> Void

    static func == (a: PassageView, b: PassageView) -> Bool {
        a.text == b.text && a.role == b.role && a.loading == b.loading && a.karaoke == b.karaoke
    }

    @State private var hover = false

    var body: some View {
        Group {
            if karaoke {
                // Words light up in time with the voice (Encore's lyrics effect).
                KaraokePassage(text: text, fontSize: 18.5, lineSpacing: 8)
            } else {
                Text(text)
                    .font(.reading(18.5))
                    .lineSpacing(8)
                    .foregroundStyle(Palette.ink.opacity(opacity))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
            .padding(.vertical, 9)
            .overlay(alignment: .leading) {
                // A thin mark in the margin beside the passage being read.
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2.5)
                    .padding(.vertical, 12)
                    .offset(x: -22)
                    .opacity(role == .current ? 1 : 0)
            }
            .overlay(alignment: .topLeading) {
                if loading {
                    ProgressView().controlSize(.mini).offset(x: -46, y: 12)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .onHover { hover = $0 }
            .pointingHandCursor()
            .help("Read from here")
            .animation(.easeInOut(duration: 0.25), value: role)
            .animation(.easeOut(duration: 0.12), value: hover)
    }

    private var opacity: Double {
        switch role {
        case .current: return 1
        case .read: return hover ? 0.75 : 0.38
        case .upcoming: return hover ? 1 : 0.74
        }
    }
}

// MARK: - New reading

struct NewReadingView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var nav: Navigation
    @State private var input = ""
    @State private var skipClutter = true
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.section) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("New reading").font(.reading(30, weight: .semibold)).tracking(-0.3)
                    Text("Paste a chapter link or any text. Canto removes clutter and reads it aloud.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 0) {
                    TextField("Paste a link or some text…", text: $input, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.reading(16))
                        .lineLimit(3...12)
                        .focused($focused)
                        .padding(16)
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                    HStack(spacing: 12) {
                        Text(detectLabel).font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        if !isLink {
                            Toggle("Skip clutter", isOn: $skipClutter).toggleStyle(.checkbox).font(.system(size: 12))
                        }
                        Button(action: listen) { Text("Listen").frame(minWidth: 56) }
                            .buttonStyle(.larkPrimary)
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(input.isBlank || state.isWorking)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(focused ? Color.accentColor.opacity(0.6) : Palette.hairline, lineWidth: 1))

                if state.isWorking || state.status.hasPrefix("That") || state.status.contains("couldn") {
                    HStack(spacing: 8) {
                        if state.isWorking { ProgressView().controlSize(.small) }
                        Text(state.status).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("OR READ FROM").font(.system(size: 10.5, weight: .semibold)).tracking(1.2).foregroundStyle(.tertiary)
                        .padding(.bottom, 6)
                    SourceRow(symbol: "safari", title: "Current browser tab", detail: "Safari, Chrome, Arc, Brave or Edge — follows next-chapter links") {
                        Task { await state.readBrowserTab() }
                    }
                    SourceRow(symbol: "macwindow", title: "Front window", detail: "The app you were just using", keys: "⌥⌘W") {
                        Task { await state.readWindow() }
                    }
                    SourceRow(symbol: "doc.on.clipboard", title: "Clipboard", detail: "The last thing you copied") {
                        Task { await state.readClipboard() }
                    }
                }

                Text("Anywhere on your Mac: select text and press ⌥⌘R, or right-click → Services → Read with Canto.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.top, Spacing.top).padding(.bottom, Spacing.bottom)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { focused = true }
    }

    private var isLink: Bool {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.contains(" ") && !t.contains("\n") && (t.hasPrefix("http") || t.range(of: #"^[\w-]+(\.[\w-]+)+(/\S*)?$"#, options: .regularExpression) != nil)
    }

    private var detectLabel: String {
        if input.isBlank { return "⌘↩ to listen" }
        if isLink { return settings.autoNextChapter ? "Link · continues to the next chapter" : "Link" }
        let words = input.split(whereSeparator: { $0.isWhitespace }).count
        return "\(words.formatted()) words · about \(max(1, words / 165)) min"
    }

    private func listen() {
        let text = input
        guard !text.isBlank else { return }
        nav.composing = false
        nav.viewingID = nil
        if isLink {
            Task { await state.readURL(string: text) }
        } else {
            Task { await state.read(text: text, clean: skipClutter, source: "Pasted text") }
        }
        input = ""
    }
}

private struct SourceRow: View {
    let symbol: String
    let title: String
    let detail: String
    var keys: String? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if let keys { KeyCap(keys: keys) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Palette.wash : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
