import Foundation

/// Downloads a web page (e.g. a webnovel chapter) and pulls out its title, story paragraphs and the "next chapter" link.
enum WebExtractor {

    struct Page {
        var title: String
        var paragraphs: [String]
        var nextURL: URL?
    }

    enum ExtractError: LocalizedError {
        case http(Int), notHTML, empty
        var errorDescription: String? {
            switch self {
            case .http(let c): return c == 403 || c == 503
                ? "That site blocked Canto (\(c)). Open the page in your browser and use ⌥⌘R instead."
                : "The page couldn't be loaded (HTTP \(c))."
            case .notHTML: return "That link isn't a web page."
            case .empty: return "No readable text was found on that page."
            }
        }
    }

    static func fetch(_ url: URL) async throws -> Page {
        // Web pages are fetched over https; an http link is upgraded rather than sent in the clear.
        var url = url
        if url.scheme?.lowercased() == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            url = c.url ?? url
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        // Look like a normal browser; many sites refuse unknown clients.
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(code) else { throw ExtractError.http(code) }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ExtractError.notHTML
        }
        let page = parse(html: html, baseURL: resp.url ?? url)
        guard !page.paragraphs.isEmpty else { throw ExtractError.empty }
        return page
    }

    // MARK: Parsing

    static func parse(html raw: String, baseURL: URL) -> Page {
        let nextURL = findNextLink(in: raw, baseURL: baseURL)

        var html = raw
        // Throw away parts of the page that are never the story.
        for tag in ["script", "style", "noscript", "svg", "header", "footer", "nav", "aside", "form", "iframe", "button", "select"] {
            html = html.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", with: " ",
                                             options: [.regularExpression, .caseInsensitive])
        }
        html = html.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: " ", options: .regularExpression)

        let title = firstMatch(#"<h1\b[^>]*>([\s\S]*?)</h1>"#, in: html).map(stripTags)
            ?? firstMatch(#"<title\b[^>]*>([\s\S]*?)</title>"#, in: raw).map(stripTags)
            ?? baseURL.host ?? "Web page"

        // Most sites put story text in <p> tags; pick the container with the most of it.
        var paragraphs = bestParagraphBlock(in: html)

        // Some sites use <br> line breaks inside one big <div> instead.
        if paragraphs.joined().count < 600 {
            let body = firstMatch(#"<body\b[^>]*>([\s\S]*)</body>"#, in: html) ?? html
            let withBreaks = body
                .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "</(p|div|h[1-6]|li|tr)>", with: "\n", options: [.regularExpression, .caseInsensitive])
            let lines = stripTags(withBreaks, keepNewlines: true)
                .components(separatedBy: "\n")
                .map { $0.collapsingWhitespace }
                .filter { !$0.isBlank }
            if lines.joined().count > paragraphs.joined().count { paragraphs = lines }
        }

        let cleanTitle = title.collapsingWhitespace
        if let first = paragraphs.first, first.caseInsensitiveCompare(cleanTitle) != .orderedSame, !cleanTitle.isEmpty {
            paragraphs.insert(cleanTitle, at: 0)
        }
        return Page(title: cleanTitle, paragraphs: paragraphs, nextURL: nextURL)
    }

    /// Groups <p> tags by the parent block they sit in and returns the group with the most text.
    private static func bestParagraphBlock(in html: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"<p\b[^>]*>([\s\S]*?)</p>"#, options: [.caseInsensitive]) else { return [] }
        let ns = html as NSString
        let matches = re.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        // Paragraphs that sit close together belong to the same block of text.
        var groups: [[String]] = [[]]
        var lastEnd = matches[0].range.location
        for m in matches {
            let gap = ns.substring(with: NSRange(location: lastEnd, length: max(0, m.range.location - lastEnd)))
            if stripTags(gap).count > 200 || gap.count > 4000 { groups.append([]) }
            let text = stripTags(ns.substring(with: m.range(at: 1))).collapsingWhitespace
            if !text.isBlank { groups[groups.count - 1].append(text) }
            lastEnd = m.range.location + m.range.length
        }
        return groups.max { $0.joined().count < $1.joined().count } ?? []
    }

    /// Finds the link to the next chapter or page.
    static func findNextLink(in html: String, baseURL: URL) -> URL? {
        // 1. Standard <link rel="next"> or <a rel="next">.
        if let href = firstMatch(#"<(?:a|link)\b[^>]*\brel=["']?next["']?[^>]*\bhref=["']([^"']+)["']"#, in: html)
            ?? firstMatch(#"<(?:a|link)\b[^>]*\bhref=["']([^"']+)["'][^>]*\brel=["']?next["']?"#, in: html),
           let u = resolve(href, baseURL) { return u }

        // 2. A link whose text, id or class says "next".
        guard let re = try? NSRegularExpression(pattern: #"<a\b([^>]*)>([\s\S]*?)</a>"#, options: [.caseInsensitive]) else { return nil }
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let attrs = ns.substring(with: m.range(at: 1))
            let text = stripTags(ns.substring(with: m.range(at: 2))).collapsingWhitespace.lowercased()
            let textSaysNext = text.range(of: #"^(next( chapter| page| episode)?|next ?›|next ?»|next ?>+|›|»|>>|下一章|下一页)\s*[›»>]*$"#,
                                          options: .regularExpression) != nil
            let attrSaysNext = attrs.range(of: #"(id|class)=["'][^"']*\b(next|nextchap|next-chap|next_chap|btn-next|chapter-next)\b"#,
                                           options: [.regularExpression, .caseInsensitive]) != nil
            guard textSaysNext || attrSaysNext,
                  let href = firstMatch(#"\bhref=["']([^"'#][^"']*)["']"#, in: attrs),
                  !href.lowercased().hasPrefix("javascript"),
                  let u = resolve(href, baseURL), u != baseURL
            else { continue }
            return u
        }
        return nil
    }

    // MARK: Helpers

    private static func resolve(_ href: String, _ base: URL) -> URL? {
        URL(string: decodeEntities(href).trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL
    }

    private static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s)
        else { return nil }
        return String(s[r])
    }

    static func stripTags(_ s: String) -> String { stripTags(s, keepNewlines: false) }

    static func stripTags(_ s: String, keepNewlines: Bool) -> String {
        var out = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        if !keepNewlines { out = out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }
        return decodeEntities(out)
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "rsquo": "’", "lsquo": "‘",
        "rdquo": "”", "ldquo": "“", "hellip": "…", "mdash": "—", "ndash": "–", "middot": "·", "copy": "©",
        "laquo": "«", "raquo": "»", "bull": "•", "trade": "™", "eacute": "é", "egrave": "è",
    ]

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        guard let re = try? NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);") else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let code = ns.substring(with: m.range(at: 1))
            var rep: String?
            if code.hasPrefix("#x"), let v = UInt32(code.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { rep = String(u) }
            else if code.hasPrefix("#"), let v = UInt32(code.dropFirst()), let u = Unicode.Scalar(v) { rep = String(u) }
            else { rep = named[code.lowercased()] }
            result += rep ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}
