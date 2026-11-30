import Foundation

struct ClaudeConfig {
    var apiKey: String
    var baseURL: String
    var model: String
    var effort: String
}

enum ClaudeError: LocalizedError {
    case missingAPIKey
    case badURL
    case http(Int, String)
    case refused
    case truncated
    case badResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "未設定 Claude API Key，請去「設定」填寫。"
        case .badURL: return "API 地址唔啱，請檢查「設定」入面嘅 Base URL。"
        case .http(401, _): return "API Key 無效（401），請檢查「設定」。"
        case .http(429, _): return "請求太頻密（429），請稍後再試。"
        case .http(529, _): return "Claude 服務繁忙（529），請稍後再試。"
        case .http(let code, let msg): return "Claude API 錯誤 \(code)：\(msg)"
        case .refused: return "AI 拒絕咗呢個要求，請換個講法再試。"
        case .truncated: return "AI 回覆太長被截斷，請要求少啲貼圖再試。"
        case .badResponse: return "AI 回覆格式有問題，請再試一次。"
        }
    }
}

/// Minimal Claude Messages API client over raw HTTP (there is no official Swift SDK).
struct ClaudeClient {
    let config: ClaudeConfig

    struct Result {
        /// Concatenated text output (JSON when a schema is used).
        let text: String
        /// The assistant `content` array, to be appended to the history unchanged
        /// (it can contain thinking blocks that must be passed back as-is).
        let content: [[String: Any]]
    }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 600
        cfg.timeoutIntervalForResource = 900
        return URLSession(configuration: cfg)
    }()

    func createMessage(system: String,
                       messages: [[String: Any]],
                       schema: [String: Any],
                       maxTokens: Int = 32000) async throws -> Result {
        guard !config.apiKey.isEmpty else { throw ClaudeError.missingAPIKey }
        var base = config.baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/v1/messages") else { throw ClaudeError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        // Server-side fallback: if a safety classifier declines, the API retries on
        // the recommended fallback model inside the same call.
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")

        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": messages,
            "output_config": [
                "effort": config.effort,
                "format": ["type": "json_schema", "schema": schema] as [String: Any],
            ] as [String: Any],
            "fallbacks": "default",
            // Automatic prompt caching: the chat history (with images) is resent every turn.
            "cache_control": ["type": "ephemeral"],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClaudeError.badResponse }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        guard (200..<300).contains(http.statusCode) else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String)
                ?? String(data: data, encoding: .utf8) ?? ""
            throw ClaudeError.http(http.statusCode, message)
        }
        guard let json, let content = json["content"] as? [[String: Any]] else {
            throw ClaudeError.badResponse
        }

        switch json["stop_reason"] as? String {
        case "refusal": throw ClaudeError.refused
        case "max_tokens": throw ClaudeError.truncated
        default: break
        }

        // If a fallback happened, only the text after the last `fallback` block is the answer.
        let tail: ArraySlice<[String: Any]>
        if let last = content.lastIndex(where: { ($0["type"] as? String) == "fallback" }) {
            tail = content[content.index(after: last)...]
        } else {
            tail = content[...]
        }
        let text = tail
            .filter { ($0["type"] as? String) == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.isEmpty else { throw ClaudeError.badResponse }
        return Result(text: text, content: content)
    }
}
