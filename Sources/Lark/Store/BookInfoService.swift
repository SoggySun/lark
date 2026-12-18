import Foundation

/// Works out what a book is: author, first release, publisher, genres, rating and a summary.
///
/// 1. Google Books and Open Library (free, no account) for published books like Mistborn or Re:Zero.
/// 2. If you've enabled an AI model under Clean-up, it fills the gaps catalogues usually have for web
///    novels such as Reverend Insanity (original title and language, whether it's finished, genres).
enum BookInfoService {

    struct Result {
        var info: BookInfo
        var author: String?
        var coverURL: URL?
    }

    static func lookUp(title: String, author: String, existing: BookInfo, sample: String) async -> Result {
        var info = existing
        var foundAuthor: String?
        var cover: URL?
        let cleanTitle = simplify(title)
        let knownAuthor = author == "Unknown author" ? "" : author

        async let google = googleBooks(title: cleanTitle, author: knownAuthor)
        async let openLib = openLibrary(title: cleanTitle, author: knownAuthor)
        async let wiki = wikipedia(title: cleanTitle, author: knownAuthor)
        let (g, o, w) = await (google, openLib, wiki)

        if let w {
            info.sources.append("Wikipedia")
            info.published = w.published ?? info.published
            if (info.summary ?? "").count < 40 { info.summary = w.summary }
            info.genres = merge(info.genres, w.genres)
            info.originalLanguage = info.originalLanguage ?? w.language
            foundAuthor = w.author
            cover = w.cover
        }

        if let g {
            info.sources.append("Google Books")
            info.published = earliest(info.published, g.published)
            info.publisher = info.publisher ?? g.publisher
            if (info.summary ?? "").count < 40 { info.summary = g.summary ?? info.summary }
            info.genres = merge(info.genres, g.genres)
            info.rating = g.rating
            info.ratingsCount = g.ratingsCount
            info.pageCount = info.pageCount ?? g.pageCount
            info.language = info.language ?? g.language
            foundAuthor = foundAuthor ?? g.author
            cover = cover ?? g.cover
        }
        if let o {
            info.sources.append("Open Library")
            if w?.published == nil { info.published = earliest(info.published, o.published) }
            info.genres = merge(info.genres, o.genres)
            info.pageCount = info.pageCount ?? o.pageCount
            foundAuthor = foundAuthor ?? o.author
            cover = cover ?? o.cover
        }

        if let ai = await askAI(title: title, author: knownAuthor.isEmpty ? (foundAuthor ?? "") : knownAuthor, sample: sample) {
            info.sources.append("AI")
            info.originalTitle = ai["originalTitle"].flatMap(nonEmpty)
            info.originalLanguage = info.originalLanguage ?? ai["originalLanguage"].flatMap(nonEmpty)
            info.status = ai["status"].flatMap(nonEmpty)
            info.series = info.series ?? ai["series"].flatMap(nonEmpty)
            info.published = earliest(info.published, ai["firstPublished"].flatMap(nonEmpty))
            if (info.summary ?? "").count < 40 { info.summary = ai["summary"].flatMap(nonEmpty) ?? info.summary }
            if let gs = ai["genres"]?.components(separatedBy: ",") { info.genres = merge(info.genres, gs) }
            if foundAuthor == nil, let a = ai["author"].flatMap(nonEmpty) { foundAuthor = a }
        }
        info.summary = info.summary.map { WebExtractor.stripTags($0).collapsingWhitespace }
        info.lookedUp = true
        return Result(info: info, author: foundAuthor, coverURL: cover)
    }

    // MARK: Google Books

    private struct Found {
        var author: String?; var published: String?; var publisher: String?; var summary: String?
        var genres: [String] = []; var rating: Double?; var ratingsCount: Int?; var pageCount: Int?
        var language: String?; var cover: URL?
    }

