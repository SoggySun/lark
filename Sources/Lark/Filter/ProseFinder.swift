import Foundation

/// Finds the story in a page's worth of text, with no AI involved.
///
/// Web pages are mostly short interface labels (menus, settings, buttons, "Reply", "Like 12") with one
/// long stretch of real prose in the middle. Each paragraph gets a score: prose counts for, interface
/// labels count against. The stretch with the best total is the main text (the classic
/// "maximum subarray" trick), so menus above it and settings or comments below it fall away.
enum ProseFinder {

    /// Sentence-like: ends in punctuation, or is dialogue.
    static func isSentence(_ p: String) -> Bool {
        let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.last else { return false }
        if ".!?…—–-\"”’)'*~".contains(last) { return true }
        if let first = t.first, "\"“‘'(*[".contains(first) { return true }
        return false
    }

    static func score(_ p: String) -> Double {
        let len = Double(p.count)
        let sentence = isSentence(p)
        let hasInnerSentence = p.range(of: #"[a-z][.!?]["”’]?\s+[A-Z“"]"#, options: .regularExpression) != nil
        if len >= 60 && (sentence || hasInnerSentence) { return len }
        if len >= 160 { return len * 0.6 }          // long text without punctuation is still probably prose
        if sentence { return max(12, len * 0.6) }  // short lines of dialogue and sound effects ("Sssshhh—")
        if len >= 60 { return -12 }                // descriptive UI text like "Highlights word anchors for easier tracking"
        return -26                                 // labels: "Reading Mode", "Toolbar", "Reply", "Like 12"
    }

    private static let heading = try! NSRegularExpression(
        pattern: #"^\s*(chapter|ch\.?|episode|ep\.?|part|prologue|epilogue|side story|extra)\b"#, options: [.caseInsensitive])

    static func isHeading(_ p: String) -> Bool {
        p.count < 140 && heading.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)) != nil
    }

    /// The main run of prose, plus its chapter heading if one sits just above it.
    /// Returns the input unchanged when it doesn't look like a page with a clear main text.
    static func mainText(_ paragraphs: [String]) -> [String] {
        guard paragraphs.count >= 6 else { return paragraphs }
        let scores = paragraphs.map(score)

        var best = (sum: -Double.infinity, start: 0, end: 0)
        var run = 0.0, runStart = 0
        for (i, s) in scores.enumerated() {
            if run <= 0 { run = s; runStart = i } else { run += s }
            if run > best.sum { best = (run, runStart, i) }
        }
        guard best.sum > 300 else { return paragraphs }

        // The story starts and ends where there are a few lines of prose in a row. This drops stray
        // notices and settings text that ride along at the edges ("Sign in to save preferences…").
        func solid(_ i: Int) -> Bool {
            (i...min(i + 2, best.end)).allSatisfy { scores[$0] > 0 } && i + 2 <= best.end
        }
        func solidEnding(_ i: Int) -> Bool {
            i - 2 >= best.start && (i - 2...i).allSatisfy { scores[$0] > 0 }
        }
        var start = (best.start...best.end).first(where: solid) ?? best.start
        var end = (best.start...best.end).reversed().first(where: solidEnding) ?? best.end
        if end < start { start = best.start; end = best.end }
        // Keep the chapter heading if it's just above (headings have no full stop, so they score low).
        if !isHeading(paragraphs[start]) {
            for k in stride(from: start - 1, through: max(0, start - 3), by: -1) where isHeading(paragraphs[k]) {
                start = k
                break
            }
        }
        return Array(paragraphs[start...end])
    }

    static func proseLength(_ paragraphs: [String]) -> Int {
        zip(paragraphs, paragraphs.map(score)).filter { $0.1 > 0 }.reduce(0) { $0 + $1.0.count }
    }
}
