import Foundation
import AVFoundation
import QuartzCore

/// Plays a list of passages with whichever voice is selected, fetching the next ones ahead of time,
/// and keeps word timings plus a clock so the reader can light words up as they're spoken.
@MainActor
final class SpeechPlayer: NSObject, ObservableObject {

    enum State: Equatable { case idle, loading, playing, paused }

    @Published private(set) var state: State = .idle
    @Published private(set) var chunks: [String] = []
    @Published private(set) var index = 0
    @Published var lastError: String?
    /// When each word of the current passage is spoken.
    @Published private(set) var timings: [WordTiming] = [] {
        didSet { timedText = currentText }
    }
    /// The passage text the current `timings` belong to.
    private(set) var timedText = ""
    /// Changes whenever the clock jumps (start, pause, resume, seek, speed, timing correction).
    @Published private(set) var clockEpoch = 0

    private var voice: VoiceProfile?
    private let synth = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var prefetch: [Int: Task<SpokenAudio, Error>] = [:]
    private var generation = 0

    // Clock for Mac voices, which don't expose a playback position.
    private var sysStart: CFTimeInterval = 0
    private var sysPausedAt: CFTimeInterval?

    var currentText: String { chunks.indices.contains(index) ? chunks[index] : "" }
    var progress: Double { chunks.isEmpty ? 0 : Double(index) / Double(chunks.count) }

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Seconds into the current passage's audio, whether it's playing, and how fast audio time runs.
    func clock() -> (time: Double, playing: Bool, rate: Double) {
        let playing = state == .playing
        if voice?.kind == .system {
            let now = sysPausedAt ?? CACurrentMediaTime()
            return (max(0, now - sysStart), playing, 1)
        }
        return (audioPlayer?.currentTime ?? 0, playing && audioPlayer != nil, max(0.1, Settings.shared.speed))
    }

    // MARK: Controls

    /// Called when the last passage finishes on its own (not when stopped).
    var onFinished: (() -> Void)?

    func play(paragraphs: [String], voice: VoiceProfile) {
        play(chunks: Self.passages(paragraphs), startAt: 0, voice: voice)
    }

    func play(chunks newChunks: [String], startAt: Int, voice: VoiceProfile) {
        stop()
        self.voice = voice
        chunks = newChunks
        index = max(0, min(startAt, newChunks.count - 1))
        lastError = nil
        guard !chunks.isEmpty else { return }
        playCurrent()
    }

    /// Load text into the reader without starting playback.
    func prepare(chunks newChunks: [String], startAt: Int, voice: VoiceProfile) {
        stop()
        self.voice = voice
        chunks = newChunks
        index = max(0, min(startAt, newChunks.count - 1))
        lastError = nil
    }

    /// Jump to a passage, e.g. when you click it in the reader.
    func jump(to i: Int) {
        guard chunks.indices.contains(i) else { return }
        skip(by: i - index)
    }

    /// Switch voice mid-read and carry on from the current passage.
    func changeVoice(_ v: VoiceProfile) {
        guard state != .idle, !chunks.isEmpty else { voice = v; return }
        play(chunks: chunks, startAt: index, voice: v)
    }

    func togglePause() {
        switch state {
        case .playing: pause()
        case .paused: resume()
        default: break
        }
    }

    func pause() {
        guard state == .playing else { return }
        if voice?.kind == .system {
            synth.pauseSpeaking(at: .word)
            sysPausedAt = CACurrentMediaTime()
        } else {
            audioPlayer?.pause()
        }
        state = .paused
        clockEpoch += 1
    }

    func resume() {
        guard state == .paused else { return }
        if voice?.kind == .system {
            synth.continueSpeaking()
            if let p = sysPausedAt { sysStart += CACurrentMediaTime() - p }
            sysPausedAt = nil
        } else {
            audioPlayer?.play()
        }
        state = .playing
        clockEpoch += 1
    }

    func stop() {
        generation += 1
        synth.stopSpeaking(at: .immediate)
        audioPlayer?.stop()
        audioPlayer = nil
        prefetch.values.forEach { $0.cancel() }
        prefetch.removeAll()
        state = .idle
        timings = []
        clockEpoch += 1
    }

    func skip(by delta: Int) {
        guard !chunks.isEmpty else { return }
        let target = max(0, min(chunks.count - 1, index + delta))
        generation += 1
        synth.stopSpeaking(at: .immediate)
        audioPlayer?.stop()
        audioPlayer = nil
        // Drop audio requests for passages we jumped away from, so they don't use credits.
        for (i, t) in prefetch where i < target || i > target + 2 { t.cancel(); prefetch[i] = nil }
        index = target
        lastError = nil
        playCurrent()
    }

    func applySpeed() {
        audioPlayer?.rate = Float(Settings.shared.speed)
        clockEpoch += 1
    }

    // MARK: Playback

