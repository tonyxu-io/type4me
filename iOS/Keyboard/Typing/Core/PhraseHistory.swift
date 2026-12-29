import Foundation

/// Where in the text a phrase goes, as far as the keyboard can tell. iOS
/// doesn't say which app it is typing in, so the text before the cursor and
/// the return key have to stand in for that.
struct PhraseContext: Codable, Hashable {
    enum Place: String, Codable {
        /// Nothing before it.
        case start
        case sentence, clause
        /// In the middle of a clause.
        case middle
    }

    var place: Place
    /// Talking to a coding agent, an issue, a commit message.
    var isTechnical: Bool
    var returnKey: ReturnKey
    /// The characters it follows, for `middle` only. Digits are blanked out:
    /// they may be the end of a number that must not be kept.
    var tail: String

    init(before: String, returnKey: ReturnKey, isTechnical: Bool? = nil) {
        let text = before.reversed().drop { $0 == " " }
        place = switch text.first {
        case nil: .start
        case let last? where last.isNewline || "。！？!?…".contains(last): .sentence
        case let last? where "，、；：,;:".contains(last): .clause
        default: .middle
        }
        self.isTechnical = isTechnical ?? Self.looksTechnical(before)
        self.returnKey = returnKey
        tail = place == .middle ? String(text.prefix(2).reversed().map { $0.isNumber ? "0" : $0 }) : ""
    }

    /// How much a phrase used in `other` says about this place, 0 to 1.
    func likeness(to other: PhraseContext) -> Double {
        guard (place == .middle) == (other.place == .middle), tail == other.tail else { return 0 }
        return (place == other.place ? 1 : 0.5)
            * (isTechnical == other.isTechnical ? 1 : 0.3)
            * (returnKey == other.returnKey ? 1 : 0.6)
    }

    /// One sure sign, or two that also turn up elsewhere.
    static func looksTechnical(_ text: String) -> Bool {
        let text = String(text.suffix(200))
        func matches(_ expression: NSRegularExpression?) -> Set<String> {
            let found = expression?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
            return Set(found.compactMap { Range($0.range, in: text).map { text[$0].lowercased() } })
        }
        return !matches(sure).isEmpty || matches(likely).count >= 2
    }

