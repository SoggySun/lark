import Foundation

/// Free, instant junk removal. Catches the common webnovel and web page clutter before any AI is involved.
enum RuleFilter {

    /// Patterns for short lines that are almost never story text.
    private static let junkPatterns: [String] = [
        #"^\s*(<<|«)?\s*(previous|prev|next)\s*(chapter|page|episode)?\s*(>>|»)?\s*$"#,
        #"^\s*(([<«‹]+\s*)?(previous|prev|next|index|toc|chapters?|home)(\s*chapter)?(\s*[>»›]+)?[\s|/·•\-]*){2,}$"#,
        #"^\s*(table of contents|toc|index|chapter list|all chapters)\s*$"#,
        #"(patreon|ko-?fi|buymeacoffee|paypal\.me|discord\.gg|discord server)"#,
        #"\b(please|pls|plz)\s+(vote|rate|review|comment|support|like|subscribe|donate)"#,
        #"\b(power ?stones?|golden tickets?|gift(s)? for the author)\b"#,
        #"\b(read|find)\s+(the\s+)?(latest|more|new|next|authorized|original)?\s*(chapters?|novels?|updates?)\s+(at|on|only on)\b"#,
        #"\b(this|the)\s+(chapter|content|novel)\s+(is\s+)?(updated|stolen|taken|scraped|copied)\b"#,
        #"\b(if you('re| are) (reading|not reading) this on|support the (author|translator) by reading)\b"#,
        #"^\s*(t/?n|a/?n|tl ?note|translator'?s? note|editor'?s? note|author'?s? note)\s*[:\-]"#,
        #"^\s*(translator|translated by|editor|edited by|proofreader|tl|ed)\s*[:\-]"#,
        #"^\s*(advertisement|sponsored|ads? by|report (this )?(chapter|ad|error))\s*$"#,
        #"^\s*(share|tweet|pin it|share this|share on (facebook|twitter|x))\s*$"#,
        #"^\s*(log ?in|sign ?in|sign ?up|register|subscribe|bookmark|add to library)\s*$"#,
        #"^\s*(font size|font|theme|settings|dark mode|light mode|reader mode)\b.{0,30}$"#,
        #"^\s*(©|copyright|all rights reserved)"#,
        #"^\s*(comments?|\d+\s+comments?|leave a (comment|reply)|post comment)\s*$"#,
        #"^\s*(home|menu|search|close|back to top|scroll to top)\s*$"#,
        #"^\s*https?://\S+\s*$"#,
        #"^[\W_]+$"#,
    ]

    private static let regexes: [NSRegularExpression] = junkPatterns.compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
    }

    static func isJunk(_ paragraph: String) -> Bool {
        let p = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return true }
        // Long paragraphs are almost always real text; only very obvious watermarks are removed from them.
        let range = NSRange(p.startIndex..., in: p)
        if p.count > 280 { return false }
        return regexes.contains { $0.firstMatch(in: p, range: range) != nil }
    }

    static func clean(_ paragraphs: [String]) -> [String] {
        var seenShort = Set<String>()
        return paragraphs.filter { p in
            if isJunk(p) { return false }
            // Short lines repeated on a page (menus, footers) are noise.
            if p.count < 40 {
                let k = p.lowercased()
                if seenShort.contains(k) { return false }
                seenShort.insert(k)
            }
            return true
        }
    }

    /// Splits raw text into paragraphs on blank lines or single newlines.
    static func paragraphs(from text: String) -> [String] {
        TextSanitizer.sanitize(text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
    }
}
