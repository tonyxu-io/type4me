import Foundation

/// What kind of talk the text before the cursor is. That text is all there is
/// to go by: iOS doesn't say which app the keyboard is in, and nothing here
/// asks.
enum TextScene {
    case technical, formal, casual

    /// nil where the text says nothing clear, or both formal and casual.
    static func infer(from before: String) -> TextScene? {
        if PhraseContext.looksTechnical(before) { return .technical }
        let text = String(before.suffix(200))
        let range = NSRange(text.startIndex..., in: text)
        func has(_ expression: NSRegularExpression?) -> Bool { expression?.firstMatch(in: text, range: range) != nil }
        let isCasual = has(casualSigns) || text.unicodeScalars.contains(where: \.properties.isEmojiPresentation)
        switch (has(formalSigns), isCasual) {
        case (true, false): return .formal
        case (false, true): return .casual
        default: return nil
        }
    }

    /// Whether something said in the one would be out of place in the other.
    func clashes(with other: TextScene?) -> Bool {
        self == .formal && other == .casual || self == .casual && other == .formal
    }

    /// Common phrases, whole sentences first. nil where the usual ones do.
    var starters: [String]? {
        switch self {
        case .technical: return nil
        case .formal: return ["如有疑问请随时与我联系", "期待您的回复", "感谢您的支持", "辛苦您了", "谢谢您"]
        case .casual: return ["你在干嘛呀", "太好笑了吧", "回头再聊呀", "好呀", "哈哈"]
        }
    }

    private static let formalSigns = try? NSRegularExpression(pattern: #"尊敬的|您好|贵公司|贵司|贵方|敬请|烦请|谨此|此致|敬礼|顺颂|商祺|附件|请查收|请查阅|(?<![A-Za-z])(?:Dear|Regards|Sincerely)(?![A-Za-z])"#)
    private static let casualSigns = try? NSRegularExpression(pattern: #"哈哈|嘿嘿|嘻嘻|呜呜|笑死|啥|咋|～|~(?!/)|(?<![A-Za-z])(?:h{3,}|lol)(?![A-Za-z])"#, options: .caseInsensitive)
}
