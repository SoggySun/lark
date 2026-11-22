import AppKit
import Combine

/// The reading pipeline: capture text → clean it → speak it, and remember it in the library.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    let settings = Settings.shared
    let player = SpeechPlayer()
    let library = Library.shared

    @Published var status = "Ready when you are"
    @Published var isWorking = false
    @Published private(set) var lastTargetApp: NSRunningApplication?
    /// What's being read right now.
    @Published private(set) var current: ReadingItem?

    private var bag = Set<AnyCancellable>()
    var onShowPlayer: (() -> Void)?

    private init() {
        // Remember the last app you used, so menu-bar clicks still know which window to read.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .filter { $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sink { [weak self] in self?.lastTargetApp = $0 }
            .store(in: &bag)
        lastTargetApp = NSWorkspace.shared.frontmostApplication
        // Views watch the player and the library directly, so a passage change doesn't redraw the whole window.
        library.applyAutoRemove(days: settings.autoRemoveDays)

        // Save your place as you listen.
        player.$index
            .removeDuplicates()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] i in
                guard let self, let cur = self.current else { return }
                if let bid = cur.bookID, let ch = cur.bookChapter {
                    BookStore.shared.setPlace(bid, chapter: ch, passage: i)
                } else {
                    self.library.updatePosition(cur.id, i)
                }
            }
            .store(in: &bag)

        player.onFinished = { [weak self] in self?.chapterFinished() }
    }

    private var targetApp: NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.bundleIdentifier != Bundle.main.bundleIdentifier { return front }
        return lastTargetApp
    }

    // MARK: Entry points

    /// ⌥⌘R: read the selection if there is one, otherwise work out the main text of the window.
    func readSmart() async {
        guard ensureAccessibility() else { return }
        if let sel = await TextCapture.selectedText(in: targetApp), !sel.isBlank {
            await read(text: sel, clean: false, source: "Selection")
        } else if let app = targetApp, Browser.isSupported(app) {
            await readBrowserPage(app)
        } else {
            await readWindow()
        }
    }

    func readSelection() async {
        guard ensureAccessibility() else { return }
        guard let sel = await TextCapture.selectedText(in: targetApp), !sel.isBlank else {
            status = "Nothing is selected."
            return
        }
        await read(text: sel, clean: false, source: "Selection")
    }

    func readBrowserTab() async {
        let apps = NSWorkspace.shared.runningApplications.filter(Browser.isSupported)
        let app = [targetApp].compactMap { $0 }.first(where: Browser.isSupported) ?? apps.first
        guard let app else { status = "Open Safari, Chrome, Arc, Brave or Edge first."; return }
        await readBrowserPage(app)
    }

    /// Reads the page as the browser shows it. Many reading sites load chapters with JavaScript,
    /// so downloading the page again would miss the story; what's on screen never does.
    func readBrowserPage(_ app: NSRunningApplication, previousTitle: String? = nil) async {
        guard ensureAccessibility() else { return }
        isWorking = true
        status = "Reading \(app.localizedName ?? "the browser")…"
        let url = Browser.currentURL(of: app)
        let page = TextCapture.windowPage(in: app)
        let main = ProseFinder.mainText(TextSanitizer.sanitize(page.paragraphs))
        isWorking = false
        if ProseFinder.proseLength(main) >= 300 {
            let title = page.title.map { Browser.cleanTitle($0, appName: app.localizedName) }
            await speak(paragraphs: main, clean: true, source: url?.host ?? app.localizedName ?? "Browser",
                        title: title, url: url, nextURL: page.nextURL ?? url.flatMap(Browser.guessNextChapter),
                        browserID: app.bundleIdentifier, alreadyFocused: true)
        } else if let url {
            // Nothing readable on screen (e.g. Accessibility is limited): try downloading the page instead.
            await readURL(url, fallbackApp: nil)
        } else {
            status = "Couldn't find any story text on this page."
        }
    }

    func readURL(string: String) async {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), url.host != nil else { status = "That doesn't look like a link."; return }
        await readURL(url, fallbackApp: nil)
    }

    func readURL(_ url: URL, fallbackApp: NSRunningApplication?) async {
        isWorking = true
        status = "Opening \(url.host ?? "page")…"
        do {
            let page = try await WebExtractor.fetch(url)
            isWorking = false
            let main = ProseFinder.mainText(TextSanitizer.sanitize(page.paragraphs))
            guard ProseFinder.proseLength(main) >= 300 else {
                // The page arrived without its story: the site builds it with JavaScript in the browser.
                status = "This site loads its chapters in the browser. Open the link in Safari or Chrome and choose Browser Tab (or press ⌥⌘R)."
                return
            }
            await speak(paragraphs: main, clean: true, source: url.host ?? "Web",
                        title: page.title, url: url, nextURL: page.nextURL ?? Browser.guessNextChapter(url), alreadyFocused: true)
        } catch {
            isWorking = false
            // Sites that block downloads can still be read straight off the screen.
            if let app = fallbackApp, TextCapture.hasAccessibility {
                status = "Reading from the screen instead…"
                await readWindow(app: app)
            } else {
                status = error.localizedDescription
            }
        }
    }

    func readWindow() async {
        guard let app = targetApp else { status = "No window to read."; return }
        await readWindow(app: app)
    }

    private func readWindow(app: NSRunningApplication) async {
        guard ensureAccessibility() else { return }
        isWorking = true
        status = "Reading \(app.localizedName ?? "window")…"
        var paragraphs = TextCapture.windowParagraphs(in: app)
        var source = app.localizedName ?? "Window"

        // Some apps hide their text from Accessibility. Fall back to reading the pixels.
        if paragraphs.joined().count < 200 {
            if ScreenOCR.hasPermission {
                status = "Scanning the screen…"
                if let ocr = try? await ScreenOCR.paragraphs(forAppPID: app.processIdentifier),
                   ocr.joined().count > paragraphs.joined().count {
                    paragraphs = ocr
                    source += " (screen scan)"
                }
            } else if paragraphs.isEmpty {
                ScreenOCR.requestPermission()
                status = "Allow Screen Recording for Lark, then try again."
                isWorking = false
                return
            }
        }
        isWorking = false
        await speak(paragraphs: ProseFinder.mainText(TextSanitizer.sanitize(paragraphs)), clean: true, source: source,
                    title: nil, url: nil, nextURL: nil, alreadyFocused: true)
    }

    func readClipboard() async {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isBlank else {
            status = "The clipboard has no text."
            return
        }
        await read(text: text, clean: true, source: "Clipboard")
    }

    func read(text: String, clean: Bool, source: String) async {
        await speak(paragraphs: RuleFilter.paragraphs(from: text), clean: clean, source: source,
                    title: nil, url: nil, nextURL: nil)
    }

    /// Continue something from the library where you left off.
    func resume(_ item: ReadingItem) {
        play(item, from: item.isFinished ? 0 : item.position)
    }

    /// Start reading an item from a given passage (e.g. the one you clicked).
    func play(_ item: ReadingItem, from index: Int) {
        if let bid = item.bookID, let ch = item.bookChapter { playBook(bid, chapter: ch, passage: index); return }
        guard let voice = settings.selectedVoice else { status = "Pick a voice first."; return }
        if current?.id == item.id, player.chunks == item.chunks {
            player.jump(to: index)
            return
        }
        current = item
        status = item.title
        if item.isFinished { library.markFinished([item.id], false) }
        player.play(chunks: item.chunks, startAt: index, voice: voice)
        onShowPlayer?()
    }

    /// Open something from the library in the reader without playing it.
    func open(_ item: ReadingItem) {
        guard let voice = settings.selectedVoice else { return }
        current = item
        player.prepare(chunks: item.chunks, startAt: item.isFinished ? 0 : item.position, voice: voice)
    }

    // MARK: Books

    /// Reads a chapter of a book from your bookshelf (from `passage`, or where you left off).
    func playBook(_ bookID: UUID, chapter: Int, passage: Int? = nil, autoplay: Bool = true) {
        let store = BookStore.shared
        guard let book = store.book(bookID), book.chapters.indices.contains(chapter) else { return }
        guard let voice = settings.selectedVoice else { status = "Pick a voice first."; return }
        let paragraphs: [String]
        do { paragraphs = try store.paragraphs(book, chapter: chapter) } catch {
            status = "Couldn't open that chapter: \(error.localizedDescription)"
            return
        }
        let chunks = SpeechPlayer.passages(TextSanitizer.sanitize(paragraphs))
        guard !chunks.isEmpty else { status = "That chapter is empty."; return }
        // Reuse the same reading while it's the chapter already loaded, so clicks just jump.
        if let cur = current, cur.bookID == bookID, cur.bookChapter == chapter, player.chunks == chunks {
            if let passage { player.jump(to: passage) } else if player.state == .idle { player.play(chunks: chunks, startAt: player.index, voice: voice) }
            return
        }
        let start = passage ?? (book.chapterIndex == chapter ? min(book.passage, chunks.count - 1) : 0)
        var item = ReadingItem(title: book.chapters[chapter].title, source: book.title, url: nil,
                               nextURL: chapter + 1 < book.chapters.count ? "lark-book://\(bookID.uuidString)/\(chapter + 1)" : nil,
                               chunks: chunks, position: start)
        item.bookID = bookID
        item.bookChapter = chapter
        current = item
        status = book.title
        store.setPlace(bookID, chapter: chapter, passage: start)
        if autoplay {
            player.play(chunks: chunks, startAt: start, voice: voice)
            onShowPlayer?()
        } else {
            player.prepare(chunks: chunks, startAt: start, voice: voice)
        }
    }

    func playNextChapter() async {
        guard let item = current, let next = item.nextURL else { return }
        if next.hasPrefix("lark-book://"), let bid = item.bookID,
           let n = Int(next.components(separatedBy: "/").last ?? "") {
            playBook(bid, chapter: n, passage: 0)
            return
        }
        guard let url = URL(string: next) else { return }
        if let bid = item.browserID,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first,
           Browser.open(url, in: app) {
            // Turn the page in the browser, wait for the new chapter to appear, then carry on.
            isWorking = true
            status = "Opening the next chapter…"
            let oldTitle = TextCapture.windowPage(in: app).title
            var lastLength = -1
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 700_000_000)
                let page = TextCapture.windowPage(in: app)
                let len = ProseFinder.proseLength(ProseFinder.mainText(TextSanitizer.sanitize(page.paragraphs)))
                // Loaded = the title changed and the text has stopped growing.
                if page.title != oldTitle, len >= 300, len == lastLength { break }
                lastLength = len
            }
            isWorking = false
            await readBrowserPage(app)
        } else {
            await readURL(url, fallbackApp: nil)
        }
    }

    func selectVoice(_ id: UUID?) {
        settings.selectedVoiceID = id
        if let v = settings.selectedVoice { player.changeVoice(v) }
    }

    // MARK: Pipeline

    private func speak(paragraphs raw: [String], clean: Bool, source: String, title rawTitle: String?, url: URL?, nextURL: URL?,
                       browserID: String? = nil, alreadyFocused: Bool = false) async {
        // Always strip hidden characters and tracking lines, even for an exact selection.
        let paragraphs = TextSanitizer.sanitize(raw)
        let title = rawTitle.map(TextSanitizer.stripInvisible)?.collapsingWhitespace
        guard !paragraphs.isEmpty else { status = "No text found."; return }
        guard let voice = settings.selectedVoice else { status = "Pick a voice in Settings."; return }
        player.stop()

        var toRead = paragraphs
        if clean {
            isWorking = true
            status = "Tidying up the text…"
            let r = await ContentCleaner.clean(paragraphs, settings: settings)
            toRead = r.paragraphs
            var bits = ["\(toRead.count) paragraphs"]
            let removed = r.removedByRules + r.removedByAI
            if removed > 0 { bits.append("\(removed) skipped") }
            if let used = r.aiProviderUsed { bits.append("tidied by \(used)") }
            else if settings.aiFilterEnabled && !r.aiErrors.isEmpty { bits.append("rules only (AI unavailable)") }
            status = bits.joined(separator: " · ")
            if let e = r.aiErrors.first { NSLog("Lark AI filter: %@", e) }
            isWorking = false
        } else {
            status = "\(toRead.count) paragraphs"
        }

        guard !toRead.isEmpty else { status = "Everything looked like clutter, so nothing was read."; return }

        let chunks = SpeechPlayer.passages(toRead)
        var item = ReadingItem(title: title ?? Self.guessTitle(toRead, source: source), source: source,
                               url: url?.absoluteString, nextURL: nextURL?.absoluteString, chunks: chunks)
        item.browserID = browserID
        if settings.keepHistory { library.add(item) }
        current = item

        onShowPlayer?()
        player.play(chunks: chunks, startAt: 0, voice: voice)
    }

    private func chapterFinished() {
        guard let item = current else { return }
        if let bid = item.bookID, let ch = item.bookChapter { BookStore.shared.finishChapter(bid, ch) }
        library.updatePosition(item.id, item.chunks.count)
        library.markFinished([item.id])
        library.applyAutoRemove(days: settings.autoRemoveDays, except: settings.autoRemoveDays == 0 ? nil : item.id)
        if settings.autoNextChapter, item.nextURL != nil {
            status = "On to the next chapter…"
            Task { await playNextChapter() }
        } else {
            status = "Finished “\(item.title)”"
        }
    }

    private static func guessTitle(_ paragraphs: [String], source: String) -> String {
        let first = paragraphs.first ?? source
        let t = first.count > 70 ? String(first.prefix(67)) + "…" : first
        return t.isEmpty ? source : t
    }

    private func ensureAccessibility() -> Bool {
        if TextCapture.hasAccessibility { return true }
        TextCapture.requestAccessibility()
        status = "Allow Accessibility for Lark in System Settings, then try again."
        return false
    }
}

