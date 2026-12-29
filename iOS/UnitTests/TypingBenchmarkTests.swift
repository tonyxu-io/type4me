import XCTest

/// Types the same sentences every time and prints how the candidates behaved,
/// to compare one version with the next. Lines begin with "benchmark".
@MainActor
final class TypingBenchmarkTests: XCTestCase {
    private final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var textBefore = ""
        func insert(_ text: String) { textBefore += text }
        func deleteBackward() { _ = textBefore.popLast() }
        func returnKey() { textBefore += "\n" }
        func moveCursor(by offset: Int) {}
    }

    private struct Sample {
        let before: String, letters: String, wanted: String
    }

    private static let samples = [
        ("你家装修还要", "duojiuhao", "多久好"), ("请结合实际认真组织", "shishi", "实施"),
        ("我昨天去看电影，", "henyouyisi", "很有意思"), ("今天天气不错，我们", "yiqichuquwan", "一起出去玩"),
        ("", "wozhengzailushang", "我正在路上"), ("这件事情", "zenmebanne", "怎么办呢"),
        ("他说下周三之前要把", "baogaojiaogeilaoban", "报告交给老板"), ("晚上", "qunalichifan", "去哪里吃饭"),
        ("不知道这家餐馆的推荐菜有", "naxie", "哪些"), ("明天的会议", "gaidaoxiawu", "改到下午"),
        ("", "nishenmeshihouhuilai", "你什么时候回来"), ("这个问题", "womenzaitaolunyixia", "我们再讨论一下"),
        ("孩子", "yijingshuizhaole", "已经睡着了"), ("麻烦你", "bawenjianfageiwo", "把文件发给我"),
        ("路上堵车，", "keyaowanyidian", "可能要晚一点"), ("谢谢，", "tebiehaochi", "特别好吃"),
    ].map { Sample(before: $0.0, letters: $0.1, wanted: $0.2) }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TypingBenchmarkTests-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func makeModel(_ scorer: any CandidateScoring, corrections: CorrectionHistory? = nil) throws -> TypingModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TypingBenchmarkTests"))
        defaults.removePersistentDomain(forName: "TypingBenchmarkTests")
        let memory = TypingMemory(defaults: defaults)
        memory.language = .chinese
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false, options: TypingOptions(correctsKeys: true))
        // A busy test machine must not decide what is measured.
        let local = LocalRanker(context: { [target] in target.textBefore }, limit: .seconds(5)) { scorer }
        model.assist(ranker: nil, suggester: nil, corrections: corrections.map { CorrectionLearner(history: $0, isWord: { _ in false }) }, local: local)
        return model
    }

    /// How often the first candidate was replaced after the bar showed it, and
    /// how long the last replacement took.
    private struct Seen {
        var keys = 0, changes = 0
        var waits: [Double] = []

        func line(_ name: String) -> String {
            let sorted = waits.sorted()
            let times = sorted.isEmpty ? "" : String(format: ", p50 %.1f ms, p95 %.1f ms", sorted[sorted.count / 2], sorted[sorted.count * 95 / 100])
            return "benchmark \(name): \(changes) late changes in \(keys) keys\(times)"
        }
    }

    private func press(_ key: Key, _ model: TypingModel, _ seen: inout Seen) async throws {
        clock += 1
        let began = ContinuousClock.now
        model.tap(key)
        seen.keys += 1
        var first = model.candidates.first?.text
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(3))
            guard model.candidates.first?.text != first else { continue }
            first = model.candidates.first?.text
            seen.changes += 1
            seen.waits.append(began.duration(to: .now) / .milliseconds(1))
        }
    }

    func testCandidatesHoldStill() async throws {
        let loaded = await CandidateModel.load()
        let model = try makeModel(try XCTUnwrap(loaded))
        var typed = Seen(), deleted = Seen(), again = Seen()
        var right = 0, same = 0
        for sample in Self.samples {
            target.textBefore = sample.before
            for letter in sample.letters { try await press(.character(String(letter)), model, &typed) }
            let first = model.candidates.first?.text
            if first == sample.wanted { right += 1 }
            let end = sample.letters.suffix(4)
            for _ in end { try await press(.delete, model, &deleted) }
            for letter in end { try await press(.character(String(letter)), model, &again) }
            if model.candidates.first?.text == first { same += 1 }
            model.tap(.enter)
        }
        print(typed.line("typing"))
        print(deleted.line("deleting"))
        print(again.line("typing again"))
        print("benchmark first candidate: \(right) of \(Self.samples.count) right, \(same) the same after deleting and typing again")
        XCTAssertGreaterThanOrEqual(right, Self.samples.count * 3 / 4)
    }

    /// One or two initials, alone and after a word.
    private static let initials = [
        ("", "hj", "回家"), ("", "jt", "今天"), ("", "mt", "明天"), ("", "xx", "谢谢"), ("", "ms", "没事"), ("", "nh", "你好"),
        ("", "wm", "我们"), ("", "zm", "怎么"), ("", "bs", "不是"), ("", "gj", "感觉"), ("", "zt", "昨天"), ("", "hh", "哈哈"),
        ("", "w", "我"), ("", "n", "你"), ("", "d", "的"), ("", "h", "和"),
        ("保护", "hj", "环境"), ("我想", "hj", "回家"), ("什么时候", "hj", "回家"), ("学习", "hj", "环境"), ("工作", "hj", "环境"),
        ("我不", "zd", "知道"), ("今天天气", "hh", "很好"), ("我们明天", "jm", "见面"), ("你什么", "sh", "时"), ("我先去", "sb", "上班"),
        ("我", "h", "还"), ("吃饭", "l", "了"), ("我现在", "z", "在"), ("他", "s", "是"),
    ].map { Sample(before: $0.0, letters: $0.1, wanted: $0.2) }

    func testInitials() async throws {
        let loaded = await CandidateModel.load()
        let model = try makeModel(try XCTUnwrap(loaded))
        var alone = Seen(), after = Seen()
        var right = 0, near = 0
        for sample in Self.initials {
            target.textBefore = sample.before
            for letter in sample.letters {
                if sample.before.isEmpty { try await press(.character(String(letter)), model, &alone) } else { try await press(.character(String(letter)), model, &after) }
            }
            let place = model.candidates.firstIndex { $0.text == sample.wanted }
            if place == 0 { right += 1 } else { print("benchmark initials: \(sample.before)|\(sample.letters) gives \(model.candidates.prefix(3).map(\.text)), not \(sample.wanted)") }
            if let place, place < 5 { near += 1 }
            model.tap(.enter)
        }
        print(alone.line("initials alone"))
        print(after.line("initials after a word"))
        print("benchmark initials: \(right) of \(Self.initials.count) first, \(near) among the first five")
        XCTAssertEqual(alone.changes, 0)
        XCTAssertGreaterThanOrEqual(right, Self.initials.count * 3 / 4)
    }

    /// Put right in the history once, then typed in another sentence.
    func testFixesHelpInOtherSentences() async throws {
        let loaded = await CandidateModel.load()
        let scorer = try XCTUnwrap(loaded)
        // What was typed, what it became in the history, then another sentence.
        let fixes: [(typed: [String], text: String, fixed: String, next: String, wanted: String)] = [
            (["kai", "hui"], "开会", "开汇", "mingtiankaihui", "明天开汇"),
            (["zhang", "wei"], "张伟", "张威", "zhangweilaile", "张威来了"),
            (["chen", "si", "yuan"], "陈思源", "陈思媛", "chensiyuanlaile", "陈思媛来了"),
            (["wo", "gei", "li", "na", "fa", "le", "xiao", "xi", "ye", "zhao", "wang", "yu"], "我给李娜发了消息也找王宇", "我给李那发了消息也找王羽", "wangyuhuilaile", "王羽回来了"),
            // Read as lin an, so this one isn't found.
            (["wo", "gei", "li", "na", "fa", "le", "xiao", "xi", "ye", "zhao", "wang", "yu"], "我给李娜发了消息也找王宇", "我给李那发了消息也找王羽", "linahuilaile", "李那回来了"),
        ]
        var first = 0, near = 0
        for (index, fix) in fixes.enumerated() {
            let history = CorrectionHistory(file: folder.appendingPathComponent("\(index)"), now: { [unowned self] in clock })
            for lesson in TypingFix.lessons(from: [TypedPiece(text: fix.text, syllables: fix.typed)], to: fix.fixed, isWord: { _ in false }) { lesson.teach(history) }
            let model = try makeModel(scorer, corrections: history)
            target.textBefore = ""
            var seen = Seen()
            for letter in fix.next { try await press(.character(String(letter)), model, &seen) }
            let place = model.candidates.firstIndex { $0.text == fix.wanted }
            if place == 0 { first += 1 }
            if let place, place < 3 { near += 1 }
            model.tap(.enter)
        }
        print("benchmark fixes in other sentences: \(first) first, \(near) among the first three, of \(fixes.count)")
        XCTAssertGreaterThanOrEqual(near, fixes.count - 1)
    }
}