    private func playCurrent() {
        guard let voice, chunks.indices.contains(index) else { finish(); return }
        let gen = generation
        let text = chunks[index]
        switch voice.kind {
        case .system:
            let u = AVSpeechUtterance(string: text)
            u.voice = AVSpeechSynthesisVoice(identifier: voice.voiceID) ?? AVSpeechSynthesisVoice(language: "en-GB")
            let base = AVSpeechUtteranceDefaultSpeechRate
            u.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, base * Float(Settings.shared.speed)))
            u.postUtteranceDelay = 0.18 // a breath between passages
            u.prefersAssistiveTechnologySettings = false
            // A first guess at the timing (about 14 characters a second); corrected word by word as it speaks.
            timings = WordTiming.estimate(text: text, duration: Double(text.count) / (14.5 * Settings.shared.speed))
            sysStart = CACurrentMediaTime()
            sysPausedAt = nil
            state = .playing
            clockEpoch += 1
            synth.speak(u)
        case .elevenLabs, .localServer:
            state = .loading
            timings = []
            clockEpoch += 1
            let task = audioTask(for: index)
            // Fetch ahead, but not so far that the voice service's limit on parallel requests is hit.
            for ahead in 1...2 where chunks.indices.contains(index + ahead) { _ = audioTask(for: index + ahead) }
            Task { [weak self] in
                do {
                    let spoken = try await task.value
                    guard let self, gen == self.generation else { return }
                    let player = try AVAudioPlayer(data: spoken.data)
                    player.enableRate = true
                    player.rate = Float(Settings.shared.speed)
                    player.delegate = self
                    self.audioPlayer = player
                    self.timings = spoken.timings ?? WordTiming.estimate(text: text, duration: player.duration)
                    player.play()
                    self.state = .playing
                    self.clockEpoch += 1
                } catch {
                    guard let self, gen == self.generation else { return }
                    if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                    self.lastError = error.localizedDescription
                    self.state = .idle
                }
            }
        }
    }

    private func audioTask(for i: Int) -> Task<SpokenAudio, Error> {
        if let t = prefetch[i] { return t }
        guard let voice else { return Task { throw CancellationError() } }
        let text = chunks[i]
        let prev = i > 0 ? chunks[i - 1] : nil
        let next = i + 1 < chunks.count ? chunks[i + 1] : nil
        let s = Settings.shared
        let model = s.elevenModel, url = s.localServerURL, localModel = s.localServerModel
        let stability = s.elevenStability, style = s.elevenStyle
        let t = Task<SpokenAudio, Error> {
            switch voice.kind {
            case .elevenLabs:
                return try await ElevenLabs.speak(text: text, voiceID: voice.voiceID, model: model, stability: stability,
                                                 style: style, previous: prev, next: next)
            case .localServer:
                return try await LocalVoiceServer.speak(text: text, voice: voice.voiceID, baseURL: url, model: localModel)
            case .system:
                throw CancellationError()
            }
        }
        prefetch[i] = t
        return t
    }

    private func advance() {
        prefetch[index] = nil
        if index + 1 < chunks.count {
            index += 1
            playCurrent()
        } else {
            finish()
            onFinished?()
        }
    }

    private func finish() {
        state = .idle
        audioPlayer = nil
        clockEpoch += 1
    }

    /// A Mac voice just started a word: line our estimate up with reality from that word on.
    fileprivate func spoke(characterOffset: Int) {
        guard voice?.kind == .system, !timings.isEmpty else { return }
        let now = clock().time
        guard let k = timings.firstIndex(where: { characterOffset < $0.upper }) else { return }
        let delta = now - timings[k].start
        guard abs(delta) > 0.06 else { return }
        var t = timings
        for j in k..<t.count { t[j].start += delta; t[j].end += delta }
        if k > 0 { t[k - 1].end = min(t[k - 1].end, now) }
        timings = t
        clockEpoch += 1
    }

    // MARK: Chunking

    /// Splits text into passages about a paragraph long, so clicking a paragraph starts right there.
    /// Very short lines (dialogue) are grouped a few at a time; long paragraphs are split at sentences.
    static func passages(_ paragraphs: [String]) -> [String] {
        var out: [String] = []
        var buffer = ""
        func flush() { if !buffer.isEmpty { out.append(buffer); buffer = "" } }
        for p in paragraphs {
            let pieces = p.count > 600 ? chunk([p], maxChars: 450) : [p]
            for piece in pieces {
                if piece.count < 140 {
                    if !buffer.isEmpty && buffer.count + piece.count + 2 > 360 { flush() }
                    buffer += buffer.isEmpty ? piece : "\n\n" + piece
                } else {
                    flush()
                    out.append(piece)
                }
            }
        }
        flush()
        return out
    }

    /// Groups short paragraphs together and splits very long ones at sentence ends.
    static func chunk(_ paragraphs: [String], maxChars: Int) -> [String] {
        var pieces: [String] = []
        for p in paragraphs {
            if p.count <= maxChars { pieces.append(p); continue }
            var current = ""
            var sentences: [String] = []
            p.enumerateSubstrings(in: p.startIndex..., options: .bySentences) { s, _, _, _ in
                guard let s else { return }
                if s.count <= maxChars { sentences.append(s); return }
                // A run-on sentence longer than a chunk: split it between words.
                var part = ""
                for word in s.split(separator: " ") {
                    if part.count + word.count + 1 > maxChars, !part.isEmpty { sentences.append(part); part = "" }
                    part += (part.isEmpty ? "" : " ") + word
                }
                if !part.isEmpty { sentences.append(part) }
            }
            for s in sentences {
                if current.count + s.count > maxChars, !current.isEmpty { pieces.append(current); current = "" }
                current += s
            }
            if !current.isBlank { pieces.append(current) }
        }
        var chunks: [String] = []
        var current = ""
        for piece in pieces {
            if current.isEmpty { current = piece; continue }
            if current.count + piece.count + 2 <= maxChars { current += "\n\n" + piece }
            else { chunks.append(current); current = piece }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}

extension SpeechPlayer: AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.state == .playing || self.state == .paused else { return }
            self.advance()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        // The range is in UTF-16 units; convert to a character offset.
        let text = utterance.speechString
        let offset = Range(characterRange, in: text).map { text.distance(from: text.startIndex, to: $0.lowerBound) } ?? 0
        Task { @MainActor in self.spoke(characterOffset: offset) }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard player === self.audioPlayer else { return }
            self.advance()
        }
    }
}
