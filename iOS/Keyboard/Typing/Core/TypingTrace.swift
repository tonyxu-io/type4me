import Foundation

/// What became of a sentence from the text model once it was here.
enum RankingLanding: String, Codable {
    case led
    /// The user's own word or a word in the dictionary stays first.
    case behind
    /// Left out on purpose: a word the user doesn't want offered.
    case unlisted
    /// The user had reached for the bar, so nothing moves any more.
    case touched
    /// All candidates were open until the user picked one or typed on.
    case heldBack
    /// Letters or a pick came first.
    case outdated
    /// Permission for something it was made from was taken back.
    case withdrawn
}

/// How one input went from the keys to the text, for the user to look at and
/// share. Has the letters and candidates of that input, but of the text before
/// it and of the user's habits only how much there was, and never a key, an
/// address or what a service said was wrong.
struct TypingTrace: Codable, Equatable, Identifiable {
    struct Settings: Codable, Equatable {
        enum Cloud: Codable, Equatable {
            case off
            /// Only in reports kept by an earlier build, which put it on hold
            /// when the service changed.
            case awaitsConsent
            /// Agreed to, but the keyboard can't read the setup.
            case noSetup
            case on(provider: String, model: String, english: Bool)
        }

        var version = ""
        var system = ""
        var correctsKeys = true
        var fuzzyPairs = 0
        var ranksHere = true
        var readsContext = true
        var cloud = Cloud.off
    }

    /// What a question told the text model.
    struct Question: Codable, Equatable {
        var letters: String
        var syllables: [String]
        var candidates: [String]
        var picked: String
        var isEnglish: Bool
        var isSpelledInFull: Bool
        /// Counts only.
        var before: Int
        var phrases: Int
        var picks: Int
        var recent: Int
        /// In milliseconds.
        var pause: Int
        var timeout: Int
        /// In a row before this one. Three make a pause.
        var failures: Double
    }

    enum Event: Codable, Equatable {
        case key(String, nearby: [String])
        case deleted
        /// `corrected` where the engine undid a slip.
        case read(letters: String, reading: String, corrected: String?, candidates: [String])
        case localAsked(first: String, others: [String])
        /// `winner` is nil where the first one stays.
        case localAnswered(winner: String?, milliseconds: Int, isLate: Bool)
        case localKnown(winner: String?)
        case localMissing
        case localApplied(first: String)
        case cloudSkipped(TypingAssistanceOutcome)
        case cloudAsked(Question)
        case cloudKnown(correction: String?)
        /// nil where it repeats what came before the input or the user's habits.
        case cloudReply(String?)
        case cloudEnded(TypingAssistanceOutcome, milliseconds: Int, correction: String?, order: [String])
        /// Typed on, picked or left before the answer.
        case cloudCancelled
        case cloudLanded(RankingLanding)
        case cloudApplied(first: String)
        /// The user reached for the bar.
        case frozen
        /// `place` counts from 0; nil for one that isn't in the bar.
        case picked(String, place: Int?, first: String)
        case inserted(String)
        case insertedLetters(String)
        case discarded
    }

    struct Step: Codable, Equatable {
        /// Since the first key.
        let milliseconds: Int
        var event: Event
    }

    let id: UUID
    let date: Date
    let settings: Settings
    var steps: [Step] = []

    init(id: UUID = UUID(), date: Date, settings: Settings) {
        (self.id, self.date, self.settings) = (id, date, settings)
    }

    var events: [Event] { steps.map(\.event) }

    /// As long as they ever were.
    var letters: String {
        events.reduce("") { longest, event in
            if case .read(let letters, _, _, _) = event, letters.count >= longest.count { letters } else { longest }
        }
    }

    /// nil where nothing went in.
    var result: String? {
        let parts = events.compactMap { event -> String? in
            switch event {
            case .inserted(let text), .insertedLetters(let text): text
            default: nil
            }
        }
        return parts.isEmpty ? nil : parts.joined()
    }

    /// Everything in it that may be private.
    var texts: [String] {
        [letters, result ?? ""] + events.flatMap { event -> [String] in
            switch event {
            case .read(let letters, _, _, let candidates): [letters] + candidates
            case .cloudReply(let text): text.map(EscapedText.readings) ?? []
            case .cloudEnded(_, _, let text, _), .cloudKnown(let text): [text ?? ""]
            case .cloudAsked(let question): [question.picked]
            case .picked(let text, _, _): [text]
            default: []
            }
        }
    }

