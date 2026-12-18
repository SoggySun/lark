import Foundation
import Combine
import AVFoundation

// MARK: - Voices

enum VoiceKind: String, Codable, CaseIterable {
    case system       // Built-in macOS voices (free, offline)
    case elevenLabs   // Any voice in the user's ElevenLabs account, or added by ID
    case localServer  // A local OpenAI-compatible TTS server, e.g. Kokoro-FastAPI

    var label: String {
        switch self {
        case .system: return "macOS"
        case .elevenLabs: return "ElevenLabs"
        case .localServer: return "Local"
        }
    }
}

struct VoiceProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var kind: VoiceKind
    /// ElevenLabs voice_id, AVSpeech voice identifier, or the local server's voice name.
    var voiceID: String
    var note: String = ""
}

// MARK: - AI filter providers

enum ProviderKind: String, Codable, CaseIterable, Identifiable {
    case ollama, gemini, groq, openRouter, deepSeek, anthropic, openAI, xai, perplexity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ollama: return "Ollama (local, free)"
        case .gemini: return "Google Gemini"
        case .groq: return "Groq"
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .anthropic: return "Claude (Anthropic)"
        case .openAI: return "OpenAI"
        case .xai: return "Grok (xAI)"
        case .perplexity: return "Perplexity"
        }
    }

    var costNote: String {
        switch self {
        case .ollama: return "Runs on your Mac. Free forever, private, works offline."
        case .gemini: return "Free tier with rate limits."
        case .groq: return "Free tier with rate limits."
        case .openRouter: return "Free models end in “:free” and have rate limits."
        case .deepSeek: return "Paid, very cheap."
        case .anthropic: return "Paid, cheap for this job."
        case .openAI: return "Paid."
        case .xai: return "Paid."
        case .perplexity: return "Paid."
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .ollama: return "http://localhost:11434/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .groq: return "https://api.groq.com/openai/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .xai: return "https://api.x.ai/v1"
        case .perplexity: return "https://api.perplexity.ai"
        }
    }

    var defaultModel: String {
        switch self {
        case .ollama: return "llama3.2:3b"
        case .gemini: return "gemini-2.5-flash"
        case .groq: return "llama-3.1-8b-instant"
        case .openRouter: return "meta-llama/llama-3.3-70b-instruct:free"
        case .deepSeek: return "deepseek-chat"
        case .anthropic: return "claude-haiku-5-5"
        case .openAI: return "gpt-4o-mini"
        case .xai: return "grok-3-mini"
        case .perplexity: return "sonar"
        }
    }

    var needsKey: Bool { self != .ollama }
    var keychainAccount: String { "provider.\(rawValue)" }
}

struct ProviderConfig: Codable, Identifiable, Hashable {
    var kind: ProviderKind
    var enabled: Bool
    var model: String
    var baseURL: String
    var id: String { kind.rawValue }

    static func defaults() -> [ProviderConfig] {
        ProviderKind.allCases.map {
            ProviderConfig(kind: $0, enabled: $0 == .ollama, model: $0.defaultModel, baseURL: $0.defaultBaseURL)
        }
    }
}