    // Lookarounds, because \b finds no edge between a letter and a Chinese
    // character.
    private static let sure = try? NSRegularExpression(pattern: #"代码|报错|编译|重构|部署|(?<![A-Za-z])(?:[Bb]ugs?|[Cc]ommit|PR|[Rr]ebase|[Rr]efactor)(?![A-Za-z])|`|[A-Za-z]+_[A-Za-z]+|(?<![A-Za-z])[a-z]+[A-Z][A-Za-z]+\(|[A-Za-z0-9_]+\.(?:swift|py|js|ts|tsx|go|rs|java|cpp|json|yml|yaml|md)(?![A-Za-z])"#)
    private static let likely = try? NSRegularExpression(pattern: #"测试|提交|接口|日志|脚本|分支|仓库|(?<![A-Za-z])(?:build|test|tests|merge|branch|error|log|API|CI|repo)(?![A-Za-z])"#, options: .caseInsensitive)
}

/// The phrases the user types, how often and where.
final class PhraseHistory {
    struct Entry: Codable, Equatable {
        var phrase: String
        var context: PhraseContext
        var count: Int
        var lastUsed: Date
        /// All of what was said there, not a word of it. Missing in records
        /// from before this was kept.
        var isWhole: Bool?

        /// Something to send as it is.
        var isSentence: Bool {
            context.place != .middle && phrase.count >= PhraseHistory.sentenceLength && (isWhole ?? (phrase.count > 4))
        }
    }

    struct Match: Equatable {
        var phrase: String
        var uses: Int
        /// Something to send as it is, or the rest of it.
        var isSentence: Bool
        /// Used here often enough to go before anything else.
        var isHabit: Bool
    }

    static let maxEntries = 400
    static let maxLength = 20
    /// Shorter ones are words.
    static let sentenceLength = 3
    static let halfLife: TimeInterval = 30 * 86_400
    /// Once is chance, so those only fill what room is left.
    static let minUses = 2
    static let habitUses = 3
    /// The start of a sentence that says well enough which one it is.
    static let tellingLength = 4
    /// Before there is much history. The first are what coding agents get most.
    private static let technicalStarters = ["好了吗", "跑一下测试看看", "还有什么问题吗", "继续"]
    private static let openers = ["你现在方便吗", "好的，我知道了", "我晚点回复你", "你好", "好的", "谢谢"]
    private static let followUps = ["你觉得怎么样", "麻烦你了", "有问题随时找我", "谢谢", "可以吗", "辛苦了"]

    /// Common phrases, whole sentences first, for a new message or sentence. None in the middle of
    /// one, where the dictionary knows better, or where nobody is addressed.
    /// What the text itself shows goes before what was talked about earlier.
    static func starters(for context: PhraseContext, scene: TextScene? = nil) -> [String] {
        guard context.place != .middle else { return [] }
        if context.isTechnical, scene?.starters == nil { return technicalStarters }
        switch context.returnKey {
        case .search, .go, .route, .join, .emergencyCall: return []
        default: return scene?.starters ?? (context.place == .start ? openers : followUps)
        }
    }

    private let file: PrivateFile<Entry>
    /// Phrases the user had it forget, the last one at the end.
    private let forgottenFile: PrivateFile<String>?
    private let now: () -> Date

    init(file: URL, forgotten: URL? = nil, now: @escaping () -> Date = Date.init) {
        self.file = PrivateFile(file)
        forgottenFile = forgotten.map { PrivateFile($0) }
        self.now = now
    }

    /// Not to be recommended by default any more: without this the common
    /// phrases and the dictionary would bring them right back. Typing one
    /// again ends it.
    var forgotten: Set<String> {
        forgottenFile?.refresh()
        return Set(forgottenFile?.entries ?? [])
    }

    func forget(_ phrase: String) -> Bool {
        guard let forgottenFile, !forgotten.contains(phrase) else { return true }
        return forgottenFile.update { $0 = ($0 + [phrase]).suffix(Self.maxEntries) }
    }

    @discardableResult
    func unforget(_ phrases: Set<String>) -> Bool {
        guard let forgottenFile, !forgotten.isDisjoint(with: phrases) else { return true }
        return forgottenFile.update { $0.removeAll(where: phrases.contains) }
    }

    var counts: [(text: String, count: Int)] {
        file.refresh()
        return file.entries.map { ($0.phrase, $0.count) }
    }

    /// Chinese words and sentences only: no numbers, addresses or passwords.
    static func isPhrase(_ text: String) -> Bool {
        (2...maxLength).contains(text.count) && isProse(text) && text.last.map { isChinese(String($0)) } == true
    }

    /// Chinese, maybe with a comma in it, as suggested sentences have. Not
    /// “、”, which separates phrases when the text model hears of them.
    static func isProse(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: \.properties.isIdeographic)
            && text.unicodeScalars.allSatisfy { $0.properties.isIdeographic || marks.contains($0) }
    }

    private static let marks = "，。！？；：…".unicodeScalars

    /// Without the marks at the end, which nobody types the same way twice.
    static func withoutEnd(_ text: String) -> String {
        String(text.reversed().drop { $0.unicodeScalars.allSatisfy(marks.contains) }.reversed())
    }

    static func isChinese(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy(\.properties.isIdeographic)
    }

    func record(_ uses: [(phrase: String, context: PhraseContext, isWhole: Bool)]) {
        let uses = uses.filter { Self.isPhrase($0.phrase) }
        guard !uses.isEmpty else { return }
        unforget(Set(uses.map(\.phrase)))
        file.update { entries in
            for use in uses {
                if let index = entries.firstIndex(where: { $0.phrase == use.phrase && $0.context == use.context }) {
                    entries[index].count += 1
                    entries[index].lastUsed = now()
                    entries[index].isWhole = use.isWhole || entries[index].isWhole == true
                } else {
                    entries.append(Entry(phrase: use.phrase, context: use.context, count: 1, lastUsed: now(), isWhole: use.isWhole))
                }
            }
            if entries.count > Self.maxEntries {
                entries = Array(entries.sorted { weight($0) > weight($1) }.prefix(Self.maxEntries))
            }
        }
    }

    /// Wherever it was used.
    func entries(for phrase: String) -> [Entry] {
        file.refresh()
        return file.entries.filter { $0.phrase == phrase }
    }

    func remove(_ removed: [Entry]) -> Bool {
        file.update { entries in entries.removeAll { entry in removed.contains { Self.isSame($0, entry) } } }
    }

    /// One used again in the meantime stays as it is now.
    func restore(_ removed: [Entry]) -> Bool {
        file.update { entries in entries += removed.filter { old in !entries.contains { Self.isSame($0, old) } } }
    }

    private static func isSame(_ one: Entry, _ other: Entry) -> Bool { one.phrase == other.phrase && one.context == other.context }

    /// What the user says most, wherever that is.
    func favourites(_ count: Int, except blocked: Set<String> = []) -> [String] {
        file.refresh()
        let all = Dictionary(grouping: file.entries.filter { !blocked.contains($0.phrase) }, by: \.phrase)
            .filter { $0.value.reduce(0) { $0 + $1.count } >= Self.minUses }
            .mapValues { $0.reduce(0) { $0 + weight($1) } }
        return all.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(count).map(\.key)
    }

    /// Best first.
    func matches(for context: PhraseContext) -> [Match] {
        file.refresh()
        var scores: [String: (score: Double, uses: Int, isHabit: Bool, isSentence: Bool)] = [:]
        for entry in file.entries {
            let likeness = context.likeness(to: entry.context)
            guard likeness > 0 else { continue }
            var total = scores[entry.phrase] ?? (0, 0, false, false)
            total.score += weight(entry) * likeness
            total.uses += entry.count
            total.isHabit = total.isHabit || (entry.context == context && entry.count >= Self.habitUses)
            total.isSentence = total.isSentence || entry.isSentence
            scores[entry.phrase] = total
        }
        let sorted = scores.sorted { ($0.value.score, $1.key) > ($1.value.score, $0.key) }
        return (sorted.filter { $0.value.uses >= Self.minUses } + sorted.filter { $0.value.uses < Self.minUses })
            .map { Match(phrase: $0.key, uses: $0.value.uses, isSentence: $0.value.isSentence, isHabit: $0.value.isHabit) }
    }

    /// How sentences that begin like the one before the cursor went on.
    func completions(before: String) -> [Match] {
        let start = String(before.reversed().prefix { Self.isChinese(String($0)) }.reversed())
        guard start.count >= Self.minCompleted else { return [] }
        file.refresh()
        return file.entries.filter { $0.isSentence && $0.phrase.hasPrefix(start) }
            .sorted { (weight($0), $1.phrase) > (weight($1), $0.phrase) }
            .compactMap { Self.completion(of: start, by: $0.phrase, uses: $0.count) }
    }

    static func completion(of start: String, by sentence: String, uses: Int) -> Match? {
        guard start.count >= minCompleted, sentence.hasPrefix(start) else { return nil }
        let rest = sentence.dropFirst(start.count).trimmingCharacters(in: .whitespaces)
        guard (1...maxLength).contains(rest.count) else { return nil }
        return Match(phrase: rest, uses: start.count >= tellingLength ? max(uses, minUses) : uses, isSentence: true, isHabit: uses >= habitUses)
    }

    private static let minCompleted = 2

    private func weight(_ entry: Entry) -> Double {
        Fading.weight(entry.count, lastUsed: entry.lastUsed, now: now(), halfLife: Self.halfLife)
    }
}
