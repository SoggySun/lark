import Foundation

/// Decides which paragraphs are worth reading: rules first (free), then an AI model that only returns labels.
@MainActor
enum ContentCleaner {

    struct Result {
        var paragraphs: [String]
        var removedByRules: Int
        var removedByAI: Int
        var aiProviderUsed: String?
        var aiErrors: [String]
    }

    private static let systemPrompt = """
    You clean up text captured from a screen so it can be read aloud.
    You get numbered paragraphs. Decide which ones are NOT the main content.
    Not main content: site menus and navigation, buttons, ads, cookie notices, sign-up prompts, \
    "next/previous chapter" links, author's or translator's notes, requests to vote, donate or review, \
    Patreon/Discord plugs, anti-piracy watermarks ("read this at ..."), comment sections, footers, \
    related-article lists, and stray UI labels.
    Main content: the story, article or document text itself, including its title and dialogue.
    When unsure, keep the paragraph.
    Reply with ONLY a JSON object like {"skip":[0,3,4]} listing the numbers to skip. No other text.
    """

    static func clean(_ input: [String], settings: Settings) async -> Result {
        var paragraphs = input
        var result = Result(paragraphs: input, removedByRules: 0, removedByAI: 0, aiProviderUsed: nil, aiErrors: [])

        if settings.rulesFilterEnabled {
            paragraphs = RuleFilter.clean(paragraphs)
            result.removedByRules = input.count - paragraphs.count
        }
        result.paragraphs = paragraphs

        guard settings.aiFilterEnabled, paragraphs.count > 2 else { return result }
        let providers = settings.providers.filter { $0.enabled }
        guard !providers.isEmpty else { return result }

        var skip = Set<Int>()
        let batchSize = 120
        for start in stride(from: 0, to: paragraphs.count, by: batchSize) {
            let end = min(start + batchSize, paragraphs.count)
            let batch = Array(paragraphs[start..<end])
            let prompt = batch.enumerated().map { i, p in
                // The first ~240 characters are enough to tell story text from clutter, and keep it cheap.
                let snippet = p.count > 240 ? String(p.prefix(240)) + "…" : p
                return "[\(i)] \(snippet)"
            }.joined(separator: "\n")

            var labeled = false
            // Try each enabled provider in order; fall through on rate limits or errors.
            for provider in providers {
                do {
                    let reply = try await AIClient.complete(system: systemPrompt, user: prompt, config: provider)
                    for n in parseIndices(reply) where n >= 0 && n < batch.count { skip.insert(start + n) }
                    result.aiProviderUsed = provider.kind.title
                    labeled = true
                    break
                } catch {
                    result.aiErrors.append("\(provider.kind.title): \(error.localizedDescription)")
                }
            }
            if !labeled { break } // No provider worked; keep the rule-filtered text.
        }

        // Safety net: if the model wants to drop nearly everything, it probably misunderstood.
        if skip.count >= paragraphs.count * 9 / 10 { return result }

        result.paragraphs = paragraphs.enumerated().filter { !skip.contains($0.offset) }.map(\.element)
        result.removedByAI = skip.count
        return result
    }

    /// Reads {"skip":[...]} but tolerates chatty replies by pulling out the first bracketed list.
    static func parseIndices(_ reply: String) -> [Int] {
        guard let open = reply.firstIndex(of: "["), let close = reply[open...].firstIndex(of: "]") else { return [] }
        return reply[reply.index(after: open)..<close]
            .split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
    }
}
