import Foundation
import Type4MeTransferCore

/// OpenAI-compatible `/chat/completions`, which covers every text provider the
/// Mac exporter hands over (Doubao, DeepSeek, Bailian, Kimi, OpenAI, …),
/// plus Anthropic's `/messages` for Claude.
struct LLMEndpointConfig: Sendable, Equatable {
    let provider: String
    let apiKey: String
    let model: String
    let baseURL: String
    let reasoningEffort: String?
    let thinkingOff: String?
    let reasoningSplit: Bool

    init?(endpoint: Type4MeTransferPayload.Endpoint) {
        let fields = endpoint.fields
        func value(_ key: String) -> String? {
            let trimmed = fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let baseURL = value("baseURL"), let model = value("model") else { return nil }
        provider = endpoint.provider
        apiKey = value("apiKey") ?? ""
        self.model = model
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        reasoningEffort = value("reasoningEffort")
        thinkingOff = value(Type4MeTransferSupport.LLMHint.thinkingOff)
        reasoningSplit = value(Type4MeTransferSupport.LLMHint.reasoningSplit) == "1"
    }

    var typingConsentKey: String { TypingConsent.key(provider: provider, baseURL: baseURL) }
}

enum ChatClientError: LocalizedError, TypingAssistanceError {
    case invalidURL
    case http(Int, String?)
    case emptyResponse

    var outcome: TypingAssistanceOutcome {
        switch self {
        case .invalidURL: return .invalidAddress
        case .http(let code, _): return .http(code)
        case .emptyResponse: return .unusableReply
        }
    }

    /// Services differ in how they turn an image down: most with a 4xx, some
    /// local ones with a 5xx that says so. The relay passes a 404 for a model
    /// without vision on as a 502.
    var refusesImages: Bool {
        guard case .http(let code, let detail) = self else { return false }
        switch code {
        case 400, 404, 413, 415, 422: return true
        case 500...599:
            let detail = detail?.lowercased() ?? ""
            return ["image", "vision", "multimodal", "mmproj", "model was not found"].contains { detail.contains($0) }
        default: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidURL: return L("处理模型的地址无效", "The text model's URL is invalid")
        case .http(let code, let detail):
            return detail.map { L("处理模型返回 \(code)：\($0)", "The text model returned \(code): \($0)") }
                ?? L("处理模型返回 \(code)", "The text model returned \(code)")
        case .emptyResponse: return L("处理模型没有返回内容", "The text model returned nothing")
        }
    }
}

struct ChatClient: Sendable {
    let config: LLMEndpointConfig
    /// What the system prompt ends with, asked for with every request.
    var background: @Sendable (LLMEndpointConfig) -> String? = { _ in nil }

    /// Tells the model about the user, as far as they agreed to it.
    static func personal(_ config: LLMEndpointConfig) -> ChatClient {
        ChatClient(config: config, background: { ContextSync.shared.background(for: $0) })
    }

    struct Message: Encodable {
        let role: String
        let content: String
    }

    /// `jpeg` goes along with `user`, for a model that can view images.
    func complete(system: String?, user: String, jpeg: Data? = nil, timeout: TimeInterval = 20) async throws -> String {
        // One system message: some services turn down a second.
        let parts = [system, background(config)].compactMap { $0 }
        let system = parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        if LLMProvider(rawValue: config.provider) == .claude {
            return try await completeMessages(system: system, user: user, jpeg: jpeg, timeout: timeout)
        }
        guard let url = URL(string: config.baseURL + "/chat/completions") else {
            throw ChatClientError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        if !config.apiKey.isEmpty {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: Any]] = []
        if let system { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": jpeg.map { Self.content(user, imageURL: $0) } ?? user as Any])

        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "stream": false,
        ]
        var effort = config.reasoningEffort
        switch config.thinkingOff {
        case "thinking": body["thinking"] = ["type": "disabled"]
        case "enableThinking": body["enable_thinking"] = false
        case "reasoning": body["reasoning"] = ["effort": "none"]
        case "reasoningEffort": effort = "none"
        default: break
        }
        if let effort { body["reasoning_effort"] = effort }
        if config.reasoningSplit { body["reasoning_split"] = true }
        request.httpBody = try Self.encoded(body, hasImage: jpeg != nil)

        let (data, response) = try await Self.send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw ChatClientError.http(status, Self.errorDetail(data))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { throw ChatClientError.emptyResponse }
        let cleaned = Self.stripThinking(content).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw ChatClientError.emptyResponse }
        return cleaned
    }