/// Asks supported browsers for the address of the tab you're looking at.
enum Browser {
    private static let chromium: [String: String] = [
        "com.google.Chrome": "Google Chrome",
        "com.brave.Browser": "Brave Browser",
        "com.microsoft.edgemac": "Microsoft Edge",
        "company.thebrowser.Browser": "Arc",
        "com.vivaldi.Vivaldi": "Vivaldi",
    ]

    static func isSupported(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return id == "com.apple.Safari" || chromium[id] != nil
    }

    /// Opens a link in the browser's current tab.
    @MainActor
    static func open(_ url: URL, in app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        let u = url.absoluteString.replacingOccurrences(of: "\"", with: "%22")
        let script: String
        if id == "com.apple.Safari" {
            script = "tell application \"Safari\" to set URL of front document to \"\(u)\""
        } else if let name = chromium[id] {
            script = "tell application \"\(name)\" to set URL of active tab of front window to \"\(u)\""
        } else { return false }
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        return err == nil
    }

    /// For sites without a "Next" link: …/619 → …/620, chapter-619 → chapter-620, ch_7 → ch_8.
    static func guessNextChapter(_ url: URL) -> URL? {
        var comps = url.pathComponents.filter { $0 != "/" }
        guard let last = comps.last else { return nil }
        let patterns = [#"^(\d+)$"#, #"^((?:chapter|chap|ch|c|episode|ep)[-_]?)(\d+)(.*)$"#, #"^(.*[-_](?:chapter|chap|ch|episode|ep)[-_]?)(\d+)(.*)$"#]
        for pat in patterns {
            guard let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)) else { continue }
            let ns = last as NSString
            if m.numberOfRanges == 2, let n = Int(ns.substring(with: m.range(at: 1))) {
                comps[comps.count - 1] = String(n + 1)
            } else if m.numberOfRanges >= 3, let n = Int(ns.substring(with: m.range(at: 2))) {
                let rest = m.numberOfRanges > 3 ? ns.substring(with: m.range(at: 3)) : ""
                comps[comps.count - 1] = ns.substring(with: m.range(at: 1)) + String(n + 1) + rest
            } else { continue }
            var u = URLComponents(url: url, resolvingAgainstBaseURL: false)
            u?.path = "/" + comps.joined(separator: "/")
            u?.query = nil
            return u?.url
        }
        return nil
    }

    /// "Chapter 619 – Absolute Regression – Fenrir Realm — Safari" → without the browser's name.
    static func cleanTitle(_ t: String, appName: String?) -> String {
        var s = t
        if let appName { s = s.replacingOccurrences(of: " — \(appName)", with: "").replacingOccurrences(of: " - \(appName)", with: "") }
        return TextSanitizer.stripInvisible(s).collapsingWhitespace
    }

    @MainActor
    static func currentURL(of app: NSRunningApplication) -> URL? {
        guard let id = app.bundleIdentifier else { return nil }
        let script: String
        if id == "com.apple.Safari" {
            script = "tell application \"Safari\" to return URL of front document"
        } else if let name = chromium[id] {
            script = "tell application \"\(name)\" to return URL of active tab of front window"
        } else { return nil }
        var err: NSDictionary?
        guard let out = NSAppleScript(source: script)?.executeAndReturnError(&err).stringValue,
              let url = URL(string: out), url.scheme?.hasPrefix("http") == true
        else { return nil }
        return url
    }
}
