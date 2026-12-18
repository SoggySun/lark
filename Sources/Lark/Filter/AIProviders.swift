import Foundation

enum AIError: LocalizedError {
    case missingKey(String)
    case http(Int, String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .missingKey(let p): return "\(p) needs an API key."
        case .http(let code, let body): return "HTTP \(code): \(body.prefix(200))"
        case .badResponse: return "The model's reply couldn't be read."
        }
    }
}

/// Sends one prompt to a provider and returns the reply text.
enum AIClient {

    static func complete(system: String, user: String, config: ProviderConfig) async throws -> String {
        let key = Keychain.get(config.kind.keychainAccount)
        if config.kind.needsKey && key == nil { throw AIError.missingKey(config.kind.title) }

        switch config.kind {
        case .anthropic:
            return try await anthropic(system: system, user: user, config: config, key: key!)
        default:
            return try await openAICompatible(system: system, user: user, config: config, key: key)
        }
    }

    /// OpenAI-style chat completions. Covers Ollama, Gemini, Groq, OpenRouter, DeepSeek, OpenAI, xAI and Perplexity.
    private static func openAICompatible(system: String, user: String, config: ProviderConfig, key: String?) async throws -> String {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/chat/completions") else { throw AIError.badResponse }
        try NetworkPolicy.check(url)
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if config.kind == .openRouter { req.setValue("Canto", forHTTPHeaderField: "X-Title") }
        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "stream": false,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let text = msg["content"] as? String
        else { throw AIError.badResponse }
        return text
    }

    /// Claude Messages API (raw HTTP; there's no official Swift SDK).
    private static func anthropic(system: String, user: String, config: ProviderConfig, key: String) async throws -> String {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/messages") else { throw AIError.badResponse }
        try NetworkPolicy.check(url)
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": 1024,
            "system": system,
            "output_config": ["effort": "low"],
            "messages": [["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let content = json["content"] as? [[String: Any]] else { throw AIError.badResponse }
        let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw AIError.badResponse }
        return text
    }

    private static func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AIError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIError.badResponse }
        return json
    }
}