    /// What stood in the field after the text before the input, with the
    /// letters still to become text, whenever they were changed or picked.
    var stretches: [String] {
        var inserted = "", stretches: [String] = []
        for event in events {
            switch event {
            case .read(let letters, _, _, _):
                let stretch = inserted + letters
                if let last = stretches.last, stretch.hasPrefix(last) { stretches.removeLast() }
                stretches.append(stretch)
            case .inserted(let text), .insertedLetters(let text):
                inserted += text
                stretches.append(inserted)
            default: break
            }
        }
        return stretches
    }

    // MARK: - Where it went wrong

    /// `expected` is what the user wanted, if they say so.
    func breakpoint(expected: String? = nil) -> String {
        let expected = expected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !expected.isEmpty else { return problem ?? L("没有发现出错的一步。填上本来想打的字，可以判断得更准", "No step failed. Fill in what you meant to type for a closer look") }
        if result?.trimmingCharacters(in: .whitespaces) == expected { return L("没有断点：上屏的就是想打的字", "None: what went in is what was meant") }

        // What is still to go in after each pick. Empty where a pick went wrong.
        var rest = expected, earlier: [String] = []
        var letters = "", list: [String] = [], isDeleted = false
        var place: Int?, landing: RankingLanding?
        var isReplied = false, isCorrected = false, isLastCorrect = false
        func look() { if !rest.isEmpty, let found = list.firstIndex(of: rest) { place = found } }
        for event in events {
            switch event {
            case .deleted: isDeleted = true
            case .read(let now, _, _, let candidates):
                // Deleting takes back the last pick before any letters.
                if isDeleted, now.count > letters.count, let last = earlier.popLast() { rest = last }
                (letters, list, isDeleted) = (now, candidates, false)
            case .picked(let text, _, _):
                look()
                earlier.append(rest)
                rest = rest.hasPrefix(text) ? rest.dropFirst(text.count).trimmingCharacters(in: .whitespaces) : ""
                list = []
            case .cloudReply(let text?):
                if !rest.isEmpty, EscapedText.readings(of: text).contains(where: { $0.contains(rest) }) { isReplied = true }
            case .cloudEnded(_, _, let text, _), .cloudKnown(let text):
                isLastCorrect = !rest.isEmpty && text == rest
                if isLastCorrect { (isCorrected, landing) = (true, nil) }
            case .cloudLanded(let end): if isLastCorrect { landing = end }
            default: break
            }
        }
        look()
        if isCorrected {
            guard landing == .led else { return L("使用：处理模型给对了，但没有用上。", "Use: the text model had it right, but it wasn't used. ") + (landing.map(Self.name) ?? "") }
            return L("选词：想打的字已经排到第一，但上屏的不是它", "Picking: what was meant came first, but something else went in")
        }
        if isReplied {
            return L("校验：处理模型的回复里有想打的字，但没有通过解析或校验", "Validation: the reply has what was meant, but it didn't pass parsing or validation")
        }
        if let place {
            return place == 0
                ? L("选词：想打的字在词典里排第一，但上屏的不是它", "Picking: the dictionary had it first, but something else went in")
                : L("排序：想打的字在候选第 \(place + 1) 个，没有排到第一。", "Ranking: what was meant was number \(place + 1), not first. ") + (problem ?? "")
        }
        return L("切分或词典：前几个候选里没有想打的字。", "Segmentation or dictionary: what was meant wasn't among the first candidates. ") + (problem ?? L("处理模型也没有给出它", "The text model didn't have it either"))
    }

