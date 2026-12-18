import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var settings: Settings
    @Environment(\.dismiss) private var dismiss
    @State private var elevenKey = ""
    @State private var loadingVoices = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Voice") {
                    Picker("Reading voice", selection: Binding(get: { settings.selectedVoice?.id }, set: { state.selectVoice($0) })) {
                        ForEach(settings.voices) { v in Text(v.name).tag(Optional(v.id)) }
                    }
                    Text("Download Enhanced or Premium voices in Settings → Accessibility → Spoken Content → Voices for a more natural sound.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("ElevenLabs") {
                    SecureField("API key", text: $elevenKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(saveKey)
                    Button { saveKey(); Task { await loadVoices() } } label: {
                        HStack { Text("Load my voices"); if loadingVoices { Spacer(); ProgressView() } }
                    }.disabled(elevenKey.isEmpty || loadingVoices)
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
                Section("Reading") {
                    HStack { Text("Speed"); Slider(value: $settings.speed, in: 0.7...1.5, step: 0.05); Text(String(format: "%.2g×", settings.speed)).monospacedDigit() }
                    Toggle("Highlight words as they're spoken", isOn: $settings.wordHighlight)
                    Toggle("Carry on to the next chapter", isOn: $settings.autoNextChapter)
                    Toggle("Remember what I listen to", isOn: $settings.keepHistory)
                }
                Section {
                    Toggle("Skip clutter with rules", isOn: $settings.rulesFilterEnabled)
                    Toggle("Also tidy with AI", isOn: $settings.aiFilterEnabled)
                    if settings.aiFilterEnabled {
                        ForEach($settings.providers) { $p in ProviderRow(config: $p) }
                    }
                } header: { Text("Clean-up") } footer: {
                    Text("AI clean-up sends short snippets of the page to the providers you switch on. Keys stay in this iPhone's Keychain.")
                }
                Section("About") {
                    LabeledContent("Canto", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "")
                    Text("Everything you read and every book is stored encrypted on this iPhone.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .larkPage()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { elevenKey = settings.elevenLabsKey ?? "" }
            .onDisappear { saveKey() }
        }
    }

    private func saveKey() {
        let k = elevenKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.elevenLabsKey = k.isEmpty ? nil : k
    }

    private func loadVoices() async {
        loadingVoices = true; defer { loadingVoices = false }
        do {
            let voices = try await ElevenLabs.listVoices(key: elevenKey.trimmingCharacters(in: .whitespacesAndNewlines))
            for v in voices { settings.addVoice(VoiceProfile(name: v.name, kind: .elevenLabs, voiceID: v.id, note: v.category)) }
            message = "Added \(voices.count) voices."
        } catch { message = error.localizedDescription }
    }
}

private struct ProviderRow: View {
    @Binding var config: ProviderConfig
    @State private var key = ""
    var body: some View {
        VStack(alignment: .leading) {
            Toggle(config.kind.title, isOn: $config.enabled)
            if config.enabled && config.kind.needsKey {
                SecureField("API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: key) { _, v in Keychain.set(v.isEmpty ? nil : v, for: config.kind.keychainAccount) }
            }
        }
        .onAppear { key = Keychain.get(config.kind.keychainAccount) ?? "" }
    }
}
