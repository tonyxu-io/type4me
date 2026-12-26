import Foundation

/// Who a reply to the copied text is for. That text is all there is to go by:
/// one message, or several copied together with names and times.
enum ReplyAudience: Equatable {
    case person
    case everyone
    /// Two people's messages: a talk between two, or a piece of a group's.
    case unclear

    /// Only clear signs make it `everyone`. Speaking to a crowd where there is
    /// one person is as wrong as the other way round.
    static func infer(from copied: String) -> ReplyAudience {
        let chat = CopiedChat(copied)
        let senders = chat.senders.count
        if chat.messages.contains(where: { isForEveryone($0.text) }) { return .everyone }
        guard senders > 1 else { return .person }
        if !chat.isTimed {
            // "时间：…" and "地点：…" look like names too, but come once each
            // and don't wish anyone anything.
            let isTalk = senders < chat.messages.count || chat.messages.filter { wish.matches($0.text) }.count > 1
            guard isTalk else { return .person }
        }
        return senders > 2 ? .everyone : .unclear
    }

    /// From the text read in a screenshot. Names and messages can't be told
    /// apart there, so apart from words to everyone only the title counts:
    /// "相亲相爱一家人(8)". Without one it may still be a group.
    static func infer(fromScreenshot text: String) -> ReplyAudience {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // The clock and the back button may come first.
        let hasGroupTitle = lines.prefix(6).contains { line in
            [groupTitle, memberCount].contains { ($0.groups(in: line)?.first.flatMap { Int($0) } ?? 0) > 2 }
        }
        return hasGroupTitle || lines.contains(where: isForEveryone) ? .everyone : .unclear
    }

    /// Whether `text` speaks to one person: a singular "you" in Chinese, or a
    /// question to "you" in English, where the word itself doesn't tell.
    static func singlesOut(_ text: String) -> Bool {
        singularYou.matches(text) || questionToYou.matches(text)
    }

    /// Talking about everyone isn't talking to them: "大家都到了，你在哪".
    private static func isForEveryone(_ text: String) -> Bool {
        if mention.matches(text) { return true }
        return !singularYou.matches(text) && !relayed.matches(text) && addressed.matches(text)
    }