    /// The last step that didn't do its part, as far as that can be told
    /// without knowing what was meant.
    private var problem: String? {
        var cloud: String?, local: String?
        var hasCloud = false
        for event in events {
            switch event {
            case .cloudSkipped(let reason):
                hasCloud = true
                // Those two are how it is meant to work.
                cloud = [.settledHere, .nothingToRank].contains(reason) ? nil : L("云端触发：", "Cloud trigger: ") + reason.summary
            case .cloudAsked:
                hasCloud = true
                cloud = L("云端：问了，但没等到回复", "Cloud: asked, but no reply came in time to be used")
            case .cloudKnown:
                hasCloud = true
                cloud = nil
            case .cloudCancelled: cloud = L("过期：回复之前就继续打字、选词或离开了", "Stale: typed on, picked or left before the reply")
            case .cloudEnded(let outcome, _, _, _):
                cloud = switch outcome {
                case .answered: nil
                case .refused: L("校验：", "Validation: ") + outcome.summary
                case .unusableReply: L("解析：", "Parsing: ") + outcome.summary
                default: L("云端请求：", "Cloud request: ") + outcome.summary
                }
            case .cloudLanded(let landing): cloud = landing == .led ? nil : L("使用：", "Use: ") + Self.name(landing)
            case .localMissing: local = L("本机排序：没有可用的模型", "Ranking on this iPhone: no model to use")
            case .localAnswered(let winner, let time, true): local = winner == nil ? nil : L("本机排序：\(time) 毫秒才算完，来不及换到第一", "Ranking on this iPhone: took \(time) ms, too late to move anything")
            case .localAnswered(let winner?, _, false), .localKnown(let winner?): local = L("本机排序：选了“\(winner)”，但没有换到第一", "Ranking on this iPhone: chose “\(winner)”, but it wasn't moved to the front")
            case .localAnswered(nil, _, _), .localKnown(nil), .localApplied: local = nil
            default: break
            }
        }
        if let cloud { return cloud }
        if let local { return local }
        guard !hasCloud else { return nil }
        return switch settings.cloud {
        case .awaitsConsent: L("云端同意：智能排序还没有得到同意，没有问处理模型", "Cloud consent: Smart Ranking awaits your OK, so the text model wasn't asked")
        case .noSetup: L("云端配置：", "Cloud setup: ") + TypingAssistanceOutcome.noSetup.summary
        case .off, .on: nil
        }
    }

    private static func name(_ landing: RankingLanding) -> String {
        switch landing {
        case .led: L("排到第一", "came first")
        case .behind: L("排在你自己的词或词典里的词后面", "placed behind your own word or one in the dictionary")
        case .unlisted: L("含你不想看到的词，没有放进候选", "left out because you don't want it offered")
        case .touched: L("到的时候你已经碰过候选栏，顺序已冻结", "you had touched the bar by then, so the order was frozen")
        case .heldBack: L("全部候选一直开着，没有用上", "all candidates stayed open, so it wasn't used")
        case .outdated: L("过期：用上之前就继续打字、选词或离开了", "stale: you typed on, picked or left before it was used")
        case .withdrawn: L("它用到的内容已被关闭或清除", "made from something since turned off or cleared")
        }
    }

    // MARK: - The report

    /// What was meant is typed in later, so it hasn't been checked for
    /// secrets as the rest was.
    func report(expected: String? = nil, isSensitive: (String) -> Bool) -> String {
        let meant = expected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isSecret = isSensitive(meant)
        let expected = isSecret ? "" : meant
        func isOn(_ value: Bool) -> String { value ? L("开", "on") : L("关", "off") }
        let cloud = switch settings.cloud {
        case .off: L("关", "off")
        case .awaitsConsent: L("等待同意", "awaiting consent")
        case .noSetup: L("已同意，但键盘读不到配置", "agreed to, but the keyboard can't read the setup")
        case .on(let provider, let model, let english): L("已同意，\(provider) / \(model)，英文纠错\(isOn(english))", "agreed to, \(provider) / \(model), English correction \(isOn(english))")
        }
        var lines = [
            L("输入诊断报告", "Typing report"),
            L("时间：", "Time: ") + date.ISO8601Format(),
            L("版本：", "Version: ") + "\(settings.version), \(settings.system)",
            L("设置：误触纠正\(isOn(settings.correctsKeys))，模糊音 \(settings.fuzzyPairs) 组，本机排序\(isOn(settings.ranksHere))，读取上下文\(isOn(settings.readsContext))",
              "Settings: nearby keys \(isOn(settings.correctsKeys)), fuzzy pairs \(settings.fuzzyPairs), ranking on this iPhone \(isOn(settings.ranksHere)), Field Context \(isOn(settings.readsContext))"),
            L("云端排序：", "Smart Ranking: ") + cloud,
            "",
            L("字母：", "Letters: ") + letters,
            L("上屏：", "Went in: ") + (result ?? L("（没有）", "(nothing)")),
        ]
        if isSecret { lines.append(L("想打：（像是密钥等敏感内容，没有写进报告）", "Meant: (left out, as it looks like a secret)")) }
        if !expected.isEmpty { lines.append(L("想打：", "Meant: ") + expected) }
        lines += [L("断点：", "Breakpoint: ") + breakpoint(expected: expected), "", L("过程（从第一个键起的毫秒数）", "Steps (ms since the first key)")]
        lines += steps.map { "+\($0.milliseconds)  \(Self.line($0.event))" }
        lines += ["", L("不含光标前的文字、个人习惯的内容、密钥、服务地址和服务返回的错误文字。但模型的原始回复里可能仍有其中很短的片段，比如人名，分享前请看一眼。", "Leaves out the text before the cursor, what your habits say, keys, service addresses and error texts. Short pieces of these, such as a name, may still be in the model's raw reply, so look it over before sharing.")]
        return lines.joined(separator: "\n")
    }