    private static func googleBooks(title: String, author: String) async -> Found? {
        var q = "intitle:\(title)"
        if !author.isEmpty { q += " inauthor:\(author)" }
        var c = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")!
        c.queryItems = [.init(name: "q", value: q), .init(name: "maxResults", value: "5"), .init(name: "printType", value: "books")]
        guard let json = await getJSON(c.url!), let items = json["items"] as? [[String: Any]] else { return nil }
        // Take the first result whose title really matches (catalogue search is fuzzy).
        for item in items {
            guard let v = item["volumeInfo"] as? [String: Any], let t = v["title"] as? String,
                  similar(t, title) else { continue }
            var f = Found()
            f.author = (v["authors"] as? [String])?.first
            f.published = v["publishedDate"] as? String
            f.publisher = v["publisher"] as? String
            f.summary = v["description"] as? String
            f.genres = (v["categories"] as? [String]) ?? []
            f.rating = v["averageRating"] as? Double
            f.ratingsCount = v["ratingsCount"] as? Int
            f.pageCount = v["pageCount"] as? Int
            f.language = v["language"] as? String
            if let links = v["imageLinks"] as? [String: String], let thumb = links["thumbnail"] ?? links["smallThumbnail"] {
                f.cover = URL(string: thumb.replacingOccurrences(of: "http://", with: "https://")
                    .replacingOccurrences(of: "&edge=curl", with: "").replacingOccurrences(of: "zoom=1", with: "zoom=2"))
            }
            return f
        }
        return nil
    }

    // MARK: Open Library

    private static func openLibrary(title: String, author: String) async -> Found? {
        var c = URLComponents(string: "https://openlibrary.org/search.json")!
        c.queryItems = [.init(name: "q", value: "\(title) \(author)".collapsingWhitespace),
                        .init(name: "fields", value: "title,author_name,first_publish_year,edition_count,cover_i,number_of_pages_median,subject"),
                        .init(name: "limit", value: "10")]
        guard let json = await getJSON(c.url!), let docs = json["docs"] as? [[String: Any]] else { return nil }
        let matches = docs.filter { d in
            guard let t = d["title"] as? String, similar(t, title), t.count < title.count * 2 + 12 else { return false }
            if author.isEmpty { return true }
            return ((d["author_name"] as? [String]) ?? []).contains { similar($0, author) }
        }
        guard let d = matches.max(by: { ($0["edition_count"] as? Int ?? 0) < ($1["edition_count"] as? Int ?? 0) }) else { return nil }
        var f = Found()
        f.author = (d["author_name"] as? [String])?.first
        if let y = d["first_publish_year"] as? Int { f.published = String(y) }
        let subjects = (d["subject"] as? [String]) ?? []
        // Library subjects are mostly catalogue terms ("Courts and courtiers"); keep only real genres.
        let vocab = ["fantasy", "science fiction", "romance", "horror", "mystery", "thriller", "adventure", "young adult",
                     "dystopia", "historical", "litrpg", "xianxia", "wuxia", "isekai", "light novel", "magic"]
        f.genres = Array(subjects.filter { s in !s.contains(":") && s.count < 26 && vocab.contains { s.lowercased().contains($0) } }
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.prefix(3))
        f.pageCount = d["number_of_pages_median"] as? Int
        if let id = d["cover_i"] as? Int { f.cover = URL(string: "https://covers.openlibrary.org/b/id/\(id)-L.jpg") }
        return f
    }

    // MARK: Wikipedia

    private struct WikiFound {
        var author: String?; var published: String?; var summary: String?; var genres: [String] = []
        var language: String?; var cover: URL?
    }