    /// Anthropic Messages API, same request as the Mac `ClaudeChatClient`
    /// without streaming.
    private func completeMessages(system: String?, user: String, jpeg: Data?, timeout: TimeInterval) async throws -> String {
        guard let url = URL(string: config.baseURL + "/messages") else {
            throw ChatClientError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": 4096,
            "messages": [["role": "user", "content": jpeg.map { Self.content(user, imageBlock: $0) } ?? user as Any]],
        ]
        if let system { body["system"] = system }
        if config.thinkingOff != nil,
           let thinkingType = LLMProvider.claudeThinkingOffType(for: config.model) {
            body["thinking"] = ["type": thinkingType]
        }
        request.httpBody = try Self.encoded(body, hasImage: jpeg != nil)

        let (data, response) = try await Self.send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw ChatClientError.http(status, Self.errorDetail(data))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["content"] as? [[String: Any]]
        else { throw ChatClientError.emptyResponse }
        let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw ChatClientError.emptyResponse }
        return cleaned
    }

    /// A connection kept open since the last request may be gone by now, which
    /// shows only when it is used. Once more, then, on a new one.
    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let start = ContinuousClock.now
        do {
            return try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .networkConnectionLost {
            try Task.checkCancellation()
            let elapsed = (ContinuousClock.now - start) / .seconds(1)
            guard elapsed < min(5, request.timeoutInterval) else { throw error }
            var retry = request
            retry.timeoutInterval -= elapsed
            return try await URLSession.shared.data(for: retry)
        }
    }

    /// Opens the connection the next request will use. Sends no key and no
    /// text; any answer will do.
    static func warmUpRequest(_ baseURL: String) -> URLRequest? {
        guard var origin = URLComponents(string: baseURL),
              let scheme = origin.scheme?.lowercased(), ["http", "https"].contains(scheme),
              origin.host != nil else { return nil }
        origin.user = nil
        origin.password = nil
        origin.path = "/"
        origin.query = nil
        origin.fragment = nil
        guard let url = origin.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        return request
    }

    private static func content(_ user: String, imageURL jpeg: Data) -> Any {
        [
            ["type": "text", "text": user],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]],
        ] as [[String: Any]]
    }

    private static func content(_ user: String, imageBlock jpeg: Data) -> Any {
        [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
            ["type": "text", "text": user],
        ] as [[String: Any]]
    }

    /// Base64 is full of slashes, and escaping them makes it larger.
    private static func encoded(_ body: [String: Any], hasImage: Bool) throws -> Data {
        try JSONSerialization.data(withJSONObject: body, options: hasImage ? .withoutEscapingSlashes : [])
    }

    /// Some models still wrap reasoning in `<think>` even when asked not to.
    static func stripThinking(_ text: String) -> String {
        guard let close = text.range(of: "</think>") else { return text }
        if let open = text.range(of: "<think>"), open.lowerBound < close.lowerBound {
            return String(text[..<open.lowerBound]) + String(text[close.upperBound...])
        }
        return String(text[close.upperBound...])
    }

    static func errorDetail(_ data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                return String(message.prefix(160))
            }
            if let message = json["message"] as? String { return String(message.prefix(160)) }
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
        return String(text.prefix(160))
    }
}

/// Connects to the text model while the user is still speaking, so its
/// answer doesn't wait for DNS and TLS.
@MainActor
final class TextModelWarmUp {
    static let shared = TextModelWarmUp()

    /// Services close idle connections, some after half a minute.
    private static let freshFor: Duration = .seconds(30)
    private var last: (baseURL: String, at: ContinuousClock.Instant)?

    func prepare(_ endpoint: Type4MeTransferPayload.Endpoint?, for mode: DictationMode, isCorrection: Bool) {
        guard mode.usesLLM || isCorrection, let config = endpoint.flatMap(LLMEndpointConfig.init(endpoint:)),
              let request = ChatClient.warmUpRequest(config.baseURL), let origin = request.url, isDue(origin.absoluteString) else { return }
        Task { _ = try? await URLSession.shared.data(for: request) }
    }

    func isDue(_ baseURL: String, at now: ContinuousClock.Instant = .now) -> Bool {
        if let last, last.baseURL == baseURL, now - last.at < Self.freshFor { return false }
        last = (baseURL, now)
        return true
    }
}