    private static func list(_ texts: [String]) -> String { texts.isEmpty ? L("（空）", "(none)") : texts.joined(separator: " | ") }

    private static func line(_ event: Event) -> String {
        let same = L("第一个不变", "the first one stays")
        switch event {
        case .key(let key, let nearby):
            return L("触键：", "Touch: ") + key + (nearby.isEmpty ? "" : L("（也可能是 ", " (or ") + nearby.joined(separator: " ") + L("）", ")"))
        case .deleted: return L("触键：删除", "Touch: delete")
        case .read(_, let reading, let corrected, let candidates):
            return L("切分：", "Segmentation: ") + reading + (corrected.map { L("，纠正为 ", ", corrected to ") + $0 } ?? "") + L("；词典：", "; dictionary: ") + list(candidates)
        case .localAsked(let first, let others): return L("本机排序：比较 ", "Ranking here: compares ") + list([first] + others)
        case .localAnswered(let winner, let time, let isLate):
            return L("本机排序：\(time) 毫秒，", "Ranking here: \(time) ms, ") + (winner ?? same) + (isLate ? L("，超时没用", ", too late to use") : "")
        case .localKnown(let winner): return L("本机排序：算过，", "Ranking here: known, ") + (winner ?? same)
        case .localMissing: return L("本机排序：没有可用的模型", "Ranking here: no model to use")
        case .localApplied(let first): return L("本机排序：已换，现在第一是 ", "Ranking here: applied, first is now ") + first
        case .cloudSkipped(let reason): return L("云端触发：", "Cloud trigger: ") + reason.summary
        case .cloudAsked(let question):
            let failures = question.failures.formatted(.number.precision(.fractionLength(0...1)))
            return [
                L("云端触发：停顿 \(question.pause) 毫秒后提问，最多等 \(question.timeout) 毫秒；同意有效；熔断：连续失败 \(failures)/3", "Cloud trigger: asked after a \(question.pause) ms pause, waits up to \(question.timeout) ms; consent holds; fuse: \(failures)/3 failures"),
                L("请求字段：", "Request fields: ") + (question.isEnglish ? L("英文", "English") : L("中文", "Chinese")) + L("，字母 ", ", letters ") + question.letters
                    + L("，切分 ", ", split ") + (question.syllables.isEmpty ? "-" : question.syllables.joined(separator: " "))
                    + (question.isSpelledInFull ? L("，全拼", ", spelled in full") : "")
                    + (question.picked.isEmpty ? "" : L("，已选 ", ", picked ") + question.picked)
                    + L("，候选 ", ", candidates ") + list(question.candidates)
                    + L("，上文 \(question.before) 字，常用词 \(question.phrases)，选词 \(question.picks)，近期句子 \(question.recent)", ", \(question.before) characters before it, \(question.phrases) phrases, \(question.picks) picks, \(question.recent) recent sentences"),
            ].joined(separator: "\n    ")
        case .cloudKnown(let correction): return L("云端：问过，整句：", "Cloud: known, sentence: ") + (correction ?? L("（没有）", "(none)"))
        case .cloudReply(let text): return L("原始回复：", "Raw reply: ") + (text ?? L("（重复了上文或个人习惯，已隐藏）", "(hidden, as it repeats the text before the input or your habits)"))
        case .cloudEnded(let outcome, let time, let correction, let order):
            return L("解析与校验：\(time) 毫秒，", "Parsing and validation: \(time) ms, ") + outcome.summary
                + (outcome == .answered ? L("；整句：", "; sentence: ") + (correction ?? L("（没有）", "(none)")) + L("；顺序：", "; order: ") + list(order) : "")
        case .cloudCancelled: return L("过期：没等到回复就继续打字、选词或离开", "Stale: typed on, picked or left before the reply")
        case .cloudLanded(let landing): return L("云端整句：", "Cloud sentence: ") + name(landing)
        case .cloudApplied(let first): return L("云端排序：已用，现在第一是 ", "Cloud ranking: applied, first is now ") + first
        case .frozen: return L("冻结：碰了候选栏，顺序不再变", "Frozen: the bar was touched, so the order stays")
        case .picked(let text, let place, let first):
            return L("选词：", "Picked: ") + text + (place.map { L("（第 \($0 + 1) 个）", " (number \($0 + 1))") } ?? "") + (first == text ? "" : L("，当时第一是 ", ", first was ") + first)
        case .inserted(let text): return L("上屏：", "Went in: ") + text
        case .insertedLetters(let text): return L("上屏原字母：", "Went in as typed: ") + text
        case .discarded: return L("放弃了这次输入", "Input discarded")
        }
    }
}