// MARK: - Settings store

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()

    @Published var voices: [VoiceProfile] { didSet { save() } }
    @Published var selectedVoiceID: UUID? { didSet { save() } }
    @Published var elevenModel: String { didSet { save() } }
    @Published var localServerURL: String { didSet { save() } }
    @Published var localServerModel: String { didSet { save() } }
    @Published var providers: [ProviderConfig] { didSet { save() } }
    @Published var aiFilterEnabled: Bool { didSet { save() } }
    @Published var rulesFilterEnabled: Bool { didSet { save() } }
    @Published var speed: Double { didSet { save() } }
    @Published var showPlayerWhileReading: Bool { didSet { save() } }
    @Published var autoNextChapter: Bool { didSet { save() } }
    @Published var accent: String { didSet { save() } }
    /// ElevenLabs delivery: lower stability = more emotional range; higher style = more expressive.
    @Published var elevenStability: Double { didSet { save() } }
    @Published var elevenStyle: Double { didSet { save() } }
    /// Save what you listen to in the library.
    @Published var keepHistory: Bool { didSet { save() } }
    /// Remove finished items after this many days (0 = straight away, -1 = never).
    @Published var autoRemoveDays: Int { didSet { save() } }
    /// Fold away passages you've already heard in the reader.
    @Published var hideReadPassages: Bool { didSet { save() } }
    /// Light up each word as it's spoken.
    @Published var wordHighlight: Bool { didSet { save() } }

    private struct Stored: Codable {
        var voices: [VoiceProfile]
        var selectedVoiceID: UUID?
        var elevenModel: String
        var localServerURL: String
        var localServerModel: String
        var providers: [ProviderConfig]
        var aiFilterEnabled: Bool
        var rulesFilterEnabled: Bool
        var speed: Double
        var showPlayerWhileReading: Bool
        var autoNextChapter: Bool?
        var accent: String?
        var elevenStability: Double?
        var elevenStyle: Double?
        var voicesUpgraded: Bool?
        var keepHistory: Bool?
        var autoRemoveDays: Int?
        var hideReadPassages: Bool?
        var calmDefaults: Bool?
        var wordHighlight: Bool?
    }

    private let key = "lark.settings.v1"
    private var loading = true

    private init() {
        var s: Stored
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
            s = decoded
        } else {
            s = Stored(voices: [], selectedVoiceID: nil, elevenModel: "eleven_multilingual_v2",
                       localServerURL: "http://localhost:8880/v1", localServerModel: "kokoro",
                       providers: ProviderConfig.defaults(), aiFilterEnabled: true, rulesFilterEnabled: true,
                       speed: 1.0, showPlayerWhileReading: true, autoNextChapter: true)
        }
        if s.voicesUpgraded != true {
            Self.upgradeVoices(&s)
        }
        voices = s.voices
        selectedVoiceID = s.selectedVoiceID
        elevenModel = s.elevenModel
        localServerURL = s.localServerURL
        localServerModel = s.localServerModel
        // Keep any providers added in newer versions.
        var merged = s.providers
        for d in ProviderConfig.defaults() where !merged.contains(where: { $0.kind == d.kind }) { merged.append(d) }
        providers = merged
        aiFilterEnabled = s.aiFilterEnabled
        rulesFilterEnabled = s.rulesFilterEnabled
        speed = s.speed
        showPlayerWhileReading = s.showPlayerWhileReading
        autoNextChapter = s.autoNextChapter ?? true
        accent = Accent.all.contains { $0.name == s.accent } ? s.accent! : Accent.all[0].name
        if !UserDefaults.standard.bool(forKey: "lark.goldTheme") {
            accent = "Gold"
            UserDefaults.standard.set(true, forKey: "lark.goldTheme")
        }
        keepHistory = s.keepHistory ?? true
        autoRemoveDays = s.autoRemoveDays ?? -1
        hideReadPassages = s.hideReadPassages ?? false
        wordHighlight = s.wordHighlight ?? true
        if s.calmDefaults != true {
            // The floating mini player no longer pops up on its own; it's opt-in.
            showPlayerWhileReading = false
        }
        elevenStability = s.elevenStability ?? 0.4
        elevenStyle = s.elevenStyle ?? 0.35
        loading = false
        save()
    }

    /// One-time upgrade: swap the flat "compact" starter voice for the most natural voices installed,
    /// and move ElevenLabs from the fast-but-flat Flash model to the narration model.
    private static func upgradeVoices(_ s: inout Stored) {
        let natural = VoiceCatalog.naturalSystemVoices()
        s.voices.removeAll { $0.kind == .system && $0.voiceID.contains(".compact.") }
        for v in natural.reversed() where !s.voices.contains(where: { $0.voiceID == v.identifier }) {
            s.voices.insert(VoiceProfile(name: v.name, kind: .system, voiceID: v.identifier, note: VoiceCatalog.label(v)), at: 0)
        }
        if s.voices.isEmpty, let any = VoiceCatalog.bestSystemVoice() {
            s.voices = [VoiceProfile(name: any.name, kind: .system, voiceID: any.identifier, note: VoiceCatalog.label(any))]
        }
        if !s.voices.contains(where: { $0.id == s.selectedVoiceID }) {
            // Prefer an ElevenLabs voice if one was added, otherwise the most natural Mac voice.
            s.selectedVoiceID = (s.voices.first { $0.kind == .elevenLabs } ?? s.voices.first)?.id
        }
        if s.elevenModel == "eleven_flash_v2_5" { s.elevenModel = "eleven_multilingual_v2" }
        s.voicesUpgraded = true
    }

    private func save() {
        guard !loading else { return }
        let s = Stored(voices: voices, selectedVoiceID: selectedVoiceID, elevenModel: elevenModel,
                       localServerURL: localServerURL, localServerModel: localServerModel, providers: providers,
                       aiFilterEnabled: aiFilterEnabled, rulesFilterEnabled: rulesFilterEnabled, speed: speed,
                       showPlayerWhileReading: showPlayerWhileReading, autoNextChapter: autoNextChapter,
                       accent: accent, elevenStability: elevenStability, elevenStyle: elevenStyle, voicesUpgraded: true,
                       keepHistory: keepHistory, autoRemoveDays: autoRemoveDays, hideReadPassages: hideReadPassages,
                       calmDefaults: true, wordHighlight: wordHighlight)
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
    }

    var selectedVoice: VoiceProfile? {
        voices.first { $0.id == selectedVoiceID } ?? voices.first
    }

    func addVoice(_ v: VoiceProfile) {
        if let i = voices.firstIndex(where: { $0.kind == v.kind && $0.voiceID == v.voiceID }) {
            voices[i].name = v.name
            return
        }
        voices.append(v)
        if selectedVoiceID == nil { selectedVoiceID = v.id }
    }

    /// Runs after launch, when macOS has finished listing voices: adds any natural voices that are missing,
    /// and moves off a robotic voice once if a natural one is available.
    func ensureNaturalVoices() {
        let natural = VoiceCatalog.naturalSystemVoices()
        NSLog("Canto: %d natural Mac voices found", natural.count)
        for v in natural.reversed() where !voices.contains(where: { $0.voiceID == v.identifier }) {
            voices.insert(VoiceProfile(name: v.name, kind: .system, voiceID: v.identifier, note: VoiceCatalog.label(v)), at: 0)
        }
        // Never leave a joke voice selected.
        if let current = selectedVoice, current.kind == .system,
           let cv = AVSpeechSynthesisVoice(identifier: current.voiceID), VoiceCatalog.isNovelty(cv),
           let best = VoiceCatalog.bestSystemVoice() {
            addVoice(VoiceProfile(name: best.name, kind: .system, voiceID: best.identifier, note: VoiceCatalog.label(best)))
            selectedVoiceID = voices.first { $0.voiceID == best.identifier }?.id
            voices.removeAll { $0.id == current.id }
        }
        let key = "lark.voices.naturalSwitchDone"
        guard !UserDefaults.standard.bool(forKey: key), let best = natural.first,
              let current = selectedVoice, current.kind == .system,
              let cv = AVSpeechSynthesisVoice(identifier: current.voiceID), VoiceCatalog.rank(cv) <= 1
        else { return }
        selectedVoiceID = voices.first { $0.voiceID == best.identifier }?.id
        voices.removeAll { $0.kind == .system && $0.id != selectedVoiceID && (AVSpeechSynthesisVoice(identifier: $0.voiceID).map(VoiceCatalog.isNovelty) ?? false) }
        UserDefaults.standard.set(true, forKey: key)
    }

    var elevenLabsKey: String? {
        get { Keychain.get("elevenlabs") }
        set { Keychain.set(newValue, for: "elevenlabs"); objectWillChange.send() }
    }
}

