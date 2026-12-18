import Foundation
#if canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif
import Compression

// MARK: - Model

struct BookChapter: Codable, Hashable {
    var title: String
    /// Path of the chapter file inside the book's folder.
    var file: String
    var words: Int
}

/// What Lark knows about a book beyond the file itself (filled in from catalogues and, optionally, AI).
struct BookInfo: Codable, Hashable {
    var published: String?
    var publisher: String?
    var summary: String?
    var genres: [String] = []
    var language: String?
    var originalTitle: String?
    var originalLanguage: String?
    var status: String?
    var series: String?
    var rating: Double?
    var ratingsCount: Int?
    var pageCount: Int?
    var sources: [String] = []
    var lookedUp = false
}

struct Book: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var author: String
    var folder: String
    var chapters: [BookChapter]
    var coverFile: String?
    var info = BookInfo()
    var addedAt = Date()
    var lastOpened: Date?
    /// Where you are: chapter and passage.
    var chapterIndex = 0
    var passage = 0
    var finishedChapters: Set<Int> = []

    var wordCount: Int { chapters.reduce(0) { $0 + $1.words } }
    var progress: Double { chapters.isEmpty ? 0 : Double(finishedChapters.count) / Double(chapters.count) }
    var started: Bool { chapterIndex > 0 || passage > 0 || !finishedChapters.isEmpty }
}

// MARK: - Store

@MainActor
final class BookStore: ObservableObject {
    static let shared = BookStore()
    @Published private(set) var books: [Book] = []
    @Published private(set) var importing: [String] = []
    @Published var lastError: String?

    let root: URL = {
        let dir = AppPaths.support.appendingPathComponent("Books", isDirectory: true)
        SecureStore.lockDown(dir)
        return dir
    }()
    private var indexFile: URL { root.appendingPathComponent("books.json") }
    private var coverCache: [UUID: PlatformImage] = [:]

    private init() {
        if let d = try? SecureStore.read(indexFile), let b = try? JSONDecoder().decode([Book].self, from: d) { books = b }
        // Books imported before encryption existed: encrypt their files now, in the background.
        let root = self.root
        Task.detached(priority: .background) { SecureStore.encryptTree(root) }
    }

    func book(_ id: UUID?) -> Book? { id.flatMap { id in books.first { $0.id == id } } }

    private func save() {
        if let d = try? JSONEncoder().encode(books) { try? SecureStore.write(d, to: indexFile) }
    }

    private func update(_ id: UUID, _ change: (inout Book) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        change(&books[i])
        save()
    }

    // MARK: Import