/// JSON may spell any character as an escape: \u660e is 明.
enum EscapedText {
    /// `text`, and what it says with its escapes read, also those within them.
    static func readings(of text: String) -> [String] {
        var readings = [text]
        for _ in 0..<3 {
            let next = unescaped(readings[readings.count - 1])
            guard next != readings.last else { break }
            readings.append(next)
        }
        return readings
    }

    private static func unescaped(_ text: String) -> String {
        let units = Array(text.utf16)
        // UTF-16, as a character may take two escapes.
        var read: [UInt16] = [], place = 0
        while place < units.count {
            let next = place + 1 < units.count && units[place] == 0x5C ? UnicodeScalar(units[place + 1]) : nil
            switch next {
            case "u" where place + 6 <= units.count:
                if let unit = UInt16(String(decoding: units[place + 2..<place + 6], as: UTF16.self), radix: 16) {
                    read.append(unit)
                    place += 6
                    continue
                }
            case "n", "r", "t":
                read.append(0x20)
                place += 2
                continue
            case "\"", "/", "\\":
                read.append(units[place + 1])
                place += 2
                continue
            default: break
            }
            read.append(units[place])
            place += 1
        }
        return String(decoding: read, as: UTF16.self)
    }
}

/// The last inputs, newest last. Only on this phone and not in backups.
enum TypingTraces {
    static let limit = 20
    /// As long as typed text shows in the history.
    static let maxAge: TimeInterval = 30 * 86_400
    /// So that no key waits for it.
    private static let queue = DispatchQueue(label: "typing-traces", qos: .utility)

    /// `mayKeep` is asked by when an input began, also about those already
    /// there.
    static func add(_ trace: TypingTrace, to file: URL, now: Date = Date(), mayKeep: @escaping @Sendable (Date) -> Bool) {
        queue.async {
            // The app may be clearing it.
            try? FileLock.holding(file) {
                guard mayKeep(trace.date) else { return }
                let stored = PrivateFile<TypingTrace>(file)
                stored.update {
                    $0.append(trace)
                    $0.removeAll { isExpired($0, now) || !mayKeep($0.date) }
                    $0.removeFirst(max(0, $0.count - limit))
                }
                // Clearing doesn't wait for the lock, so this may have brought
                // back what it had just deleted.
                if stored.entries.contains(where: { !mayKeep($0.date) }) {
                    stored.update { $0.removeAll { !mayKeep($0.date) } }
                }
            }
        }
    }

    /// Deletes what is too old or was to be cleared. Not while the keyboard is
    /// saving, which does the same.
    static func tidy(_ file: URL, now: Date = Date(), mayKeep: (Date) -> Bool) {
        try? FileLock.holding(file, patience: 0) {
            func isOver(_ trace: TypingTrace) -> Bool { isExpired(trace, now) || !mayKeep(trace.date) }
            guard try PrivateFile<TypingTrace>.read(file).contains(where: isOver) else { return }
            PrivateFile<TypingTrace>(file).update { $0.removeAll(where: isOver) }
        }
    }

    /// Newest first.
    static func read(_ file: URL, now: Date = Date()) throws -> [TypingTrace] {
        try PrivateFile<TypingTrace>.read(file).filter { !isExpired($0, now) }.reversed()
    }

    static func waitUntilSaved() { queue.sync {} }

    private static func isExpired(_ trace: TypingTrace, _ now: Date) -> Bool { now.timeIntervalSince(trace.date) > maxAge }
}