    /// Wikipedia's short description is a compact fact sheet: "2006 fantasy novel by Brandon Sanderson",
    /// "Chinese xianxia web novel by Gu Zhen Ren", "Japanese light novel series".
    private static func wikipedia(title: String, author: String) async -> WikiFound? {
        for query in ["\(title) novel", title] {
            var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
            c.queryItems = [.init(name: "action", value: "query"), .init(name: "list", value: "search"),
                            .init(name: "srsearch", value: query), .init(name: "srlimit", value: "3"), .init(name: "format", value: "json")]
            guard let json = await getJSON(c.url!), let q = json["query"] as? [String: Any],
                  let results = q["search"] as? [[String: Any]] else { continue }
            for r in results {
                guard let page = r["title"] as? String, similar(page, title) || similar(title, page) else { continue }
                let path = page.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? page
                guard let sum = await getJSON(URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(path)")!),
                      let desc = (sum["description"] as? String)?.lowercased() else { continue }
                // Only accept pages that are about a written work.
                guard ["novel", "book", "series", "fiction", "manhua", "manga", "web serial"].contains(where: desc.contains) else { continue }
                var f = WikiFound()
                let original = sum["description"] as? String ?? ""
                if let y = original.range(of: #"\b(1[5-9]|20)\d{2}\b"#, options: .regularExpression) { f.published = String(original[y]) }
                if let by = original.range(of: #"(?<=\bby ).+$"#, options: .regularExpression) { f.author = String(original[by]) }
                let languages = ["chinese": "Chinese", "japanese": "Japanese", "korean": "Korean", "american": "English",
                                 "british": "English", "english": "English", "french": "French", "russian": "Russian",
                                 "german": "German", "spanish": "Spanish", "vietnamese": "Vietnamese", "taiwanese": "Chinese"]
                f.language = languages.first { desc.contains($0.key) }?.value
                let kinds = ["xianxia", "wuxia", "xuanhuan", "cultivation", "isekai", "light novel", "web novel", "fantasy",
                             "science fiction", "romance", "horror", "mystery", "thriller", "dark fantasy", "litrpg", "young adult"]
                f.genres = kinds.filter { desc.contains($0) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
                if let extract = sum["extract"] as? String {
                    // The first three sentences make a good summary.
                    var sentences: [String] = []
                    extract.enumerateSubstrings(in: extract.startIndex..., options: .bySentences) { s, _, _, stop in
                        if let s { sentences.append(s) }
                        if sentences.count >= 3 { stop = true }
                    }
                    f.summary = sentences.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    // No year in the short description: take the first one the article mentions.
                    if f.published == nil, let y = extract.range(of: #"\b(1[5-9]|20)\d{2}\b"#, options: .regularExpression) {
                        f.published = String(extract[y])
                    }
                }
                if let img = (sum["originalimage"] as? [String: Any])?["source"] as? String ?? (sum["thumbnail"] as? [String: Any])?["source"] as? String {
                    f.cover = URL(string: img)
                }
                return f
            }
        }
        return nil
    }

    // MARK: AI

    /// Turned off by the command-line self-test, which can't reach the main thread.
    nonisolated(unsafe) static var allowAI = true

    private static func askAI(title: String, author: String, sample: String) async -> [String: String]? {
        guard allowAI else { return nil }
        let providers = await MainActor.run { Settings.shared.providers.filter(\.enabled) }
        guard !providers.isEmpty else { return nil }
        let system = """
        You identify novels, including web novels and light novels. Reply with ONLY a JSON object with these string fields:
        "author", "originalTitle", "originalLanguage", "firstPublished" (year), "status" ("Completed" or "Ongoing"),
        "series", "genres" (comma-separated, at most 5), "summary" (2 sentences, no spoilers).
        Use an empty string for anything you're not confident about. Never guess.
        """
        let user = "Title: \(title)\nAuthor: \(author.isEmpty ? "unknown" : author)\nOpening text:\n\(sample.prefix(1200))"
        for p in providers {
            guard let reply = try? await AIClient.complete(system: system, user: user, config: p),
                  let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"),
                  let data = String(reply[start...end]).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            var out: [String: String] = [:]
            for (k, v) in obj { out[k] = (v as? String) ?? (v as? NSNumber)?.stringValue }
            return out
        }
        return nil
    }

    // MARK: Helpers

    private static func getJSON(_ url: URL) async -> [String: Any]? {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Canto/1.0 (macOS reading app; https://github.com)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// "Re:ZERO -Starting Life in Another World-, Vol. 1" → "Re:ZERO Starting Life in Another World".
    static func simplify(_ title: String) -> String {
        var t = title
        for pat in [#"\(.*?\)"#, #"\[.*?\]"#, #",?\s*(vol(ume)?\.?|book|part)\s*\d+.*$"#, #"\s+-\s+.*$"#] {
            t = t.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.replacingOccurrences(of: "-", with: " ").collapsingWhitespace
    }

    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 && !["the", "of", "and", "in", "an", "novel", "series"].contains($0) })
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        return Double(wa.intersection(wb).count) / Double(min(wa.count, wb.count)) >= 0.6
            && Double(wa.intersection(wb).count) / Double(max(wa.count, wb.count)) >= 0.25
    }

    private static func earliest(_ a: String?, _ b: String?) -> String? {
        guard let a, !a.isEmpty else { return b }
        guard let b, !b.isEmpty else { return a }
        return a.prefix(4) <= b.prefix(4) ? a : b
    }

    private static func merge(_ a: [String], _ b: [String]) -> [String] {
        var out = a
        for g in b {
            let t = g.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { out.append(t) }
        }
        return Array(out.prefix(6))
    }

    private static func nonEmpty(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
