import Foundation

/// Names and terms that are written in English inside Chinese, as they are
/// spelled. Other words need the text model: any more here and pinyin with a
/// slip would be taken for English.
enum EnglishNames {
    /// The negative log of how likely one is, as the engine counts.
    static let cost = 10.0
    static let lengths = 3...12

    static func name(for letters: String) -> String? { names[letters] }

    private static let names = Dictionary(uniqueKeysWithValues: """
    ChatGPT GPT OpenAI Claude Gemini DeepSeek Copilot Cursor Codex Grok Llama Midjourney
    Python Java JavaScript TypeScript Swift GitHub Docker Linux Windows macOS iOS Android
    iPhone iPad Mac MacBook AirPods Apple Google Gmail YouTube Facebook Instagram Twitter
    WhatsApp Telegram Slack Zoom Notion Figma Photoshop Excel Outlook PowerPoint PPT PDF
    Chrome Safari Netflix Spotify Amazon Tesla Microsoft Bluetooth WiFi App API SDK KPI OKR
    CEO CTO VIP USB GPU CPU bug demo email offer deadline meeting review prompt token agent
    """.split(whereSeparator: \.isWhitespace).map { ($0.lowercased(), String($0)) })
}