    func importEPUBs(_ urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "epub" {
            let name = url.deletingPathExtension().lastPathComponent
            importing.append(name)
            Task {
                do {
                    defer { importing.removeAll { $0 == name } }
                    let folder = UUID().uuidString
                    let dest = root.appendingPathComponent(folder, isDirectory: true)
                    // Unpacking and reading every chapter can take a few seconds for a long web novel; do it off the main thread.
                    let book = try await Task.detached(priority: .userInitiated) {
                        try EPUB.unpack(url, to: dest)
                        let book = try EPUB.read(folder: dest, folderName: folder)
                        // The book's text and images are stored encrypted, like everything else Lark keeps.
                        SecureStore.encryptTree(dest)
                        return book
                    }.value
                    if let dup = books.first(where: { $0.title == book.title && $0.author == book.author }) {
                        try? FileManager.default.removeItem(at: dest)
                        lastError = "“\(dup.title)” is already in your books."
                        return
                    }
                    books.insert(book, at: 0)
                    save()
                    importing.removeAll { $0 == name }
                    // Finding out about the book happens in the background; the book is ready to read now.
                    if !AppPaths.offline { Task { await lookUp(book.id) } }
                } catch {
                    lastError = "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
        }
    }

    func remove(_ ids: Set<UUID>) {
        for b in books where ids.contains(b.id) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(b.folder))
            coverCache[b.id] = nil
        }
        books.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: Info

    func lookUp(_ id: UUID) async {
        guard let b = book(id) else { return }
        let sample = (try? paragraphs(b, chapter: 0).prefix(12).joined(separator: "\n")) ?? ""
        let found = await BookInfoService.lookUp(title: b.title, author: b.author, existing: b.info, sample: sample)
        var coverData: Data?
        if b.coverFile == nil, let url = found.coverURL {
            coverData = try? await URLSession.shared.data(from: url).0
        }
        update(id) { book in
            book.info = found.info
            if book.author.isEmpty || book.author == "Unknown author", let a = found.author { book.author = a }
            if let coverData {
                let file = "lark-cover.jpg"
                try? SecureStore.write(coverData, to: root.appendingPathComponent(book.folder).appendingPathComponent(file))
                book.coverFile = file
            }
        }
        coverCache[id] = nil
    }

    // MARK: Reading

    func paragraphs(_ book: Book, chapter: Int) throws -> [String] {
        guard book.chapters.indices.contains(chapter) else { return [] }
        let url = root.appendingPathComponent(book.folder).appendingPathComponent(book.chapters[chapter].file)
        let html = String(decoding: try SecureStore.read(url), as: UTF8.self)
        return EPUB.paragraphs(fromXHTML: html)
    }

    func setPlace(_ id: UUID, chapter: Int, passage: Int) {
        update(id) { b in
            b.chapterIndex = chapter
            b.passage = passage
            b.lastOpened = Date()
        }
    }

    /// Progress that arrived from another Mac.
    func applyProgress(_ id: UUID, chapter: Int, passage: Int, finished: Set<Int>, updated: Date) {
        update(id) { b in
            b.chapterIndex = min(chapter, max(0, b.chapters.count - 1))
            b.passage = passage
            b.finishedChapters.formUnion(finished)
            b.lastOpened = updated
        }
    }

    /// Replaces what Lark knows about a book (used when you correct its details).
    func setInfo(_ id: UUID, _ info: BookInfo) {
        update(id) { $0.info = info }
    }

    func finishChapter(_ id: UUID, _ chapter: Int) {
        update(id) { $0.finishedChapters.insert(chapter) }
    }

    func cover(_ book: Book) -> PlatformImage? {
        if let c = coverCache[book.id] { return c }
        guard let f = book.coverFile else { return nil }
        let img = (try? SecureStore.read(root.appendingPathComponent(book.folder).appendingPathComponent(f))).flatMap(PlatformImage.init(data:))
        coverCache[book.id] = img
        return img
    }
}

// MARK: - EPUB

enum EPUB {
    enum Failure: LocalizedError {
        case notEPUB, noContent
        var errorDescription: String? {
            switch self {
            case .notEPUB: return "It doesn't look like an EPUB file."
            case .noContent: return "No chapters were found in it."
            }
        }
    }