    private static let mention = Pattern(#"^\s*@(?:所有人|全体成员|(?:all|everyone|channel|here)\b)"#)
    /// "代我祝大家…" asks one person to pass it on.
    private static let relayed = Pattern(#"[代替帮幫]我(?![们們])|\bfor me\b"#)
    private static let singularYou = Pattern(#"(?<!迷)[你您妳](?![们們我])"#)
    private static let questionToYou = Pattern(#"\b(?:you|your|you're|u)\b(?!\s+(?:all|guys|both|two|folks|everyone)\b)(?<!\ball of you)(?<!\bboth of you)[^.!?？！。\n]*[?？]"#)

    /// "微信(12)" on the back button counts unread messages.
    private static let groupTitle = Pattern(#"^(?![<‹〈\s]*(?:微信|消息|信息|聊天|返回|wechat|qq|chats?|messages|back)\s*[(（])\S.{0,39}[(（](\d{1,4})[)）]$"#)
    private static let memberCount = Pattern(#"(?<!\d)(\d{1,4})\s*(?:[位名个個]?(?:群?成员|群?成員)|members\b|participants\b)"#)

    private static let wishes = #"(?:(?:圣诞|聖誕|平安夜|元旦|新年|新春|春节|春節|元宵|端午|中秋|国庆|國慶|感恩|节日|節日|假期|周末|週末)[节節]?(?:快乐|快樂|愉快|安康|好)|过年好|過年好|早上好|上午好|中午好|下午好|晚上好|早安|晚安|恭喜发财|恭喜發財|(?:merry|happy)\s+(?:christmas|xmas|new year|holidays|thanksgiving|easter|weekend)(?:\s+eve)?)"#
    private static let wish = Pattern(wishes)
    private static let addressed: Pattern = {
        let people = #"(?:大家|各位(?:家人|亲人|亲友|亲|朋友|同事|同学|老师|领导|伙伴|邻居|长辈)?[们們]?|(?:兄弟姐妹|家人|亲人|親人|亲|朋友|同事|同学|同學|小?伙伴|宝子|姐妹|兄弟|老师|邻居)[们們])"#
        let end = #"(?=[\p{P}\p{S}\s]|$)"#
        let crowd = #"(?:all|everyone|everybody|folks|guys|team|family|y'all)\b(?!\s+(?:(?:in|at|of)\s+)?(?:your|home|there)\b)"#
        return Pattern([
            #"(?:祝福?|(?<!不)愿|(?<!不)願)(?:[你您][们們])?\#(people)"#,
            #"[给給向]\#(people)(?:拜|问好|問好)"#,
            #"\#(people)[\p{P}\p{S}\s]*\#(wishes)"#,
            #"\#(wishes)[\p{P}\p{S}\s]*\#(people)\#(end)"#,
            #"\#(people)好\#(end)"#,
            #"^\s*\#(people)早?[，,！!：:～~]"#,
            #"\b(?:hi|hello|hey|dear|good (?:morning|afternoon|evening|night)),?\s+\#(crowd)"#,
            #"\#(wishes),?\s+(?:to\s+)?(?:you\s+)?\#(crowd)"#,
            #"\bwish(?:ing)?\s+(?:you\s+)?(?:all|everyone|everybody)\b"#,
        ].joined(separator: "|"))
    }()
}

/// Copied text taken apart into who wrote what, in the ways chat apps copy it.
/// Text without names is one message.
struct CopiedChat: Equatable {
    struct Message: Equatable {
        /// nil for text that came without a name.
        var sender: String?
        var text: String
    }

    let messages: [Message]
    /// Each name has a time with it, which a list of labels doesn't.
    let isTimed: Bool
    var senders: Set<String> { Set(messages.compactMap(\.sender)) }

    init(_ copied: String) {
        let lines = copied.components(separatedBy: .newlines)
        let timed = Self.messages(in: lines, header: Self.timedHeader)
        isTimed = !timed.isEmpty
        if isTimed {
            messages = timed
            return
        }
        // Without times, only when it starts with a name.
        let first = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let named = Self.namedHeader(first) == nil ? [] : Self.messages(in: lines, header: Self.namedHeader)
        messages = named.isEmpty ? [Message(sender: nil, text: copied)] : named
    }

    /// A name with nothing after it wrote nothing: "开会 10:30" above
    /// "吃饭 12:00" is a schedule.
    private static func messages(in lines: [String], header: (String) -> Message?) -> [Message] {
        var messages: [Message] = []
        for line in lines {
            if let start = header(line) {
                messages.append(start)
            } else if let last = messages.indices.last {
                messages[last].text += "\n" + line
            }
        }
        return messages.compactMap {
            let text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Message(sender: $0.sender, text: text)
        }
    }

    private static func timedHeader(_ line: String) -> Message? {
        for pattern in [timeFirst, nameFirst] {
            if let message = message(pattern.groups(in: line)) { return message }
        }
        return nil
    }

    private static func namedHeader(_ line: String) -> Message? { message(named.groups(in: line)) }

    private static func message(_ groups: [String]?) -> Message? {
        guard let groups else { return nil }
        let name = groups[0].trimmingCharacters(in: .whitespaces)
        let isName = name.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.isEmojiPresentation }
        guard isName, !day.matches(name) else { return nil }
        return Message(sender: name, text: groups[1])
    }

    private static let days = #"(?:今天|昨天|前天|明天|后天|(?:周|週|星期|礼拜)[一二三四五六日天末]|第.天|today|yesterday|tomorrow|(?:mon|tues|wednes|thurs|fri|satur|sun)day|day \d+)"#
    private static let day = Pattern("^\(days)$")
    private static let stamp: String = {
        let date = #"(?:\d{1,4}[-/.年]\d{1,2}(?:[-/.月]\d{1,4})?日?|\d{1,2}月\d{1,2}日|\#(days))"#
        let time = #"(?:凌晨|早上|上午|中午|下午|晚上)?\s*\d{1,2}[:：]\d{2}(?:[:：]\d{2})?(?:\s*[AP]\.?M\.?)?"#
        return #"(?:\#(date)[,，]?\s*)?\#(time)(?:[,，]\s*\#(date))?"#
    }()
    /// "[25/12/2026, 09:12] Mom: …" and "25/12/2026, 09:12 - Mom: …"
    private static let timeFirst = Pattern(#"^\s*(?:\[\#(stamp)\]|\#(stamp)\s+[-–])\s*([^:：]{1,40})[:：](.*)$"#)
    /// "妈妈 2026/12/25 09:12", "Mom, [25.12.2026 09:12]" and "妈妈 09:12：…"
    private static let nameFirst = Pattern(#"^\s*([^:：\[\]]{1,40}?)[,，]?\s+[\[(（]?\#(stamp)[\])）]?\s*(?:$|[:：](.*)$)"#)
    /// "妈妈：…", but no link and no time.
    private static let named = Pattern(#"^\s*([^:：，。！？,!?\n]{1,20})[:：](?!//|\d{2}(?!\d))(.*)$"#)
}

/// A regular expression, matched without regard to case and line by line.
private struct Pattern {
    private let expression: NSRegularExpression?

    init(_ pattern: String) {
        expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines])
        assert(expression != nil, pattern)
    }

    func matches(_ text: String) -> Bool {
        expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// What each group matched, empty for one that took no part.
    func groups(in text: String) -> [String]? {
        guard let match = expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}
