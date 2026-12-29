import XCTest

/// Acceptance: before anything is typed, the first place holds something to
/// send as it is, from the text before the cursor and what the user said.
@MainActor
final class IdleSentenceTests: XCTestCase {
    private final class Field: TypingTarget {
        var text = ""
        var field = TypingField(id: UUID(), returnKey: .send)
        var textBefore: String { text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { XCTFail("nothing here may send") }
        func moveCursor(by offset: Int) {}
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var isPrivate = false
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("IdleSentenceTests-\(UUID().uuidString).json")
    private let typedFile = FileManager.default.temporaryDirectory.appendingPathComponent("IdleSentenceTests-typed-\(UUID().uuidString).json")

    override func tearDownWithError() throws {
        for url in [file, typedFile] { try? FileManager.default.removeItem(at: url) }
    }

    private lazy var history = PhraseHistory(file: file, now: { [unowned self] in clock })

    private func say(_ phrase: String, after before: String = "", times: Int, isWhole: Bool = true) {
        for _ in 0..<times { history.record([(phrase, PhraseContext(before: before, returnKey: .send), isWhole)]) }
    }

    private func makeModel(after before: String, typed: TypedTextHistory? = nil, answer: String? = nil) throws -> TypingModel {
        target.text = before
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "IdleSentenceTests"))
        defaults.removePersistentDomain(forName: "IdleSentenceTests")
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: TypingMemory(defaults: defaults), now: { [unowned self] in clock })
        let complete: ModelQuestions.Complete? = answer.map { answer in { _, _ in answer } }
        model.appeared(enabled: true, usedBefore: false, suggester: PhraseSuggester(
            history: history, context: { [unowned self] in isPrivate ? nil : target.text },
            typed: { typed?.offers(before: $0) ?? [] }, timing: .init(pause: .milliseconds(10)), complete: complete
        ))
        return model
    }

    private func answered(_ model: TypingModel) async throws {
        for _ in 0..<400 where model.suggestionRefreshes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.suggestionRefreshes, 1)
    }

    /// Past the moment in which a tap still means what the bar showed before.
    private func react() { clock += TypingModel.reactionTime }

    // MARK: - From history

    func testASentenceSaidOnceBeatsAWordSaidOften() throws {
        say("我们", times: 9, isWhole: false)
        say("我到楼下了", times: 1)
        let model = try makeModel(after: "")
        XCTAssertEqual(model.suggestions.first, "我到楼下了")
        react()
        model.choose(suggestion: "我到楼下了")
        XCTAssertEqual(target.text, "我到楼下了", "one tap, and nothing sent")
    }

    /// Even where a word follows more often.
    func testTheRestOfAHalfSentenceIsFirst() throws {
        say("我们周末去爬山", times: 1)
        say("都", after: "我们", times: 1)
        say("已经", after: "我们", times: 9, isWhole: false)
        let model = try makeModel(after: "我们")
        XCTAssertEqual(model.suggestions.first, "周末去爬山")
        XCTAssertTrue(model.suggestions.contains("已经"), "\(model.suggestions)")
        react()
        model.choose(suggestion: "周末去爬山")
        XCTAssertEqual(target.text, "我们周末去爬山")
    }

    func testWhatWasWrittenBeforeIsOfferedWhole() throws {
        let typed = TypedTextHistory(file: typedFile, now: { [unowned self] in clock })
        for _ in 1...2 { typed.record("合同已经寄出了，请留意") }
        let model = try makeModel(after: "", typed: typed)
        XCTAssertEqual(model.suggestions.first, "合同已经寄出了，请留意")
    }

    // MARK: - From the text before the cursor

    func testTheModelsSentenceTakesTheFirstPlaceFromWords() async throws {
        let model = try makeModel(after: "我们明天", answer: #"["见","下午三点碰头吧","开会"]"#)
        let word = try XCTUnwrap(model.suggestions.first)
        XCTAssertLessThan(word.count, PhraseHistory.sentenceLength, "a word, at once")
        try await answered(model)
        XCTAssertEqual(model.suggestions.first, "下午三点碰头吧")
        XCTAssertTrue(Set(["见", "开会", word]).isSubset(of: model.suggestions), "\(model.suggestions)")
        XCTAssertEqual(Set(model.suggestions).count, model.suggestions.count)

        // A tap that was on its way still means the word that was there.
        model.choose(suggestion: "下午三点碰头吧")
        XCTAssertEqual(target.text, "我们明天" + word)
    }

    func testTheModelsSentenceTakesItFromACommonPhrase() async throws {
        let model = try makeModel(after: "你到哪了？", answer: #"["我在地铁口等你"]"#)
        let common = PhraseHistory.starters(for: PhraseContext(before: "你到哪了？", returnKey: .send))
        XCTAssertEqual(model.suggestions.first, common.first)
        try await answered(model)
        XCTAssertEqual(model.suggestions.first, "我在地铁口等你")
        XCTAssertEqual(model.suggestions.dropFirst().first, common.first)
        react()
        model.choose(suggestion: "我在地铁口等你")
        XCTAssertEqual(target.text, "你到哪了？我在地铁口等你")
    }

    func testTheUsersOwnSentenceKeepsIt() async throws {
        say("我马上下楼", after: "你到哪了？", times: 1)
        let model = try makeModel(after: "你到哪了？", answer: #"["我在地铁口等你"]"#)
        XCTAssertEqual(model.suggestions.first, "我马上下楼")
        try await answered(model)
        XCTAssertEqual(Array(model.suggestions.prefix(2)), ["我马上下楼", "我在地铁口等你"])
    }

    /// Marks don't make a word into a sentence.
    // MARK: - What is typed already

    func testNothingRepeatsWhatIsTypedAlready() async throws {
        let model = try makeModel(after: "我们明天", answer: #"["我们明天下午三点碰头吧","明天","天气不错啊"]"#)
        try await answered(model)
        XCTAssertTrue(model.suggestions.contains("下午三点碰头吧"), "\(model.suggestions)")
        XCTAssertTrue(model.suggestions.contains("天气不错啊"), "one shared character is no repeat")
        XCTAssertFalse(model.suggestions.contains { $0.hasPrefix("我们") || $0.hasPrefix("明天") }, "\(model.suggestions)")
        react()
        model.choose(suggestion: "下午三点碰头吧")
        XCTAssertEqual(target.text, "我们明天下午三点碰头吧")
    }

    func testOnlyTheRestIsOffered() {
        for (before, text, rest) in [
            ("", "我到楼下了", "我到楼下了"), ("我", "我到楼下了", "到楼下了"), ("好的，我", "我到楼下了", "到楼下了"),
            ("我们明天", "明天天气不错", "天气不错"), ("明天", "天气不错", "天气不错"), ("好的", "好的，那明天见", "，那明天见"),
            ("谢", "谢谢你", "谢你"), ("看", "看", "看"), ("我们", "我们", nil), ("好的", "好的。", nil),
            ("please login", "information", "information"), ("hel", "hello", "lo"),
        ] as [(String, String, String?)] {
            XCTAssertEqual(PhraseSuggester.rest(of: text, after: before), rest, "\(before) + \(text)")
        }
    }

    func testAnAnswerOfWordsTakesNothing() async throws {
        let model = try makeModel(after: "我们明天", answer: #"["见。","去吗？"]"#)
        let word = model.suggestions.first
        try await answered(model)
        XCTAssertEqual(model.suggestions.first, word)
    }

    func testTheModelIsAskedForASentenceFirst() {
        XCTAssertTrue(SuggestionRequest.system.contains("第一项一定要是这样的整句"))
    }

    func testAPrivateFieldGetsNone() async throws {
        say("我到楼下了", times: 5)
        isPrivate = true
        let model = try makeModel(after: "", answer: #"["我在地铁口等你"]"#)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(model.suggestions, [])
    }
}
