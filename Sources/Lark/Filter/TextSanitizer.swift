import Foundation

/// Cleans text before it's spoken. Many reading sites hide invisible characters inside words and add
/// coded tracking lines after paragraphs when you copy. A voice would read those as noise or choke on them.
enum TextSanitizer {

    /// Characters that take up no visible space: zero-width joiners and spaces, direction marks,
    /// variation selectors, tag characters and private-use symbols.
    private static func isInvisible(_ v: UInt32) -> Bool {
        switch v {
        case 0x00AD,                    // soft hyphen
             0x034F,                    // combining grapheme joiner
             0x061C,                    // Arabic letter mark
             0x115F, 0x1160, 0x3164, 0xFFA0, // Hangul fillers
             0x180B...0x180F,           // Mongolian selectors / vowel separator
             0x200B...0x200F,           // zero-width space/non-joiner/joiner, LRM, RLM
             0x202A...0x202E,           // bidi embeddings
             0x2060...0x206F,           // word joiner, invisible operators, bidi isolates
             0xFE00...0xFE0F,           // variation selectors
             0xFEFF,                    // byte-order mark
             0xFFF9...0xFFFB,           // interlinear annotations
             0xE0000...0xE007F,         // tag characters
             0xE0100...0xE01EF,         // variation selectors supplement
             0xE000...0xF8FF,           // private use
             0xF0000...0x10FFFF:        // supplementary private use
            return true
        default:
            return false
        }
    }

    static func stripInvisible(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        out.reserveCapacity(s.unicodeScalars.count)
        for u in s.unicodeScalars {
            if isInvisible(u.value) { continue }
            // Unusual spaces become plain spaces.
            if u.value == 0x00A0 || (0x2000...0x200A).contains(u.value) || u.value == 0x202F || u.value == 0x205F || u.value == 0x3000 {
                out.append(" ")
            } else {
                out.append(u)
            }
        }
        return String(out)
    }

    /// Lines of tracking code: long runs with no spaces made of letters, digits and symbols like = + /.
    static func isTrackingCode(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 32, !t.contains(" ") else { return false }
        if t.hasPrefix("http") { return false } // A URL on its own line is handled by the rule filter.
        let codeChars = t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || "=+/_-.".unicodeScalars.contains($0) }.count
        let digits = t.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
        // Real words rarely run 32+ characters without a space, and almost never mix in many digits.
        return Double(codeChars) / Double(t.unicodeScalars.count) > 0.95 && digits >= 3
    }

    private static let notices: [NSRegularExpression] = [
        #"reproduced without (authori[sz]ation|permission)"#,
        #"\bchapter[\s_-]?id\b"#,
        #"\b(this|the) (content|chapter|novel) (is|was) (taken|stolen|copied|scraped) from\b"#,
        #"\bif you are not reading this (on|at)\b"#,
        #"\b(the )?(original|authori[sz]ed) (source|version) (is|can be found) (on|at)\b"#,
        #"^[—–-]\s*.{1,80},\s*chapter\s+\d+\s+on\s+\S+"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func isCopyNotice(_ line: String) -> Bool {
        let r = NSRange(line.startIndex..., in: line)
        return notices.contains { $0.firstMatch(in: line, range: r) != nil }
    }

    /// Cleans every paragraph and drops the ones that were only tracking code or copy notices.
    static func sanitize(_ paragraphs: [String]) -> [String] {
        paragraphs.compactMap { p in
            let s = stripInvisible(p).collapsingWhitespace
            if s.isEmpty || isTrackingCode(s) || isCopyNotice(s) { return nil }
            return s
        }
    }

    static func sanitize(text: String) -> String {
        sanitize(text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")).joined(separator: "\n")
    }
}
