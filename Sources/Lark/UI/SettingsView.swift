import SwiftUI
import AppKit
import AVFoundation

// MARK: - Settings window

enum SettingsSection: Int, CaseIterable, Identifiable {
    case voices, cleanup, library, general
    var id: Int { rawValue }
    var title: String {
        switch self { case .voices: return "Voices"; case .cleanup: return "Clean-up"; case .library: return "Library"; case .general: return "General" }
    }
    var subtitle: String {
        switch self {
        case .voices: return "Who reads to you, and how they sound."
        case .cleanup: return "How Canto decides what's worth reading."
        case .library: return "What Canto keeps, and for how long."
        case .general: return "Permissions, shortcuts and appearance."
        }
    }
    var symbol: String {
        switch self { case .voices: return "waveform"; case .cleanup: return "wand.and.stars"; case .library: return "books.vertical"; case .general: return "gearshape" }
    }
}

@MainActor
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var section: SettingsSection = .voices
}

/// Settings in Lark's own design: a sidebar of sections, pages on the same dark paper as the app.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(tab: Int = 0) {
        SettingsNav.shared.section = SettingsSection(rawValue: tab) ?? .voices
        if window == nil {
            let state = AppState.shared
            let root = SettingsRoot()
                .environmentObject(state)
                .environmentObject(state.settings)
                .environmentObject(state.player)
                .environmentObject(state.library)
                .environmentObject(SettingsNav.shared)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Settings"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = false
            w.minSize = NSSize(width: 760, height: 520)
            w.contentView = NSHostingView(rootView: root)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsRoot: View {
    @EnvironmentObject var nav: SettingsNav
    @EnvironmentObject var settings: Settings

    var body: some View {
        let accent = Accent.color(settings.accent)
        HStack(spacing: 0) {
            // Sidebar
            VStack(alignment: .leading, spacing: 2) {
                Color.clear.frame(height: 40) // room for the window buttons
                Text("Settings").font(.reading(22, weight: .semibold)).padding(.horizontal, 12).padding(.bottom, 14)
                ForEach(SettingsSection.allCases) { s in
                    SettingsSidebarRow(section: s, selected: nav.section == s) { nav.section = s }
                }
                Spacer()
                HStack(spacing: 8) {
                    LarkMark(size: 22)
                    Text("Canto").font(.system(size: 12, weight: .semibold))
                    Text("0.1").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .padding(12)
            }
            .padding(.horizontal, 10)
            .frame(width: 220)
            .frame(maxHeight: .infinity)
            .background(Palette.sidebar)
            .overlay(alignment: .trailing) { Rectangle().fill(Palette.hairline).frame(width: 1) }

            // Page
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(nav.section.title).font(.reading(28, weight: .semibold)).tracking(-0.3)
                    Text(nav.section.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 4)

                Group {
                    switch nav.section {
                    case .voices: VoicesTab()
                    case .cleanup: FilterTab()
                    case .library: LibrarySettingsTab()
                    case .general: GeneralTab()
                    }
                }
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .id(nav.section)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.paper)
        }
        .ignoresSafeArea()
        // Every plain button in Settings gets Lark's style; toggles and sliders use the accent.
        .buttonStyle(.lark)
        .tint(accent)
        .accentColor(accent)
    }
}

private struct SettingsSidebarRow: View {
    let section: SettingsSection
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor.opacity(0.18) : Palette.wash))
                Text(section.title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.16) : (hover ? Palette.wash : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Library

struct LibrarySettingsTab: View {
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var library: Library
    @State private var cacheSize = 0
    @State private var confirmClearAll = false

    var body: some View {
        let finished = library.items.filter(\.isFinished).count
        Form {
            Section("History") {
                Toggle("Save what I listen to", isOn: $settings.keepHistory)
                Picker("Remove finished readings", selection: $settings.autoRemoveDays) {
                    Text("Never").tag(-1)
                    Text("As soon as they finish").tag(0)
                    Text("After a day").tag(1)
                    Text("After a week").tag(7)
                    Text("After a month").tag(30)
                }
                .onChange(of: settings.autoRemoveDays) { _, d in library.applyAutoRemove(days: d) }
                Text(settings.keepHistory
                     ? "Your library keeps your place in each reading so you can pick it up later."
                     : "Nothing is saved. Each reading disappears when you start another.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Clean up now") {
                LabeledContent("\(library.items.count) readings, \(finished) finished") {
                    HStack {
                        Button("Remove Finished") { library.clearFinished() }.disabled(finished == 0)
                        Button("Remove All…", role: .destructive) { confirmClearAll = true }.disabled(library.items.isEmpty)
                    }
                }
            }
            Section("Audio cache") {
                LabeledContent("Saved audio: \(ByteCountFormatter.string(fromByteCount: Int64(cacheSize), countStyle: .file))") {
                    Button("Clear") { AudioCache.clear(); cacheSize = 0 }
                }
                Text("Replaying something you've already heard uses the saved audio, so it costs no ElevenLabs credits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { cacheSize = AudioCache.sizeBytes() }
        .confirmationDialog("Remove everything from your library?", isPresented: $confirmClearAll) {
            Button("Remove All", role: .destructive) { library.clearAll() }
        } message: { Text("This can't be undone.") }
    }
}

// MARK: - Voices

struct VoicesTab: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings

    @State private var elevenKey = ""
    @State private var elevenVoices: [ElevenVoice] = []
    @State private var elevenMessage = ""
    @State private var loadingEleven = false
    @State private var manualName = ""
    @State private var manualID = ""
    @State private var systemVoiceID = ""
    @State private var localVoiceName = "bm_george"
    @State private var localDisplayName = ""

    private let elevenModels = [
        ("eleven_multilingual_v2", "Multilingual v2 — most natural narration (recommended)"),
        ("eleven_v3", "v3 — most expressive, a little slower"),
        ("eleven_turbo_v2_5", "Turbo v2.5 — faster, slightly flatter"),
        ("eleven_flash_v2_5", "Flash v2.5 — fastest and cheapest, flattest"),
    ]

    var body: some View {
        Form {
            if !VoiceCatalog.hasNaturalVoice && !settings.voices.contains(where: { $0.kind != .system }) {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Your Mac only has robotic-sounding voices installed", systemImage: "exclamationmark.bubble")
                            .font(.headline)
                        Text("Apple keeps its Siri voices for its own apps. For a natural voice, either add your ElevenLabs key below (for Callum and others), or download a free Premium voice: open Spoken Content, click the ⓘ next to System Voice, choose Manage Voices, and download an English voice marked Premium, such as Ava, Zoe or Jamie. Canto switches to it automatically.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Spoken Content Settings") {
                            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") {
                                NSWorkspace.shared.open(u)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("My voices") {
                if settings.voices.isEmpty { Text("No voices yet. Add one below.").foregroundStyle(.secondary) }
                ForEach(settings.voices) { v in
                    HStack {
                        Image(systemName: settings.selectedVoiceID == v.id ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(settings.selectedVoiceID == v.id ? Color.accentColor : Color.secondary)
                            .onTapGesture { state.selectVoice(v.id) }
                        VStack(alignment: .leading) {
                            Text(v.name)
                            Text([v.kind.label, v.note].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Preview") { preview(v) }
                        Button(role: .destructive) {
                            settings.voices.removeAll { $0.id == v.id }
                            if settings.selectedVoiceID == v.id { settings.selectedVoiceID = settings.voices.first?.id }
                        } label: { Image(systemName: "trash") }
                    }
                }
            }

            Section("ElevenLabs") {
                HStack {
                    SecureField("API key", text: $elevenKey)
                    Button("Save") { settings.elevenLabsKey = elevenKey; Task { await loadEleven() } }
                }
                Picker("Model", selection: $settings.elevenModel) {
                    ForEach(elevenModels, id: \.0) { Text($0.1).tag($0.0) }
                }
                LabeledContent {
                    HStack {
                        Text("Calm").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $settings.elevenStyle, in: 0...0.8)
                        Text("Dramatic").font(.caption).foregroundStyle(.secondary)
                    }
                } label: { Text("Expressiveness") }
                LabeledContent {
                    HStack {
                        Text("Varied").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $settings.elevenStability, in: 0.2...0.9)
                        Text("Steady").font(.caption).foregroundStyle(.secondary)
                    }
                } label: { Text("Delivery") }
                Text("For storytelling, keep Delivery towards Varied and add some Expressiveness. Very low values can sound unstable.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(loadingEleven ? "Loading…" : "Load my ElevenLabs voices") { Task { await loadEleven() } }
                        .disabled(loadingEleven)
                    Button("Browse voice library") { open("https://elevenlabs.io/app/voice-library") }
                    Button("Design a new voice") { open("https://elevenlabs.io/app/voice-lab") }
                }
                Text("Voices you add from the library, design, or clone in ElevenLabs show up here after you load your voices again.")
                    .font(.caption).foregroundStyle(.secondary)
                if !elevenMessage.isEmpty { Text(elevenMessage).font(.caption).foregroundStyle(.secondary) }

                ForEach(elevenVoices) { v in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(v.name)
                            Text([v.category, v.description].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if settings.voices.contains(where: { $0.kind == .elevenLabs && $0.voiceID == v.id }) {
                            Text("Added").foregroundStyle(.secondary)
                        } else {
                            Button("Add") {
                                settings.addVoice(VoiceProfile(name: v.name, kind: .elevenLabs, voiceID: v.id, note: v.category))
                            }
                        }
                    }
                }

                HStack {
                    TextField("Name", text: $manualName)
                    TextField("Voice ID", text: $manualID)
                    Button("Add by ID") {
                        let id = manualID.trimmingCharacters(in: .whitespaces)
                        guard !id.isEmpty else { return }
                        settings.addVoice(VoiceProfile(name: manualName.isEmpty ? "ElevenLabs voice" : manualName,
                                                       kind: .elevenLabs, voiceID: id, note: "Added by ID"))
                        manualName = ""; manualID = ""
                    }
                }
            }

            Section("Free Mac voices") {
                HStack {
                    Picker("Voice", selection: $systemVoiceID) {
                        ForEach(systemVoices, id: \.identifier) { v in
                            Text("\(v.name) — \(VoiceCatalog.label(v))").tag(v.identifier)
                        }
                    }
                    Button("Preview") {
                        guard let v = AVSpeechSynthesisVoice(identifier: systemVoiceID) else { return }
                        preview(VoiceProfile(name: v.name, kind: .system, voiceID: v.identifier))
                    }
                    Button("Add") {
                        guard let v = AVSpeechSynthesisVoice(identifier: systemVoiceID) else { return }
                        settings.addVoice(VoiceProfile(name: v.name, kind: .system, voiceID: v.identifier, note: VoiceCatalog.label(v)))
                    }
                }
                Text("Siri and Neural voices sound the most human. Standard voices sound robotic. Download more in System Settings → Accessibility → Spoken Content → System Voice → Manage Voices.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Local voice server (free, unlimited)") {
                TextField("Server address", text: $settings.localServerURL)
                TextField("Model", text: $settings.localServerModel)
                HStack {
                    TextField("Display name", text: $localDisplayName)
                    TextField("Voice name", text: $localVoiceName)
                    Button("Add") {
                        let id = localVoiceName.trimmingCharacters(in: .whitespaces)
                        guard !id.isEmpty else { return }
                        settings.addVoice(VoiceProfile(name: localDisplayName.isEmpty ? id : localDisplayName,
                                                       kind: .localServer, voiceID: id, note: "Local"))
                    }
                }
                Text("Works with any OpenAI-style speech server, such as Kokoro-FastAPI. Deep British male Kokoro voices include bm_george, bm_lewis and bm_daniel.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            elevenKey = settings.elevenLabsKey ?? ""
            if systemVoiceID.isEmpty { systemVoiceID = systemVoices.first?.identifier ?? "" }
        }
    }

    private var systemVoices: [AVSpeechSynthesisVoice] {
        VoiceCatalog.englishVoices()
    }

    private func preview(_ v: VoiceProfile) {
        state.player.play(paragraphs: ["Hi, I'm \(v.name). This is how I'll sound reading your chapters."], voice: v)
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    private func loadEleven() async {
        guard let key = settings.elevenLabsKey else { elevenMessage = "Add your API key first."; return }
        loadingEleven = true
        defer { loadingEleven = false }
        do {
            elevenVoices = try await ElevenLabs.listVoices(key: key)
            var msg = "\(elevenVoices.count) voices in your account."
            if let u = try? await ElevenLabs.usage(key: key), u.limit > 0 {
                msg += " Credits used this month: \(u.used.formatted()) of \(u.limit.formatted())."
            }
            elevenMessage = msg
        } catch {
            elevenMessage = error.localizedDescription
        }
    }
}

// MARK: - Spam filter

struct FilterTab: View {
    @EnvironmentObject var settings: Settings

    var body: some View {
        Form {
            Section {
                Toggle("Remove common clutter with built-in rules (free, instant)", isOn: $settings.rulesFilterEnabled)
                Toggle("Use an AI model to spot spam the rules miss", isOn: $settings.aiFilterEnabled)
                Text("Canto sends only the first few lines of each paragraph and asks the model which ones to skip, so each page costs very little. Enabled providers are tried from top to bottom; if one fails or hits its limit, the next one is used.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("AI providers (tried in this order)") {
                ForEach(Array(settings.providers.enumerated()), id: \.element.id) { i, _ in
                    ProviderRow(index: i)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ProviderRow: View {
    @EnvironmentObject var settings: Settings
    let index: Int
    @State private var key = ""
    @State private var testResult = ""
    @State private var testing = false

    var body: some View {
        let cfg = settings.providers[index]
        DisclosureGroup {
            TextField("Model", text: $settings.providers[index].model)
            TextField("Address", text: $settings.providers[index].baseURL)
            if cfg.kind.needsKey {
                HStack {
                    SecureField("API key", text: $key)
                    Button("Save") { Keychain.set(key, for: cfg.kind.keychainAccount) }
                }
            } else {
                Text("Install Ollama from ollama.com, then run:  ollama pull \(cfg.model)")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
            HStack {
                Button(testing ? "Testing…" : "Test") { Task { await test() } }.disabled(testing)
                Text(testResult).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        } label: {
            HStack {
                Toggle("", isOn: $settings.providers[index].enabled).labelsHidden()
                VStack(alignment: .leading) {
                    Text(cfg.kind.title)
                    Text(cfg.kind.costNote).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { move(-1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0)
                Button { move(1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == settings.providers.count - 1)
            }
            .buttonStyle(.borderless)
        }
        .onAppear { key = Keychain.get(cfg.kind.keychainAccount) ?? "" }
    }

    private func move(_ d: Int) {
        let j = index + d
        guard settings.providers.indices.contains(j) else { return }
        settings.providers.swapAt(index, j)
    }

    private func test() async {
        testing = true
        defer { testing = false }
        let cfg = settings.providers[index]
        if cfg.kind.needsKey && !key.isEmpty { Keychain.set(key, for: cfg.kind.keychainAccount) }
        let sample = ["Chapter 12: The Gate", "Please vote with power stones!", "The gate groaned open as Lin stepped through.",
                      "Next Chapter >>", "Support me on Patreon for 10 advance chapters!"]
        let prompt = sample.enumerated().map { "[\($0.offset)] \($0.element)" }.joined(separator: "\n")
        do {
            let reply = try await AIClient.complete(
                system: "Reply with ONLY JSON like {\"skip\":[1]} listing paragraph numbers that are not story text.",
                user: prompt, config: cfg)
            let skip = ContentCleaner.parseIndices(reply)
            testResult = "Works. Skipped \(skip.map(String.init).joined(separator: ", ")) (expected 1, 3, 4)."
        } catch {
            testResult = error.localizedDescription
        }
    }
}

// MARK: - General

struct GeneralTab: View {
    @EnvironmentObject var settings: Settings
    @State private var cacheSize = 0
    @State private var axTrusted = TextCapture.hasAccessibility
    @State private var screenOK = ScreenOCR.hasPermission

    var body: some View {
        Form {
            Section("Permissions") {
                permissionRow("Accessibility", ok: axTrusted,
                              detail: "Needed to read selected text and window contents.") {
                    TextCapture.requestAccessibility()
                    openPane("Privacy_Accessibility")
                }
                permissionRow("Screen Recording", ok: screenOK,
                              detail: "Only used when an app hides its text, so Canto can scan the screen instead.") {
                    ScreenOCR.requestPermission()
                    openPane("Privacy_ScreenCapture")
                }
                Button("Check again") { axTrusted = TextCapture.hasAccessibility; screenOK = ScreenOCR.hasPermission }
            }
            Section("Shortcuts (work in any app)") {
                shortcut("⌥⌘R", "Read selection, or the page if nothing is selected")
                shortcut("⌥⌘W", "Read the whole window")
                shortcut("⌥⌘P", "Pause / resume")
                shortcut("⌥⌘→  /  ⌥⌘←", "Next / previous passage")
                shortcut("⌥⌘.", "Stop")
                Text("Right-click selected text → Services → Read with Canto also works in most apps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                LabeledContent("Accent") {
                    HStack(spacing: 10) {
                        ForEach(Accent.all, id: \.name) { a in
                            Circle().fill(a.color).frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(.white, lineWidth: settings.accent == a.name ? 2 : 0).padding(-3))
                                .onTapGesture { settings.accent = a.name }
                                .help(a.name)
                        }
                    }
                }
            }
            Section("Player") {
                Toggle("Show the mini player when reading starts and this window is closed", isOn: $settings.showPlayerWhileReading)
                Toggle("Carry on to the next chapter automatically", isOn: $settings.autoNextChapter)
                Toggle("Light up each word as it's read", isOn: $settings.wordHighlight)
            }
        }
        .formStyle(.grouped)
        .onAppear { cacheSize = AudioCache.sizeBytes() }
    }

    private func permissionRow(_ name: String, ok: Bool, detail: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? Color.green : Color.orange)
            VStack(alignment: .leading) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !ok { Button("Allow…", action: action) }
        }
    }

    private func shortcut(_ keys: String, _ what: String) -> some View {
        HStack {
            Text(keys).font(.body.monospaced()).frame(width: 130, alignment: .leading)
            Text(what)
        }
    }

    private func openPane(_ anchor: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(u)
        }
    }
}
