import Foundation

enum NextChapter {
    /// For sites without a "Next" link: …/619 → …/620, chapter-619 → chapter-620, ch_7 → ch_8.
    static func guess(_ url: URL) -> URL? {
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
}
