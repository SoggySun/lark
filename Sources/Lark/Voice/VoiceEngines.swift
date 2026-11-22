import Foundation
import CryptoKit

enum VoiceError: LocalizedError {
    case missingKey
    case http(Int, String)
    case badURL

    var errorDescription: String? {
        switch self {
        case .missingKey: return "Add your ElevenLabs API key in Settings → Voices."
        case .http(let c, let b):
            let lower = b.lowercased()
            if c == 429 { return "ElevenLabs is busy (too many requests at once). Try again in a moment." }
            if c == 401 { return "ElevenLabs didn't accept your API key. Check it in Settings → Voices." }
            if lower.contains("quota") || lower.contains("credits") || c == 402 { return "You're out of ElevenLabs credits for this month." }
            if lower.contains("voice_not_found") { return "That ElevenLabs voice isn't in your account any more." }
            return "Voice error \(c). \(b.prefix(120))"
        case .badURL: return "The local voice server address isn't valid."
        }
    }
}

/// Saves generated audio so re-reading the same text never costs credits twice.
enum AudioCache {
    private static let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Lark/audio", isDirectory: true)
        SecureStore.lockDown(d)
        return d
    }()

    /// Encrypts audio saved by older versions (runs once in the background at launch).
    static func encryptExisting() {
        let d = dir
        Task.detached(priority: .background) { SecureStore.encryptTree(d) }
    }

    static func key(_ parts: String...) -> String {
        let digest = SHA256.hash(data: Data(parts.joined(separator: "|").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func get(_ key: String) -> Data? { try? SecureStore.read(dir.appendingPathComponent(key + ".mp3")) }
    static func put(_ key: String, _ data: Data) { try? SecureStore.write(data, to: dir.appendingPathComponent(key + ".mp3")) }
    static func getTimings(_ key: String) -> [WordTiming]? {
        guard let d = try? SecureStore.read(dir.appendingPathComponent(key + ".json")) else { return nil }
        return try? JSONDecoder().decode([WordTiming].self, from: d)
    }
    static func putTimings(_ key: String, _ t: [WordTiming]) {
        if let d = try? JSONEncoder().encode(t) { try? SecureStore.write(d, to: dir.appendingPathComponent(key + ".json")) }
    }

    static func sizeBytes() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clear() {
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: f)
        }
    }
}

// MARK: - ElevenLabs

struct ElevenVoice: Identifiable, Hashable {
    let id: String
    let name: String
    let category: String
    let description: String
}

enum ElevenLabs {
    static let base = "https://api.elevenlabs.io/v1"

    /// Every voice in the user's account: premade ones, library voices they've added, and voices they designed or cloned.
    static func listVoices(key: String) async throws -> [ElevenVoice] {
        var req = URLRequest(url: URL(string: base + "/voices")!)
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let voices = json?["voices"] as? [[String: Any]] ?? []
        return voices.compactMap { v in
            guard let id = v["voice_id"] as? String, let name = v["name"] as? String else { return nil }
            let labels = v["labels"] as? [String: String] ?? [:]
            let desc = [labels["accent"], labels["description"], labels["gender"], labels["use_case"]]
                .compactMap { $0 }.joined(separator: ", ")
            return ElevenVoice(id: id, name: name, category: v["category"] as? String ?? "", description: desc)
        }.sorted { $0.name < $1.name }
    }

    /// Characters used and the monthly limit.
    static func usage(key: String) async throws -> (used: Int, limit: Int) {
        var req = URLRequest(url: URL(string: base + "/user/subscription")!)
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["character_count"] as? Int ?? 0, json?["character_limit"] as? Int ?? 0)
    }

    /// Your plan only allows a few requests at once, so Lark queues them.
    static let gate = AsyncGate(limit: 2)

    static func speak(text: String, voiceID: String, model: String, stability: Double, style: Double,
                      previous: String?, next: String?) async throws -> SpokenAudio {
        let cacheKey = AudioCache.key("eleven", voiceID, model, String(format: "%.2f-%.2f", stability, style), text)
        if let cached = AudioCache.get(cacheKey) {
            return SpokenAudio(data: cached, timings: AudioCache.getTimings(cacheKey))
        }
        guard let key = Keychain.get("elevenlabs") else { throw VoiceError.missingKey }

        // The "with timestamps" version returns the audio plus when each character is spoken (same price).
        var req = URLRequest(url: URL(string: base + "/text-to-speech/\(voiceID)/with-timestamps?output_format=mp3_44100_128")!,
                             timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["text": text, "model_id": model]
        // Narration tuning: some variation in tone and a touch of style keep long reads from sounding flat.
        body["voice_settings"] = [
            "stability": stability,
            "similarity_boost": 0.8,
            "style": style,
            "use_speaker_boost": true,
        ]
        // Neighbouring text helps the voice keep a natural tone between passages.
        if let previous { body["previous_text"] = String(previous.suffix(300)) }
        if let next { body["next_text"] = String(next.prefix(300)) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        var attempt = 0
        while true {
            try Task.checkCancellation()
            await gate.enter()
            let result: (Data, URLResponse)
            do {
                result = try await URLSession.shared.data(for: req)
                await gate.leave()
            } catch {
                await gate.leave()
                throw error
            }
            let (data, resp) = result
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429, attempt < 5 {
                // Too many at once: wait a little longer each time, then try again.
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(0.7 * Double(attempt) * 1_000_000_000))
                continue
            }
            try check(resp, data)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let b64 = json["audio_base64"] as? String, let audio = Data(base64Encoded: b64)
            else { throw VoiceError.http(code, "Unexpected reply from ElevenLabs.") }
            var timings: [WordTiming]?
            if let a = json["alignment"] as? [String: Any],
               let chars = a["characters"] as? [String],
               let starts = a["character_start_times_seconds"] as? [Double],
               let ends = a["character_end_times_seconds"] as? [Double] {
                timings = WordTiming.fromCharacters(text: text, chars: chars, starts: starts, ends: ends)
            }
            AudioCache.put(cacheKey, audio)
            if let timings { AudioCache.putTimings(cacheKey, timings) }
            return SpokenAudio(data: audio, timings: timings)
        }
    }

    private static func check(_ resp: URLResponse, _ data: Data) throws {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw VoiceError.http(code, String(data: data, encoding: .utf8) ?? "") }
    }
}

