import Type4MeTransferCore

/// The keyboard's language in each speech service's own terms. Volcano,
/// Tencent, DeepSeek, StepFun batch and AssemblyAI take none here and detect
/// it; Cartesia only hears English; a custom service's request is the user's.
extension InputLanguage {
    /// ISO 639-1, for services without a language field in their setup.
    var code: String { self == .chinese ? "zh" : "en" }

    var translationTarget: TranslationLanguage { self == .chinese ? .simplifiedChinese : .english }

    /// The endpoint's fields, set to this language. A regional choice the
    /// user made within it (zh-TW, yue, en-GB) stays.
    func applied(to endpoint: Type4MeTransferPayload.Endpoint) -> [String: String] {
        var fields = endpoint.fields
        guard let (key, value) = field(for: endpoint.provider) else { return fields }
        if !covers(fields[key] ?? "") { fields[key] = value }
        return fields
    }

    private func field(for provider: String) -> (key: String, value: String)? {
        switch provider {
        case "deepgram", "elevenlabs", "grok", "groq", "mistral", "azure", "mimo":
            return ("language", code)
        case "bailian":
            return ("languageHint", code)
        case "gemini":
            return ("languageCode", self == .chinese ? "cmn-Hans-CN" : "en-US")
        case "metaMuse":
            return ("languageBias", self == .chinese ? "Chinese" : "English")
        default:
            return nil
        }
    }

    private func covers(_ setting: String) -> Bool {
        let primary = setting.lowercased().split(separator: "-").first.map(String.init) ?? ""
        switch self {
        case .chinese: return ["zh", "cmn", "yue", "chinese"].contains(primary)
        case .english: return ["en", "english"].contains(primary)
        }
    }
}
