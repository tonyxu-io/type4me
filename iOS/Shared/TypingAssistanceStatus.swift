import Foundation

/// How Smart Ranking or Suggested Phrases last went. Only the kind of result:
/// never what was typed, what the service said, or a key.
enum TypingAssistanceOutcome: Codable, Equatable {
    // The text model was asked.
    case answered
    /// A proper answer with nothing in it to offer.
    case empty
    /// A sentence these letters can't have been typed for.
    case refused
    case timedOut
    case http(Int)
    /// A `URLError` code.
    case network(Int)
    case invalidAddress
    case unusableReply
    // It wasn't.
    /// The keyboard has no usable copy of the text model's setup.
    case noSetup
    case notAgreed
    /// More is sent than the user agreed to.
    case noticeChanged
    case privateField
    /// Nothing before the cursor to go by, or digits.
    case noText
    /// The letters can be read in one way only.
    case nothingToRank
    /// Short and plain enough for the ranking on this phone.
    case settledHere
    case notTypingChinese
    /// The big mic is showing instead of the keys.
    case onVoicePanel
    /// Only the user's own phrases take part.
    case ownPhrasesOnly
    /// Nothing learned yet for this place, only what anyone might say.
    case commonPhrasesOnly
    case noOwnPhrases
    /// Failed several times in a row.
    case paused

    init(_ error: Error) {
        switch error {
        case let error as TypingAssistanceError: self = error.outcome
        case let error as URLError:
            switch error.code {
            case .timedOut: self = .timedOut
            case .badURL, .unsupportedURL: self = .invalidAddress
            default: self = .network(error.errorCode)
            }
        default: self = .unusableReply
        }
    }

    var wasAsked: Bool {
        switch self {
        case .answered, .empty, .refused, .timedOut, .http, .network, .invalidAddress, .unusableReply: return true
        case .noSetup, .notAgreed, .noticeChanged, .privateField, .noText, .nothingToRank, .settledHere, .notTypingChinese, .onVoicePanel, .ownPhrasesOnly, .commonPhrasesOnly, .noOwnPhrases, .paused: return false
        }
    }

    var summary: String {
        switch self {
        case .answered: return L("正常，处理模型已回复", "Working, the text model answered")
        case .empty: return L("处理模型没有给出可用的词", "The text model had nothing usable to suggest")
        case .refused: return L("处理模型已回复，但给的整句和打的字母对不上，没有采用", "The text model answered, but its sentence didn't fit the letters and wasn't used")
        case .timedOut: return L("失败：处理模型回复太慢", "Failed: the text model took too long")
        case .http(let code):
            switch code {
            case 401, 403: return L("失败：处理模型拒绝了密钥（\(code)）", "Failed: the text model rejected the key (\(code))")
            case 429: return L("失败：请求太频繁或额度用完（429）", "Failed: too many requests or out of quota (429)")
            default: return L("失败：处理模型返回 \(code)", "Failed: the text model returned \(code)")
            }
        case .network(let code): return L("失败：连不上处理模型（\(code)）", "Failed: couldn't reach the text model (\(code))")
        case .invalidAddress: return L("失败：处理模型的地址无效", "Failed: the text model's URL is invalid")
        case .unusableReply: return L("失败：处理模型的回复格式不对", "Failed: the text model's reply had the wrong format")
        case .noSetup: return L("未请求：键盘读不到处理模型的配置。智能排序不用重开，离开 \(Brand.name) 再回来会重试", "Skipped: the keyboard can't read the text model's setup. Smart Ranking stays on; leave \(Brand.name) and come back to retry")
        case .notAgreed: return L("未请求：授权已撤回", "Skipped: permission was withdrawn")
        case .noticeChanged: return L("未请求：英文纠错要先同意新增的发送内容", "Skipped: correcting English needs your OK to what is newly sent")
        case .privateField: return L("未请求：这个输入框里不推荐、不发送", "Skipped: nothing is suggested in or sent from this field")
        case .noText: return L("未请求：光标前没有可参考的文字，或关掉了读取上下文", "Skipped: no text to go by before the cursor, or Field Context is off")
        case .nothingToRank: return L("未请求：没有需要排序的候选", "Skipped: no candidates to reorder")
        case .settledHere: return L("未请求：短词已在本机排好。长句、混合输入和人名等才问处理模型", "Skipped: short words are ranked on this iPhone. The text model is asked about long or mixed input and names")
        case .notTypingChinese: return L("没有推荐：键盘在英文状态，切到中文才推荐", "No suggestions: the keyboard was set to English; switch to Chinese")
        case .onVoicePanel: return L("没有推荐：键盘停在语音面板，点左下角 ABC 切到打字才推荐", "No suggestions: the voice panel was showing. Tap ABC at the lower left to type")
        case .ownPhrasesOnly: return L("只推荐了你常用的词：智能排序没打开或没就绪", "Your own phrases only: Smart Ranking is off or not ready")
        case .noOwnPhrases: return L("没有推荐：这里还没有可推荐的词，智能排序没打开或没就绪", "No suggestions: nothing fits here yet, and Smart Ranking is off or not ready")
        case .commonPhrasesOnly: return L("推荐了通用的词：这里还没有你常用的词，智能排序没打开或没就绪", "Common phrases only: none of yours fit here yet, and Smart Ranking is off or not ready")
        case .paused: return L("未请求：连续失败，暂停一分钟", "Skipped: paused for a minute after repeated failures")
        }
    }
}

/// An error that says which of these it is.
protocol TypingAssistanceError: Error {
    var outcome: TypingAssistanceOutcome { get }
    /// Whether a request with an image may have failed for having one.
    var refusesImages: Bool { get }
}

extension TypingAssistanceError {
    var refusesImages: Bool { false }
}

/// The last question and the last time there was none, so that an everyday
/// skip doesn't hide a failure.
struct TypingAssistanceStatus: Codable, Equatable {
    enum Feature: String { case ranking, suggestions }

    struct Entry: Codable, Equatable {
        let outcome: TypingAssistanceOutcome
        let date: Date
    }

    private(set) var asked: Entry?
    private(set) var skipped: Entry?

    mutating func note(_ outcome: TypingAssistanceOutcome, at date: Date = Date()) {
        let entry = Entry(outcome: outcome, date: date)
        if outcome.wasAsked { asked = entry } else { skipped = entry }
    }

    /// Newest first.
    var entries: [Entry] {
        [asked, skipped].compactMap { $0 }.sorted { $0.date > $1.date }
    }

    // MARK: - Storage

    /// Written by the keyboard, which can only do so with Full Access.
    static func load(_ feature: Feature, from defaults: UserDefaults? = SharedContainer.defaults) -> TypingAssistanceStatus {
        defaults?.data(forKey: key(feature)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    static func note(_ outcome: TypingAssistanceOutcome, for feature: Feature, at date: Date = Date(), in defaults: UserDefaults? = SharedContainer.defaults) {
        var status = load(feature, from: defaults)
        // The same everyday skip comes with every key.
        if let last = status.skipped, last.outcome == outcome, (0..<60).contains(date.timeIntervalSince(last.date)) { return }
        status.note(outcome, at: date)
        defaults?.set(try? JSONEncoder().encode(status), forKey: key(feature))
    }

    static func clear(_ feature: Feature, in defaults: UserDefaults? = SharedContainer.defaults) {
        defaults?.removeObject(forKey: key(feature))
    }

    private static func key(_ feature: Feature) -> String { "typingAssistance.\(feature.rawValue)" }
}
