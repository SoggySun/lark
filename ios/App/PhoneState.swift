import SwiftUI
import Combine
import AVFoundation
import MediaPlayer

/// The iPhone reading pipeline: get text → tidy it → speak it, and remember it in the library.
/// It's the iPhone twin of the Mac's AppState and uses the same engine underneath.
@MainActor
final class PhoneState: ObservableObject {
    static let shared = PhoneState()

    let settings = Settings.shared
    let player = SpeechPlayer()
    let library = Library.shared
    let books = BookStore.shared

    @Published var status = ""
    @Published var isWorking = false
    @Published private(set) var current: ReadingItem?
    @Published var playerPresented = false
    private var bag = Set<AnyCancellable>()

    static let group = "group.app.lark.reader"

    private init() {
        let p = player
        KaraokeSource.player = { p }
        library.applyAutoRemove(days: settings.autoRemoveDays)

        // Save your place as you listen.
        player.$index.removeDuplicates().debounce(for: .seconds(1), scheduler: RunLoop.main).sink { [weak self] i in
            guard let self, let cur = self.current else { return }
            if let bid = cur.bookID, let ch = cur.bookChapter { self.books.setPlace(bid, chapter: ch, passage: i) }
            else { self.library.updatePosition(cur.id, i) }
        }.store(in: &bag)
        player.onFinished = { [weak self] in self?.chapterFinished() }

        // Lock screen / Control Center.
        player.$state.combineLatest(player.$index).sink { [weak self] _ in self?.updateNowPlaying() }.store(in: &bag)
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.player.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.player.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.player.togglePause() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.player.skip(by: 1) }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.player.skip(by: -1) }; return .success }

        Task { try? await Task.sleep(nanoseconds: 1_000_000_000); settings.ensureNaturalVoices() }
    }

    private func activateAudio() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio)
        try? s.setActive(true)
    }

    private func updateNowPlaying() {
        guard let item = current, player.state != .idle else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.source,
            MPNowPlayingInfoPropertyPlaybackRate: player.state == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyPlaybackProgress: player.progress,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
    }

    // MARK: Entry points

    /// Reads a link: fetch the page, find the story text, read it.
    func readURL(_ string: String) async {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), url.host != nil, ["http", "https"].contains(url.scheme?.lowercased()) else { status = "That doesn't look like a link."; return }
        isWorking = true
        status = "Opening \(url.host ?? "page")…"
        do {
            let page = try await WebExtractor.fetch(url)
            isWorking = false
            let main = ProseFinder.mainText(TextSanitizer.sanitize(page.paragraphs))
            guard ProseFinder.proseLength(main) >= 300 else {
                status = "This site builds its chapters in the browser. Open it in Safari and use Share → Read with Canto."
                return
            }
            await speak(main, clean: true, source: url.host ?? "Web", title: page.title, url: url,
                        nextURL: page.nextURL ?? NextChapter.guess(url))
        } catch {
            isWorking = false
            status = error.localizedDescription
        }
    }

    func readText(_ text: String, source: String = "Pasted text") async {
        await speak(RuleFilter.paragraphs(from: text), clean: false, source: source, title: nil, url: nil, nextURL: nil)
    }

    /// Pages shared from Safari arrive through the shared App Group folder.
    func importInbox() async {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.group)?.appendingPathComponent("inbox"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let sorted = files.filter { $0.pathExtension == "json" }.sorted {
            ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) <
            ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }
        guard let newest = sorted.last else { return }
        let payload = (try? Data(contentsOf: newest)).flatMap { try? JSONDecoder().decode(SharedPage.self, from: $0) }
        sorted.forEach { try? FileManager.default.removeItem(at: $0) }
        guard let payload else { return }
        let url = payload.url.flatMap(URL.init(string:))
        let main = ProseFinder.mainText(RuleFilter.paragraphs(from: payload.text ?? ""))
        if ProseFinder.proseLength(main) >= 300 {
            await speak(main, clean: true, source: url?.host ?? "Safari", title: payload.title, url: url,
                        nextURL: url.flatMap(NextChapter.guess))
        } else if let u = payload.url {
            await readURL(u)      // only a link was shared: fetch it ourselves
        }
    }

    struct SharedPage: Codable { var url: String?; var title: String?; var text: String? }

    // MARK: Playing

    private func speak(_ raw: [String], clean: Bool, source: String, title rawTitle: String?, url: URL?, nextURL: URL?) async {
        let paragraphs = TextSanitizer.sanitize(raw)
        let title = rawTitle.map(TextSanitizer.stripInvisible)?.collapsingWhitespace
        guard !paragraphs.isEmpty else { status = "No text found."; return }
        guard let voice = settings.selectedVoice else { status = "Pick a voice in Settings."; return }
        player.stop()
        var toRead = paragraphs
        if clean {
            isWorking = true
            status = "Tidying up the text…"
            toRead = await ContentCleaner.clean(paragraphs, settings: settings).paragraphs
            isWorking = false
        }
        guard !toRead.isEmpty else { status = "Everything looked like clutter, so nothing was read."; return }
        let chunks = SpeechPlayer.passages(toRead)
        let first = toRead.first ?? source
        var item = ReadingItem(title: title ?? (first.count > 70 ? String(first.prefix(67)) + "…" : first), source: source,
                               url: url?.absoluteString, nextURL: nextURL?.absoluteString, chunks: chunks)
        if settings.keepHistory { library.add(item) }
        item.position = 0
        current = item
        status = ""
        activateAudio()
        player.play(chunks: chunks, startAt: 0, voice: voice)
    }

    func resume(_ item: ReadingItem) { play(item, from: item.isFinished ? 0 : item.position) }

    func play(_ item: ReadingItem, from index: Int) {
        if let bid = item.bookID, let ch = item.bookChapter { playBook(bid, chapter: ch, passage: index); return }
        guard let voice = settings.selectedVoice else { status = "Pick a voice in Settings."; return }
        if current?.id == item.id, player.chunks == item.chunks { player.jump(to: index); return }
        current = item
        if item.isFinished { library.markFinished([item.id], false) }
        activateAudio()
        player.play(chunks: item.chunks, startAt: index, voice: voice)
    }

    func playBook(_ bookID: UUID, chapter: Int, passage: Int? = nil) {
        guard let book = books.book(bookID), book.chapters.indices.contains(chapter) else { return }
        guard let voice = settings.selectedVoice else { status = "Pick a voice in Settings."; return }
        let paragraphs: [String]
        do { paragraphs = try books.paragraphs(book, chapter: chapter) } catch {
            status = "Couldn't open that chapter: \(error.localizedDescription)"
            return
        }
        let chunks = SpeechPlayer.passages(TextSanitizer.sanitize(paragraphs))
        guard !chunks.isEmpty else { status = "That chapter is empty."; return }
        if let cur = current, cur.bookID == bookID, cur.bookChapter == chapter, player.chunks == chunks {
            if let passage { player.jump(to: passage) }
            return
        }
        let start = passage ?? (book.chapterIndex == chapter ? min(book.passage, chunks.count - 1) : 0)
        var item = ReadingItem(title: book.chapters[chapter].title, source: book.title, url: nil,
                               nextURL: chapter + 1 < book.chapters.count ? "lark-book://\(bookID.uuidString)/\(chapter + 1)" : nil,
                               chunks: chunks, position: start)
        item.bookID = bookID
        item.bookChapter = chapter
        current = item
        books.setPlace(bookID, chapter: chapter, passage: start)
        activateAudio()
        player.play(chunks: chunks, startAt: start, voice: voice)
    }

    func playNextChapter() async {
        guard let item = current, let next = item.nextURL else { return }
        if next.hasPrefix("lark-book://"), let bid = item.bookID, let n = Int(next.components(separatedBy: "/").last ?? "") {
            playBook(bid, chapter: n, passage: 0)
        } else {
            await readURL(next)
        }
    }

    private func chapterFinished() {
        guard let item = current else { return }
        if let bid = item.bookID, let ch = item.bookChapter { books.finishChapter(bid, ch) }
        library.updatePosition(item.id, item.chunks.count)
        library.markFinished([item.id])
        library.applyAutoRemove(days: settings.autoRemoveDays, except: settings.autoRemoveDays == 0 ? nil : item.id)
        if settings.autoNextChapter, item.nextURL != nil { Task { await playNextChapter() } }
    }

    func selectVoice(_ id: UUID?) {
        settings.selectedVoiceID = id
        if let v = settings.selectedVoice { player.changeVoice(v) }
    }
}