// MARK: - Local OpenAI-compatible TTS server (e.g. Kokoro-FastAPI)

enum LocalVoiceServer {
    static func speak(text: String, voice: String, baseURL: String, model: String) async throws -> SpokenAudio {
        let cacheKey = AudioCache.key("local", baseURL, model, voice, text)
        if let cached = AudioCache.get(cacheKey) { return SpokenAudio(data: cached, timings: nil) }
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/audio/speech") else { throw VoiceError.badURL }
        try NetworkPolicy.check(url)
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "input": text, "voice": voice, "response_format": "mp3",
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw VoiceError.http(code, String(data: data, encoding: .utf8) ?? "") }
        AudioCache.put(cacheKey, data)
        return SpokenAudio(data: data, timings: nil)
    }
}

// MARK: - Audio with word timings

struct SpokenAudio {
    let data: Data
    /// When each word is spoken, if the voice service told us.
    let timings: [WordTiming]?
}

/// One word of a passage: its character positions in the text and when it's spoken (seconds into the audio).
struct WordTiming: Codable, Equatable {
    var lower: Int
    var upper: Int
    var start: Double
    var end: Double

    /// Words of `text` as character ranges.
    static func words(in text: String) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start: Int?
        for (i, c) in text.enumerated() {
            if c.isWhitespace { if let s = start { out.append(s..<i); start = nil } }
            else if start == nil { start = i }
        }
        if let s = start { out.append(s..<text.count) }
        return out
    }

    /// Builds word timings from ElevenLabs' per-character alignment.
    static func fromCharacters(text: String, chars: [String], starts: [Double], ends: [Double]) -> [WordTiming]? {
        let n = min(chars.count, starts.count, ends.count)
        guard n > 0 else { return nil }
        // Group the aligned characters into words.
        var spoken: [(Double, Double)] = []
        var cur: (Double, Double)?
        for i in 0..<n {
            if chars[i].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let c = cur { spoken.append(c); cur = nil }
            } else {
                cur = cur.map { ($0.0, ends[i]) } ?? (starts[i], ends[i])
            }
        }
        if let c = cur { spoken.append(c) }
        let ranges = words(in: text)
        guard !ranges.isEmpty, !spoken.isEmpty else { return nil }
        return ranges.enumerated().map { i, r in
            // Same number of words is the normal case; otherwise map proportionally.
            let j = ranges.count == spoken.count ? i : min(spoken.count - 1, Int(Double(i) * Double(spoken.count) / Double(ranges.count)))
            return WordTiming(lower: r.lowerBound, upper: r.upperBound, start: spoken[j].0, end: max(spoken[j].1, spoken[j].0 + 0.05))
        }
    }

    /// Spreads words over a duration in proportion to their length (for voices that don't report timings).
    static func estimate(text: String, duration: Double, offset: Double = 0) -> [WordTiming] {
        let ranges = words(in: text)
        let weights = ranges.map { Double($0.count) + 1.2 }
        let total = max(weights.reduce(0, +), 1)
        var t = offset
        return zip(ranges, weights).map { r, w in
            let d = duration * w / total
            defer { t += d }
            return WordTiming(lower: r.lowerBound, upper: r.upperBound, start: t, end: t + d * 0.92)
        }
    }
}

/// A simple async semaphore: at most `limit` callers inside at once.
actor AsyncGate {
    private let limit: Int
    private var inside = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func enter() async {
        if inside < limit { inside += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func leave() {
        if waiters.isEmpty { inside = max(0, inside - 1) } else { waiters.removeFirst().resume() }
    }
}
