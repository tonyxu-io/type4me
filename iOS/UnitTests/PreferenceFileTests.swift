import XCTest

/// Exporting and importing preferences: what gets out, what gets in, and the
/// counts shown for it.
@MainActor
final class PreferenceFileTests: XCTestCase {
    private let clock = Date(timeIntervalSince1970: 1_800_000_000.75)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PreferenceFileTests-\(UUID().uuidString)")
    private var hotwords: [String] = []
    private var quickPhrases: [String] = []
    private var fuzzy: FuzzyPairs?
    private var language: AppLanguage?

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        language = AppLanguage.override
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        AppLanguage.override = language
    }

    // MARK: - Export

    func testExportLeavesOutWhatIsSensitive() throws {
        let local = Preferences(
            hotwords: ["Type4Me", "claude-sonnet-4-5", "someone@example.com", "sk-abcdefghijkl1234", "13800000000"],
            quickPhrases: ["请寄到 {地址}，谢谢", "我的邮箱是 someone@example.com", "Call me on 138 0000 0000"],
            fuzzy: [.zhZ, .nL],
            picks: [pick("hlm", "好了吗"), pick("yaoling", "一三八零零零零")],
            phrases: [phrase("明天开会"), phrase("一三八零零零零零零零零")],
            sentences: [
                sentence("我们明天下午开会"), sentence("我的密码是abc123"), sentence("验证码是 482913"),
                sentence("详情见 https://example.com"), sentence("很久以前说过的话", days: 31),
            ]
        )
        let export = PreferenceMerge.prepare(local, now: clock)
        XCTAssertEqual(export.counts[.hotwords], PreferenceCounts(added: 2, sensitive: 3))
        XCTAssertEqual(export.counts[.quickPhrases], PreferenceCounts(added: 1, sensitive: 2))
        XCTAssertEqual(export.counts[.fuzzyPinyin], PreferenceCounts(added: 2))
        XCTAssertEqual(export.counts[.picks], PreferenceCounts(added: 1, sensitive: 1))
        XCTAssertEqual(export.counts[.phrases], PreferenceCounts(added: 1, sensitive: 1))
        XCTAssertEqual(export.counts[.sentences], PreferenceCounts(added: 1, sensitive: 3, expired: 1))

        let text = String(decoding: try PreferenceFile.encode(export.result, at: clock), as: UTF8.self)
        for secret in ["example.com", "sk-", "138", "一三八", "abc123", "482913", "很久"] {
            XCTAssertFalse(text.contains(secret), secret)
        }
    }

    func testAFileReadsBackAsItWasWritten() throws {
        let context = PhraseContext(before: "我们", returnKey: .send, isTechnical: true)
        let content = Preferences(
            hotwords: ["Type4Me", "a/b"], quickPhrases: ["今天是{日期}\n{weekday}"], fuzzy: [.shS, .inIng],
            picks: [pick("hlm", "好了吗", count: 7)],
            phrases: [.init(phrase: "明天开会", context: context, count: 3, lastUsed: clock, isWhole: true)],
            sentences: [sentence("我们明天下午开会", count: 2)]
        )
        let file = try PreferenceFile(PreferenceFile.encode(content, at: clock))
        var expected = content
        let second = Date(timeIntervalSince1970: 1_800_000_000)
        expected.picks[0].lastUsed = second
        expected.phrases[0].lastUsed = second
        expected.sentences[0].lastUsed = second
        XCTAssertEqual(file.content, expected)
        XCTAssertEqual(file.exportedAt, second)
        XCTAssertEqual(file.unreadable, [:])
    }

    func testOnlyTheChosenSectionsAreWritten() throws {
        let content = Preferences(hotwords: ["Type4Me"], fuzzy: [.zhZ], picks: [pick("hlm", "好了吗")], sentences: [sentence("我们明天下午开会")])
        let data = try PreferenceFile.encode(content.only([.hotwords, .picks]), at: clock)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["exportedAt", "format", "hotwords", "picks", "version"])
        XCTAssertEqual(try PreferenceFile(data).sections, [.hotwords, .picks])
    }

    // MARK: - Merge

    func testCountsAndMergedValues() throws {
        let local = Preferences(
            hotwords: ["Type4Me", "SwiftUI"], fuzzy: [.zhZ],
            picks: [pick("hlm", "好了吗", count: 5, days: 2), pick("zj", "最近", count: 4, days: 1)],
            phrases: [phrase("明天开会", count: 2, days: 3)],
            sentences: [sentence("我们明天下午开会", count: 1, days: 2)]
        )
        let file = PreferenceFile(content: Preferences(
            hotwords: ["type4me", "Xcode", " xcode "], fuzzy: [.zhZ, .nL],
            picks: [pick("hlm", "好了吗", count: 3, days: 1), pick("zj", "最近", count: 4, days: 9), pick("zj", "自己", count: 2), pick("zj", "自己", count: 6)],
            phrases: [phrase("明天开会", count: 9, days: 5), phrase("明天开会", count: 1, returnKey: .search), phrase("a", count: 1)],
            sentences: [sentence("我们明天下午开会", count: 4, days: 6), sentence("周末一起去爬山"), sentence("太久以前说的一句话", days: 40)]
        ))
        let merge = PreferenceMerge(file, into: local, now: clock)
        XCTAssertEqual(merge.counts[.hotwords], PreferenceCounts(added: 1, unchanged: 1, duplicates: 1))
        XCTAssertEqual(merge.counts[.fuzzyPinyin], PreferenceCounts(added: 1, unchanged: 1))
        XCTAssertEqual(merge.counts[.picks], PreferenceCounts(added: 1, updated: 1, unchanged: 1, duplicates: 1))
        XCTAssertEqual(merge.counts[.phrases], PreferenceCounts(added: 1, updated: 1, invalid: 1))
        XCTAssertEqual(merge.counts[.sentences], PreferenceCounts(added: 1, updated: 1, expired: 1))
        XCTAssertEqual(merge.changes(in: Set(PreferenceSection.allCases)), 8)
        XCTAssertEqual(merge.changes(in: [.hotwords, .picks]), 3)

        XCTAssertEqual(merge.result.hotwords, ["Type4Me", "SwiftUI", "Xcode"])
        XCTAssertEqual(merge.result.fuzzy, [.zhZ, .nL])
        XCTAssertEqual(merge.result.picks, [
            pick("hlm", "好了吗", count: 5, days: 1), pick("zj", "最近", count: 4, days: 1), pick("zj", "自己", count: 6),
        ])
        XCTAssertEqual(merge.result.phrases, [phrase("明天开会", count: 9, days: 3), phrase("明天开会", count: 1, returnKey: .search)])
        XCTAssertEqual(merge.result.sentences, [sentence("我们明天下午开会", count: 4, days: 2), sentence("周末一起去爬山")])
    }

    func testTheSameFileTwiceAddsNothing() throws {
        let content = Preferences(
            hotwords: ["Type4Me"], quickPhrases: ["我到了"], fuzzy: [.enEng], picks: [pick("hlm", "好了吗", count: 5)], corrections: [correction("teh", "the")],
            phrases: [phrase("明天开会", count: 2)], sentences: [sentence("我们明天下午开会", count: 3)],
            blocked: [.init(phrase: "你号", blockedAt: ago(1))]
        )
        let file = try PreferenceFile(PreferenceFile.encode(content, at: clock))
        XCTAssertEqual(PreferenceMerge(file, into: content, now: clock).changes(in: Set(PreferenceSection.allCases)), 0, "one's own export")
        let once = PreferenceMerge(file, into: Preferences(), now: clock)
        XCTAssertEqual(once.changes(in: Set(PreferenceSection.allCases)), 8)
        let twice = PreferenceMerge(file, into: once.result, now: clock)
        XCTAssertEqual(twice.result, once.result)
        for section in PreferenceSection.allCases { XCTAssertEqual(twice.counts[section], PreferenceCounts(unchanged: 1), section.rawValue) }
    }

    func testCountsAreCappedAndNeverLowered() {
        let file = PreferenceFile(content: Preferences(picks: [pick("hlm", "好了吗", count: 1_000_000), pick("zj", "最近", count: 1_000_000), pick("a", "啊", count: 0)]))
        let merge = PreferenceMerge(file, into: Preferences(picks: [pick("hlm", "好了吗", count: 1_200)]), now: clock)
        XCTAssertEqual(merge.counts[.picks], PreferenceCounts(added: 1, unchanged: 1, invalid: 1))
        XCTAssertEqual(merge.result.picks.map(\.count), [1_200, 999])
    }

    /// They are learned, so they have to survive the way to another iPhone.
    func testPicksWithEnglishAndSentencesWithCommasAreImported() throws {
        let entries = [("wozaiyonggithub", "我在用GitHub"), ("x", "密码123"), ("x", "a@b.com")].map {
            PickHistory.Entry(input: $0.0, syllables: [], phrase: $0.1, count: 1, isDeliberate: true, lastUsed: clock)
        } + [PickHistory.Entry(input: "hlm", syllables: [], phrase: "好了吗", count: 1, isDeliberate: true, lastUsed: clock)]
        let phrases = ["好的，我马上到", "好的、谢谢", "，。"].map {
            PhraseHistory.Entry(phrase: $0, context: PhraseContext(before: "", returnKey: .send), count: 1, lastUsed: clock, isWhole: true)
        }
        let merge = PreferenceMerge(PreferenceFile(content: Preferences(picks: entries, phrases: phrases)), into: Preferences(), now: clock)
        XCTAssertEqual(merge.result.picks.map(\.phrase), ["我在用GitHub"])
        XCTAssertEqual(merge.result.phrases.map(\.phrase), ["好的，我马上到"])
    }

    func testADateToComeIsNow() {
        let file = PreferenceFile(content: Preferences(picks: [pick("hlm", "好了吗", days: -400)]))
        XCTAssertEqual(PreferenceMerge(file, into: Preferences(), now: clock).result.picks.first?.lastUsed, clock)
    }

    private func correction(_ input: String, _ right: String, _ syllables: [String] = [], count: Int = 1, days: Double = 0) -> CorrectionHistory.Entry {
        .init(input: input, syllables: syllables, right: right, count: count, lastUsed: clock - days * 86_400)
    }

    func testCorrectionsAreCheckedAndMerged() throws {
        let here = [correction("teh", "the", count: 5, days: 3), correction("shishi", "实施", ["shi", "shi"])]
        let there = [
            correction("teh", "the", count: 2, days: 1), correction("shishi", "实施", ["shi", "shi"]), correction("SHISHI", "试试", ["Shi", "shi"], count: 2_000),
            correction("iphone", "iPhone"), correction("the", "The"), correction("te", "the"), correction("nihso", "hello", ["ni", "hso"]),
            correction("yaoling", "一三八零零零零", ["yao", "ling"]), correction("teh", "ten", count: 0), correction("cat5", "cat"),
        ]
        let merge = PreferenceMerge(PreferenceFile(content: Preferences(corrections: there)), into: Preferences(corrections: here), now: clock)
        XCTAssertEqual(merge.counts[.corrections], PreferenceCounts(added: 2, updated: 1, unchanged: 1, sensitive: 1, invalid: 5))
        XCTAssertEqual(merge.result.corrections, [
            correction("teh", "the", count: 5, days: 1), here[1], correction("shishi", "试试", ["shi", "shi"], count: 999), correction("iphone", "iPhone"),
        ])
        let data = try PreferenceFile.encode(merge.result, at: clock)
        let read = try PreferenceFile(data).content
        XCTAssertEqual(read.corrections.map(\.right), merge.result.corrections.map(\.right))
        XCTAssertEqual(PreferenceMerge(PreferenceFile(content: read), into: merge.result, now: clock).changes(in: [.corrections]), 0)
    }

    func testQuickPhrasesKeepTheirOrderAndNewOnesGoLast() {
        let here = ["我到了", "晚点回你"]
        let there = ["晚点回你", " 路上堵车 \n", "路上堵车", "  ", String(repeating: "长", count: 501), "OK"]
        let merge = PreferenceMerge(PreferenceFile(content: Preferences(quickPhrases: there)), into: Preferences(quickPhrases: here), now: clock)
        XCTAssertEqual(merge.counts[.quickPhrases], PreferenceCounts(added: 2, unchanged: 1, duplicates: 1, invalid: 2))
        XCTAssertEqual(merge.result.quickPhrases, ["我到了", "晚点回你", "路上堵车", "OK"])
        let full = (0..<99).map(word)
        let tight = PreferenceMerge(PreferenceFile(content: Preferences(quickPhrases: there)), into: Preferences(quickPhrases: full), now: clock)
        XCTAssertEqual(tight.counts[.quickPhrases]?.noRoom, 2)
        XCTAssertEqual(tight.result.quickPhrases, full + ["晚点回你"])
    }

    func testNothingHereMakesRoom() {
        let here = (0..<PhraseHistory.maxEntries - 2).map { phrase(word($0)) }
        let there = [phrase("说过一次", count: 1), phrase("说过九次", count: 9), phrase("说过五次", count: 5)]
        let merge = PreferenceMerge(PreferenceFile(content: Preferences(phrases: there)), into: Preferences(phrases: here), now: clock)
        XCTAssertEqual(merge.counts[.phrases], PreferenceCounts(added: 2, noRoom: 1))
        XCTAssertEqual(merge.result.phrases.count, 400)
        XCTAssertEqual(Array(merge.result.phrases.prefix(here.count)), here)
        XCTAssertEqual(merge.result.phrases.suffix(2).map(\.phrase), ["说过九次", "说过五次"])
    }

    func testSentencesStayOldestFirstAndExpiredOnesMakeRoom() {
        let here = (0..<198).map { sentence("这里的句子\(word($0))", days: 10) } + [sentence("过期的句子", days: 35), sentence("另一句过期的", days: 36)]
        let there = [sentence("昨天说的话", days: 1), sentence("前天说的话", days: 2), sentence("二十天前的话", days: 20)]
        let merge = PreferenceMerge(PreferenceFile(content: Preferences(sentences: there)), into: Preferences(sentences: here), now: clock)
        XCTAssertEqual(merge.counts[.sentences], PreferenceCounts(added: 2, noRoom: 1))
        XCTAssertEqual(merge.result.sentences.count, 200)
        XCTAssertEqual(merge.result.sentences.suffix(2).map(\.text), ["前天说的话", "昨天说的话"])
        XCTAssertFalse(merge.result.sentences.contains { $0.text.contains("过期") })
    }

    // MARK: - Files from elsewhere

    func testImportLeavesOutWhatIsSensitive() throws {
        let file = try PreferenceFile(Data(#"""
        {"format": "type4me.preferences", "version": 1, "somethingNew": {"a": 1},
         "hotwords": ["Type4Me", "ghp_abcdefghijklmnop", 7, null, "  "],
         "fuzzyPinyin": ["zh-z", "f-h"],
         "picks": [{"input": "HLM", "syllables": ["h","l","m"], "phrase": "好了吗", "count": 2, "deliberate": true, "lastUsed": "2026-12-01T08:00:00Z"},
                   {"input": "h1", "syllables": ["h"], "phrase": "好", "count": 2, "deliberate": true, "lastUsed": "2026-12-01T08:00:00Z"},
                   {"input": "hao", "phrase": "好"}],
         "phrases": [{"phrase": "开会", "count": 1, "lastUsed": "2026-12-01T08:00:00Z", "context": {"place": "middle", "technical": false, "returnKey": "send", "tail": "36"}},
                     {"phrase": "开会", "count": 1, "lastUsed": "2026-12-01T08:00:00Z", "context": {"place": "middle", "technical": false, "returnKey": "send", "tail": "太长了"}},
                     {"phrase": "开会", "count": 1, "lastUsed": "2026-12-01T08:00:00Z", "context": {"place": "moon", "technical": false, "returnKey": "send"}}],
         "sentences": [{"text": "卡号 4111 1111 1111 1111 别忘了", "count": 1, "lastUsed": "2027-01-15T00:00:00Z"},
                       {"text": "好的", "count": 1, "lastUsed": "2027-01-15T00:00:00Z"}]}
        """#.utf8))
        let merge = PreferenceMerge(file, into: Preferences(), now: clock)
        XCTAssertEqual(merge.counts[.hotwords], PreferenceCounts(added: 1, sensitive: 1, invalid: 3))
        XCTAssertEqual(merge.counts[.fuzzyPinyin], PreferenceCounts(added: 1, invalid: 1))
        XCTAssertEqual(merge.counts[.picks], PreferenceCounts(added: 1, invalid: 2))
        XCTAssertEqual(merge.counts[.phrases], PreferenceCounts(added: 1, invalid: 2))
        XCTAssertEqual(merge.counts[.sentences], PreferenceCounts(sensitive: 1, invalid: 1))
        XCTAssertEqual(merge.counts[.hotwords]?.total, 5)
        XCTAssertEqual(merge.result.picks.first?.input, "hlm")
        XCTAssertEqual(merge.result.phrases.first?.context.tail, "00", "as the keyboard keeps it")
        XCTAssertNil(file.exportedAt)
    }

    func testFilesThatCannotBeUsed() {
        func failure(_ text: String) -> PreferenceFile.Failure? {
            do { _ = try PreferenceFile(Data(text.utf8)); return nil } catch { return error as? PreferenceFile.Failure }
        }
        XCTAssertEqual(failure(""), .damaged)
        XCTAssertEqual(failure(#"{"format": "type4me.preferences", "ver"#), .damaged)
        XCTAssertEqual(failure(#"{"format": "type4me.preferences"}"#), .damaged)
        XCTAssertEqual(failure(#"{"format": "type4me.preferences", "version": 1, "hotwords": "x"}"#), .damaged)
        XCTAssertEqual(failure(#"{"format": "type4me.preferences", "version": 2, "hotwords": {}}"#), .newer)
        XCTAssertEqual(failure(#"{"format": "other", "version": 1}"#), .foreign)
        XCTAssertEqual(failure(#"[1, 2]"#), .foreign)
        XCTAssertEqual(failure(#"{"hotwords": ["x"]}"#), .foreign)
        XCTAssertEqual(failure(String(repeating: " ", count: PreferenceFile.maxBytes + 1)), .tooLarge)
        XCTAssertNil(failure(#"{"format": "type4me.preferences", "version": 1}"#))
    }

    // MARK: - On disk

    func testTheKeyboardUsesWhatWasImported() throws {
        let picks = PickHistory(file: store.picks!, now: { self.clock })
        picks.record(Pick(input: "zj", syllables: ["z", "j"], phrase: "最近"))
        let file = PreferenceFile(content: Preferences(
            hotwords: ["Type4Me"], quickPhrases: ["我到了"], fuzzy: [.nL], picks: [pick("hlm", "好了吗", count: 4)], corrections: [correction("teh", "the")],
            phrases: [phrase("明天开会", count: 3)], sentences: [sentence("我们明天下午开会", count: 2)],
            blocked: [.init(phrase: "你号", blockedAt: clock), .init(phrase: "13800000000", blockedAt: clock)]
        ))
        let shown = try store.preview(file)
        XCTAssertNil(try store.apply(file, Set(PreferenceSection.allCases), shown: shown))

        // The same objects a running keyboard holds on to.
        XCTAssertEqual(picks.matches(input: "hlm", syllables: ["h", "l", "m"]).map(\.phrase), ["好了吗"])
        XCTAssertEqual(picks.matches(input: "zj", syllables: ["z", "j"]).map(\.phrase), ["最近"])
        XCTAssertEqual(PhraseHistory(file: store.phrases!, now: { self.clock }).favourites(5), ["明天开会"])
        XCTAssertEqual(TypedTextHistory(file: store.sentences!, now: { self.clock }).recent(before: ""), ["我们明天下午开会"])
        XCTAssertEqual(BlockedWords(file: store.blocked!).phrases, ["你号"])
        XCTAssertEqual(hotwords, ["Type4Me"])
        XCTAssertEqual(quickPhrases, ["我到了"])
        XCTAssertEqual(fuzzy, [.nL])
        XCTAssertEqual(try store.preview(file).changes(in: Set(PreferenceSection.allCases)), 0)
    }

    func testOnlyTheChosenSectionsChange() throws {
        let file = PreferenceFile(content: Preferences(hotwords: ["Type4Me"], fuzzy: [.nL], picks: [pick("hlm", "好了吗")]))
        XCTAssertNil(try store.apply(file, [.hotwords], shown: try store.preview(file)))
        XCTAssertEqual(hotwords, ["Type4Me"])
        XCTAssertNil(fuzzy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.picks!.path))
    }

    func testNothingIsSavedWhenTheCountsShownNoLongerHold() throws {
        let file = PreferenceFile(content: Preferences(hotwords: ["Type4Me"], picks: [pick("hlm", "好了吗", count: 4)]))
        let shown = try store.preview(file)
        XCTAssertEqual(shown.counts[.picks], PreferenceCounts(added: 1))
        PickHistory(file: store.picks!, now: { self.clock }).record(Pick(input: "hlm", syllables: ["h", "l", "m"], phrase: "好了吗"))

        let current = try XCTUnwrap(try store.apply(file, [.hotwords, .picks], shown: shown))
        XCTAssertEqual(current.counts[.picks], PreferenceCounts(updated: 1))
        XCTAssertEqual(hotwords, [])
        XCTAssertEqual(try store.load().picks.map(\.count), [1])
        XCTAssertNil(try store.apply(file, [.hotwords, .picks], shown: current))
        XCTAssertEqual(try store.load().picks.map(\.count), [4])
    }

    /// As on a locked phone: that isn't the same as having nothing.
    func testWhatCannotBeReadIsNotTakenForEmpty() throws {
        try FileManager.default.createDirectory(at: store.phrases!, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.prepareExport())
        XCTAssertThrowsError(try store.preview(PreferenceFile(content: Preferences(phrases: [phrase("明天开会")]))))
        var none = store
        none.picks = nil
        XCTAssertThrowsError(try none.load())
    }

    // MARK: - Words

    func testTheCountsReadWellInBothLanguages() {
        let some = PreferenceCounts(added: 3, updated: 1, unchanged: 20, duplicates: 1, sensitive: 2, expired: 1)
        AppLanguage.override = .zh
        XCTAssertEqual(PreferenceText.changes(some), "新增 3 · 更新 1 · 已有 20")
        XCTAssertEqual(PreferenceText.leftOut(some), "已排除：敏感内容 2 · 超过 30 天 1 · 重复 1")
        XCTAssertEqual(PreferenceText.changes(PreferenceCounts(unchanged: 4)), "没有新内容，4 项都已经有了")
        XCTAssertEqual(PreferenceText.amount(.sentences, 1), "1 句")
        AppLanguage.override = .en
        XCTAssertEqual(PreferenceText.changes(some), "3 new · 1 updated · 20 already here")
        XCTAssertEqual(PreferenceText.leftOut(some), "Left out: 2 sensitive · 1 older than 30 days · 1 repeated")
        XCTAssertEqual(PreferenceText.changes(PreferenceCounts(sensitive: 1)), "Nothing to import")
        XCTAssertNil(PreferenceText.leftOut(PreferenceCounts(added: 1)))
        XCTAssertEqual(PreferenceText.amount(.fuzzyPinyin, 1), "1 pair")
    }

    // MARK: -

    private var store: PreferenceStore {
        PreferenceStore(
            picks: folder.appendingPathComponent("picks.json"),
            corrections: folder.appendingPathComponent("corrections.json"),
            phrases: folder.appendingPathComponent("phrases.json"),
            sentences: folder.appendingPathComponent("typed.json"),
            blocked: folder.appendingPathComponent("blocked.json"),
            hotwords: { self.hotwords }, addHotwords: { self.hotwords += $0 },
            quickPhrases: { self.quickPhrases }, setQuickPhrases: { self.quickPhrases = $0 },
            fuzzy: { self.fuzzy }, setFuzzy: { self.fuzzy = $0 },
            now: { self.clock }
        )
    }

    private func pick(_ input: String, _ phrase: String, count: Int = 1, days: Double = 0) -> PickHistory.Entry {
        .init(input: input, syllables: input.map { String($0) }.suffix(20), phrase: phrase, count: count, isDeliberate: true, lastUsed: ago(days))
    }

    private func phrase(_ text: String, count: Int = 1, days: Double = 0, returnKey: ReturnKey = .send) -> PhraseHistory.Entry {
        .init(phrase: text, context: PhraseContext(before: "", returnKey: returnKey, isTechnical: false), count: count, lastUsed: ago(days), isWhole: true)
    }

    private func sentence(_ text: String, count: Int = 1, days: Double = 0) -> TypedTextHistory.Entry {
        .init(text: text, count: count, lastUsed: ago(days))
    }

    private func ago(_ days: Double) -> Date { clock.addingTimeInterval(-days * 86_400) }

    /// A different two characters for each number.
    private func word(_ number: Int) -> String {
        String(String.UnicodeScalarView([number / 100, number % 100].map { Unicode.Scalar(0x5000 + UInt32($0))! }))
    }
}