/// Finds the best-sounding voices built into macOS.
enum VoiceCatalog {
    /// Siri and neural voices sound far more human than the classic ones.
    /// Joke and retro voices (Zarvox, Bells, Whisper…) are never picked automatically.
    private static let novelty: Set<String> = ["Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles", "Cellos", "Good News",
                                               "Jester", "Organ", "Superstar", "Trinoids", "Whisper", "Wobble", "Zarvox",
                                               "Junior", "Ralph", "Fred", "Kathy"]

    static func isNovelty(_ v: AVSpeechSynthesisVoice) -> Bool { novelty.contains(v.name) }

    /// The least robotic of the classic voices every Mac has.
    private static let goodClassic: [String] = ["Samantha", "Daniel", "Karen", "Moira", "Tessa", "Alex", "Serena", "Fiona", "Rishi"]

    static func rank(_ v: AVSpeechSynthesisVoice) -> Int {
        let id = v.identifier.lowercased()
        if isNovelty(v) { return -1 }
        if id.contains("siri") { return 5 }
        if id.contains("neural") || id.contains("gryphon") { return 4 }
        if v.quality == .premium { return 3 }
        if v.quality == .enhanced { return 2 }
        if goodClassic.contains(v.name) && !id.contains("eloquence") { return 1 }
        return 0
    }

    static func label(_ v: AVSpeechSynthesisVoice) -> String {
        let kind = ["Novelty", "Basic", "Classic", "Enhanced", "Premium", "Neural", "Siri"][rank(v) + 1]
        return "\(kind) · \(v.language)"
    }

    static func englishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { a, b in
                if rank(a) != rank(b) { return rank(a) > rank(b) }
                if rank(a) == 1, let ia = goodClassic.firstIndex(of: a.name), let ib = goodClassic.firstIndex(of: b.name), ia != ib { return ia < ib }
                // Same quality: British and American English first, then alphabetical.
                let pa = a.language == "en-GB" || a.language == "en-US", pb = b.language == "en-GB" || b.language == "en-US"
                if pa != pb { return pa }
                return a.name < b.name
            }
    }

    static func naturalSystemVoices() -> [AVSpeechSynthesisVoice] {
        englishVoices().filter { rank($0) >= 2 }
    }

    static func bestSystemVoice() -> AVSpeechSynthesisVoice? {
        englishVoices().first

    }

    static var hasNaturalVoice: Bool { !naturalSystemVoices().isEmpty }
}