    /// EPUBs are zip files. A small reader (stored + deflate entries) works on every platform.
    static func unpack(_ src: URL, to dest: URL) throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        guard let zip = try? Data(contentsOf: src, options: .mappedIfSafe), zip.count > 22 else { throw Failure.notEPUB }
        func u16(_ o: Int) -> Int { Int(zip[o]) | Int(zip[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        // End-of-central-directory record: scan back for its signature.
        var eocd = -1
        var i = zip.count - 22
        while i >= max(0, zip.count - 65_557) {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notEPUB }
        var entry = u32(eocd + 16)
        var total = 0
        for _ in 0..<u16(eocd + 10) {
            guard entry + 46 <= zip.count, u32(entry) == 0x0201_4b50 else { throw Failure.notEPUB }
            let method = u16(entry + 10), csize = u32(entry + 20), usize = u32(entry + 24)
            let nameLen = u16(entry + 28), extraLen = u16(entry + 30), commentLen = u16(entry + 32)
            let local = u32(entry + 42)
            guard entry + 46 + nameLen <= zip.count else { throw Failure.notEPUB }
            let name = String(decoding: zip[(entry + 46)..<(entry + 46 + nameLen)], as: UTF8.self)
            entry += 46 + nameLen + extraLen + commentLen
            guard !name.hasSuffix("/"), !name.isEmpty else { continue }
            // Never write outside the book folder.
            guard !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else { continue }
            let out = dest.appendingPathComponent(name)
            guard local + 30 <= zip.count, u32(local) == 0x0403_4b50 else { throw Failure.notEPUB }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + csize <= zip.count else { throw Failure.notEPUB }
            // A hostile file can claim a huge size; cap each entry and the whole book (zip-bomb guard).
            total += usize
            guard usize <= 64_000_000, total <= 400_000_000 else { throw Failure.notEPUB }
            let raw = zip[start..<(start + csize)]
            let body: Data
            switch method {
            case 0: body = Data(raw)
            case 8:
                guard let d = inflate(raw, size: usize) else { throw Failure.notEPUB }
                body = d
            default: throw Failure.notEPUB
            }
            try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: out)
        }
    }

    /// Raw deflate (what zip stores) → bytes.
    private static func inflate(_ data: Data, size: Int) -> Data? {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? out : nil
    }

    static func read(folder: URL, folderName: String) throws -> Book {
        // META-INF/container.xml points at the package file (.opf).
        guard let container = try? String(contentsOf: folder.appendingPathComponent("META-INF/container.xml"), encoding: .utf8),
              let opfPath = firstMatch(#"full-path\s*=\s*["']([^"']+)["']"#, in: container)
        else { throw Failure.notEPUB }
        let opfURL = folder.appendingPathComponent(opfPath)
        guard let opf = try? String(contentsOf: opfURL, encoding: .utf8) else { throw Failure.notEPUB }
        let base = (opfPath as NSString).deletingLastPathComponent

        func meta(_ tag: String) -> String? {
            firstMatch(#"<dc:\#(tag)\b[^>]*>([\s\S]*?)</dc:\#(tag)>"#, in: opf).map { WebExtractor.stripTags($0).collapsingWhitespace }
        }
        let title = meta("title") ?? folder.lastPathComponent
        let author = meta("creator") ?? "Unknown author"

        // Manifest: id → (href, media type, properties).
        var manifest: [String: (href: String, type: String, props: String)] = [:]
        for tag in allMatches(#"<item\b[^>]*>"#, in: opf) {
            let a = attributes(tag)
            if let id = a["id"], let href = a["href"] {
                manifest[id] = (path(base, href), a["media-type"] ?? "", a["properties"] ?? "")
            }
        }
        // Spine: the reading order.
        let spine = allMatches(#"<itemref\b[^>]*>"#, in: opf).compactMap { attributes($0)["idref"] }.compactMap { manifest[$0] }

        // Chapter titles from the table of contents (EPUB 3 nav, or EPUB 2 NCX).
        var tocTitles: [String: String] = [:]
        if let nav = manifest.values.first(where: { $0.props.contains("nav") }),
           let html = try? String(contentsOf: folder.appendingPathComponent(nav.href), encoding: .utf8) {
            let navBase = (nav.href as NSString).deletingLastPathComponent
            for m in allMatchGroups(#"<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#, in: html) {
                let file = path(navBase, m[0].components(separatedBy: "#")[0])
                if tocTitles[file] == nil { tocTitles[file] = WebExtractor.stripTags(m[1]).collapsingWhitespace }
            }
        }
        if tocTitles.isEmpty, let ncx = manifest.values.first(where: { $0.type.contains("ncx") }),
           let xml = try? String(contentsOf: folder.appendingPathComponent(ncx.href), encoding: .utf8) {
            let ncxBase = (ncx.href as NSString).deletingLastPathComponent
            for m in allMatchGroups(#"<navLabel>\s*<text>([\s\S]*?)</text>\s*</navLabel>\s*<content\s+src\s*=\s*["']([^"']+)["']"#, in: xml) {
                let file = path(ncxBase, m[1].components(separatedBy: "#")[0])
                if tocTitles[file] == nil { tocTitles[file] = WebExtractor.stripTags(m[0]).collapsingWhitespace }
            }
        }

        // Chapters: spine items with real text (skips cover pages, title pages and the like).
        var chapters: [BookChapter] = []
        for item in spine where item.type.contains("html") {
            guard let html = try? String(contentsOf: folder.appendingPathComponent(item.href), encoding: .utf8) else { continue }
            let paras = paragraphs(fromXHTML: html)
            let words = paras.reduce(0) { $0 + $1.split(separator: " ").count }
            guard words >= 40 else { continue }
            let heading = firstMatch(#"<h[1-3]\b[^>]*>([\s\S]*?)</h[1-3]>"#, in: html).map { WebExtractor.stripTags($0).collapsingWhitespace }
            let name = tocTitles[item.href] ?? heading.flatMap { $0.isEmpty ? nil : $0 } ?? "Chapter \(chapters.count + 1)"
            chapters.append(BookChapter(title: String(name.prefix(120)), file: item.href, words: words))
        }
        guard !chapters.isEmpty else { throw Failure.noContent }

        // Cover image: EPUB 3 "cover-image", or EPUB 2 <meta name="cover">.
        var cover = manifest.values.first(where: { $0.props.contains("cover-image") })?.href
        if cover == nil, let id = firstMatch(#"<meta\b[^>]*name\s*=\s*["']cover["'][^>]*content\s*=\s*["']([^"']+)["']"#, in: opf)
            ?? firstMatch(#"<meta\b[^>]*content\s*=\s*["']([^"']+)["'][^>]*name\s*=\s*["']cover["']"#, in: opf) {
            cover = manifest[id]?.href
        }
        if let c = cover, !c.lowercased().hasSuffix(".jpg") && !c.lowercased().hasSuffix(".jpeg") && !c.lowercased().hasSuffix(".png")
            && !c.lowercased().hasSuffix(".webp") && !c.lowercased().hasSuffix(".gif") { cover = nil }

        var info = BookInfo()
        info.published = meta("date").map { String($0.prefix(10)) }
        info.publisher = meta("publisher")
        info.summary = meta("description")
        info.language = meta("language")
        info.genres = allMatchGroups(#"<dc:subject\b[^>]*>([\s\S]*?)</dc:subject>"#, in: opf).map { WebExtractor.stripTags($0[0]).collapsingWhitespace }
        info.series = firstMatch(#"<meta\b[^>]*name\s*=\s*["']calibre:series["'][^>]*content\s*=\s*["']([^"']+)["']"#, in: opf)

        return Book(title: title, author: author, folder: folderName, chapters: chapters, coverFile: cover, info: info)
    }

    /// The readable paragraphs of one chapter file.
    static func paragraphs(fromXHTML html: String) -> [String] {
        var body = firstMatch(#"<body\b[^>]*>([\s\S]*)</body>"#, in: html) ?? html
        for tag in ["script", "style", "svg"] {
            body = body.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        body = body
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</(p|div|h[1-6]|li|blockquote|tr|section)>", with: "\n", options: [.regularExpression, .caseInsensitive])
        let lines = WebExtractor.stripTags(body, keepNewlines: true)
            .components(separatedBy: "\n")
            .map { $0.collapsingWhitespace }
            .filter { !$0.isEmpty }
        return TextSanitizer.sanitize(lines)
    }

    // MARK: Helpers

    private static func path(_ base: String, _ href: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        let joined = base.isEmpty ? decoded : (base as NSString).appendingPathComponent(decoded)
        return (joined as NSString).standardizingPath
    }

    static func attributes(_ tag: String) -> [String: String] {
        var out: [String: String] = [:]
        for m in allMatchGroups(#"([\w:-]+)\s*=\s*["']([^"']*)["']"#, in: tag) { out[m[0]] = m[1] }
        return out
    }

    static func firstMatch(_ pattern: String, in s: String) -> String? {
        allMatchGroups(pattern, in: s, limit: 1).first?.first
    }

    static func allMatches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    static func allMatchGroups(_ pattern: String, in s: String, limit: Int = .max) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = s as NSString
        var out: [[String]] = []
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out.append((1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) })
            if out.count >= limit { break }
        }
        return out
    }
}
