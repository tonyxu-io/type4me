import XCTest

/// What the bar offers before anything is typed: the history behind it, the
/// question to the text model, and tapping.
@MainActor
final class SuggestionTests: XCTestCase {
    private final class Field: TypingTarget {
        var text = ""
        var field = TypingField(id: UUID(), returnKey: .send)
        var textBefore: String { text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { text += "\n" }
        func moveCursor(by offset: Int) {}
    }

    /// Stands in for the text model. Nothing here touches the network.
    private actor FakeModel {
        private(set) var asked: [String] = []
        private let answer: @Sendable (_ user: String) async throws -> String
        init(_ answer: @escaping @Sendable (_ user: String) async throws -> String) { self.answer = answer }
        func complete(_ user: String) async throws -> String {
            asked.append(user)
            return try await answer(user)
        }
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("SuggestionTests-\(UUID().uuidString).json")
    /// The field is one whose text may not be sent or remembered.
    private var isSensitive = false
    private var agrees = true

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: file)
    }

    private func makeHistory() -> PhraseHistory {
        PhraseHistory(file: file, now: { [unowned self] in clock })
    }

    private func makeModel(_ fake: FakeModel? = nil) throws -> TypingModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SuggestionTests"))
        defaults.removePersistentDomain(forName: "SuggestionTests")
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: TypingMemory(defaults: defaults), now: { [unowned self] in clock })
        let context: () -> String? = { [unowned self] in isSensitive ? nil : target.text }
        let timing = PhraseSuggester.Timing(pause: .milliseconds(20), timeout: .seconds(5))
        let suggester = PhraseSuggester(history: makeHistory(), context: context, mayAsk: { [unowned self] in agrees }, timing: timing, complete: fake.map { fake in
            { _, user in try await fake.complete(user) }
        })
        model.appeared(enabled: true, usedBefore: false, suggester: suggester)
        return model
    }

    private func use(_ phrase: String, after before: String = "", times: Int, _ history: PhraseHistory, returnKey: ReturnKey = .send, isWhole: Bool = true) {
        for _ in 0..<times { history.record([(phrase, PhraseContext(before: before, returnKey: returnKey), isWhole)]) }
    }

    private func phrases(after before: String, _ history: PhraseHistory) -> [String] {
        history.matches(for: PhraseContext(before: before, returnKey: .send)).map(\.phrase)
    }

    /// What the bar shows besides the phrases anyone might say.
    private func special(_ model: TypingModel) -> [String] {
        let common = ["", "好。"].flatMap { PhraseHistory.starters(for: PhraseContext(before: $0, returnKey: .send)) }
        return model.suggestions.filter { !common.contains($0) }
    }

    private func type(_ letters: String, _ model: TypingModel) {
        for letter in letters { model.tap(.character(String(letter))) }
    }

    /// Past the moment in which a tap still means what the bar showed before.
    private func react() { clock += TypingModel.reactionTime }

    private func wait(_ what: String, until condition: () async -> Bool) async throws {
        for _ in 0..<400 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("never: \(what)")
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(150)) }

    // MARK: - Context

    func testTheContextTellsPlacesApart() {
        func context(_ before: String) -> PhraseContext { PhraseContext(before: before, returnKey: .send) }
        XCTAssertEqual(context("").place, .start)
        XCTAssertEqual(context("  ").place, .start)
        XCTAssertEqual(context("今天很好。").place, .sentence)
        XCTAssertEqual(context("第一行\n").place, .sentence)
        XCTAssertEqual(context("Done. ").place, .middle, "a full stop in Latin text may be anything")
        XCTAssertEqual(context("你好，").place, .clause)
        XCTAssertEqual(context("我们明天").tail, "明天")
        XCTAssertEqual(context("今天很好。").tail, "", "only kept where it matters")
        XCTAssertEqual(context("一共42").tail, "00", "numbers are never kept")
        XCTAssertEqual(context("一共５号").tail, "0号")
    }

    func testTechnicalTextIsRecognised() {
        for text in ["帮我看下这段代码", "有个bug", "跑一下测试再提交", "改 user_name 字段", "看看 main.swift", "合并这个PR吧", "run the tests, then build"] {
            XCTAssertTrue(PhraseContext.looksTechnical(text), text)
        }
        for text in ["", "明天有数学测试", "晚上吃什么", "I had a debugging-free day", "April is nice", "作业记得提交"] {
            XCTAssertFalse(PhraseContext.looksTechnical(text), text)
        }
    }

    // MARK: - History

    func testRankingFollowsUsePlaceAndTime() {
        let history = makeHistory()
        use("在路上", times: 2, history)
        use("晚上见", times: 4, history)
        use("只有一次", times: 1, history)
        use("没问题", after: "好的，", times: 3, history)
        use("吃饭", after: "明天一起", times: 2, history)
        XCTAssertEqual(phrases(after: "", history), ["晚上见", "在路上", "没问题", "只有一次"], "once may be chance")
        XCTAssertEqual(phrases(after: "可以，", history).first, "没问题")
        XCTAssertEqual(phrases(after: "我们一起", history), ["吃饭"], "mid-sentence only what followed the same characters")
        XCTAssertEqual(phrases(after: "我想", history), [])

        clock += 90 * 86_400
        use("在路上", times: 1, history)
        XCTAssertEqual(phrases(after: "", history).first, "在路上", "old habits fade")
    }

    func testTechnicalTextHasItsOwnPhrases() {
        let history = makeHistory()
        use("继续", after: "测试和部署都看一下。", times: 3, history)
        use("晚安", after: "早点睡。", times: 3, history)
        XCTAssertEqual(phrases(after: "这段代码改完了。", history).prefix(1), ["继续"])
        XCTAssertEqual(phrases(after: "今天很好。", history).prefix(1), ["晚安"])
    }

    func testOnlyChinesePhrasesAreKept() throws {
        let history = makeHistory()
        for text in ["我", "123456", "密码abc", "好的 ", "abc", String(repeating: "长", count: PhraseHistory.maxLength + 1)] { use(text, times: 3, history) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(phrases(after: "", history), [])
    }

    func testClearingTheFileForgetsEverything() throws {
        let history = makeHistory()
        use("晚上见", times: 3, history)
        XCTAssertEqual(phrases(after: "", makeHistory()), ["晚上见"], "kept between appearances")
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(phrases(after: "", history), [])
        use("在路上", times: 2, history)
        XCTAssertEqual(phrases(after: "", makeHistory()), ["在路上"], "what was cleared must not be written back")
    }

    func testTheLeastUsedGoFirstWhenFull() {
        let history = makeHistory()
        use("晚上见", times: 3, history)
        let digits = Array("零一二三四五六七八九")
        for number in 0..<(PhraseHistory.maxEntries + 20) {
            let name = String(String(number).map { digits[Int(String($0))!] })
            history.record([("第" + name, PhraseContext(before: "", returnKey: .send), true)])
        }
        XCTAssertEqual(phrases(after: "", history).first, "晚上见")
        let entries = try? JSONDecoder().decode([PhraseHistory.Entry].self, from: Data(contentsOf: file))
        XCTAssertEqual(entries?.count, PhraseHistory.maxEntries)
    }

    // MARK: - The question

    func testTheQuestionHasOnlyTheEndOfTheText() throws {
        let request = try XCTUnwrap(SuggestionRequest(before: String(repeating: "远", count: 50) + "你好\n请"))
        XCTAssertEqual(request.user, "光标前：" + String(repeating: "远", count: 36) + "你好 请")
        for before in ["", " \n", "验证码 12", "转账 500"] { XCTAssertNil(SuggestionRequest(before: before), before) }
    }

    func testOnlyShortPlainTextsAreAccepted() throws {
        let request = try XCTUnwrap(SuggestionRequest(before: "你到了"))
        XCTAssertEqual(request.suggestions(from: #"["吗"," 没有 ","没有","OK，好的"]"#), ["吗", "没有", "OK，好的"])
        XCTAssertEqual(request.suggestions(from: #"["到了","","。","第\n二行","http://a.example","给我13800000000","这一句话实在是太长了就算是整句也放不下的了"]"#), [])
        XCTAssertEqual(request.suggestions(from: #"["还没有，我大概十分钟后到"]"#), ["还没有，我大概十分钟后到"], "a whole sentence")
        XCTAssertEqual(request.suggestions(from: #"["一","二","三","四","五"]"#)?.count, SuggestionRequest.maxSuggestions)
        for reply in ["", "吗", "[1,2]", #"{"a":"吗"}"#, "好的：[\"吗\"]", #"["吗",1]"#] {
            XCTAssertNil(request.suggestions(from: reply), reply)
        }
    }

    // MARK: - In the bar

    func testPhrasesAreOfferedOnAppearingAndGiveWayToTyping() throws {
        use("晚上见", times: 2, makeHistory())
        let model = try makeModel()
        XCTAssertEqual(model.suggestions.first, "晚上见")
        type("ta", model)
        XCTAssertTrue(model.isComposing)
        XCTAssertEqual(model.suggestions, [])
        model.discardComposition()
        XCTAssertEqual(model.suggestions.first, "晚上见")
        model.tap(.language)
        XCTAssertEqual(model.suggestions, [], "Chinese phrases aren't for English")
    }

    func testATapInsertsAndSpaceDoesNot() throws {
        let history = makeHistory()
        use("晚上见", times: 3, history)
        use("在路上", times: 2, history)
        let model = try makeModel()
        react()
        model.tap(.space)
        XCTAssertEqual(target.text, " ")
        react()
        model.choose(suggestion: "在路上")
        XCTAssertEqual(target.text, " 在路上")
        XCTAssertFalse(model.isComposing)
    }

    func testASecondTapRightAfterDoesNotInsertTheNextPhrase() throws {
        let history = makeHistory()
        use("晚上", times: 3, history)
        use("一起", after: "晚上", times: 3, history)
        let model = try makeModel()
        react()
        model.choose(suggestion: "晚上")
        XCTAssertEqual(model.suggestions.first, "一起")
        model.touched(.candidates, isDown: true)
        react()
        model.choose(suggestion: "一起")
        XCTAssertEqual(target.text, "晚上")
        model.touched(.candidates, isDown: true)
        model.choose(suggestion: "一起")
        XCTAssertEqual(target.text, "晚上一起")
    }

    func testTheKeyboardLearnsWhatIsTyped() throws {
        let model = try makeModel()
        for _ in 1...2 {
            type("nihao", model)
            model.tap(.space)
            type("zaima", model)
            let second = try XCTUnwrap(model.candidates.first?.text)
            model.tap(.space)
            XCTAssertEqual(target.text, "你好" + second)
            // The app's own send button empties the field.
            target.text = ""
            model.fieldChanged()
        }
        let whole = "你好" + "在吗"
        XCTAssertTrue(model.suggestions.contains("你好"), "\(model.suggestions)")
        XCTAssertTrue(model.suggestions.contains(whole), "\(model.suggestions)")
    }

    func testWhatIsDeletedAgainIsNotLearned() throws {
        let model = try makeModel()
        for _ in 1...3 {
            type("nihao", model)
            model.tap(.space)
            model.tap(.delete)
            model.tap(.delete)
            react()
            model.tap(.enter)
            target.text = ""
            model.fieldChanged()
        }
        model.willDisappear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testSensitiveFieldsAreNeverRememberedOrSent() async throws {
        use("晚上见", times: 3, makeHistory())
        let stored = try Data(contentsOf: file)
        let fake = FakeModel { _ in #"["好的"]"# }
        isSensitive = true
        target.text = "你好"
        let model = try makeModel(fake)
        XCTAssertEqual(model.suggestions, [])
        type("nihao", model)
        model.tap(.space)
        react()
        model.tap(.enter)
        model.willDisappear()

        isSensitive = false
        target.field = TypingField(id: UUID(), kind: .numeric)
        target.text = "你好"
        let digits = try makeModel(fake)
        XCTAssertEqual(digits.suggestions, [])
        try await settle()
        let asked = await fake.asked
        XCTAssertEqual(asked, [])
        XCTAssertEqual(try Data(contentsOf: file), stored)
    }

    // MARK: - Whole sentences

    func testSentencesComeBeforeWords() throws {
        let history = makeHistory()
        use("我们", times: 9, history, isWhole: false)
        use("我们明天", times: 9, history, isWhole: false)
        use("好的", times: 9, history)
        use("我马上下楼", times: 2, history)
        let model = try makeModel()
        XCTAssertEqual(model.suggestions.first, "我马上下楼", "at once")
        let shown = model.suggestions
        let words = ["我们", "我们明天", "好的"].compactMap(shown.firstIndex)
        let lastSentence = try XCTUnwrap(shown.lastIndex { $0.count > 4 })
        XCTAssertFalse(words.isEmpty)
        XCTAssertTrue(words.allSatisfy { $0 > lastSentence }, "\(shown)")
        react()
        model.choose(suggestion: "我马上下楼")
        XCTAssertEqual(target.text, "我马上下楼")
        XCTAssertFalse(model.suggestions.contains("我马上下楼"), "just said")
    }

    func testAWholeMessageIsLearnedFromItsPieces() throws {
        let model = try makeModel()
        for _ in 1...2 {
            for word in ["women", "mingtian", "kaihui"] { type(word, model); model.tap(.space) }
            XCTAssertEqual(target.text, "我们明天开会")
            target.text = ""
            model.fieldChanged()
        }
        XCTAssertEqual(model.suggestions.first, "我们明天开会")
        target.text = "我们明天"
        model.fieldChanged()
        XCTAssertEqual(model.suggestions.first, "开会", "the rest of it")
        react()
        model.choose(suggestion: "开会")
        XCTAssertEqual(target.text, "我们明天开会")
    }

    /// Suggested sentences have commas in them. Those count like typed ones,
    /// and with what was typed before them.
    func testATappedSentenceIsLearnedWithItsComma() throws {
        let suggester = PhraseSuggester(history: makeHistory(), context: { "" })
        let field = TypingField(id: UUID(), returnKey: .send)
        func say(_ pieces: [String]) {
            var text = ""
            for piece in pieces {
                suggester.inserted(piece, after: text, field: field)
                text += piece
            }
            suggester.endPhrase()
        }
        func sentences() -> [String] { makeHistory().matches(for: PhraseContext(before: "", returnKey: .send)).filter(\.isSentence).map(\.phrase).sorted() }
        say(["好的，我马上到"])
        XCTAssertEqual(sentences(), ["好的，我马上到"])
        say(["我今天", "有点忙，明天再说吧。"])
        XCTAssertEqual(sentences(), ["好的，我马上到", "我今天有点忙，明天再说吧"], "the start isn't a sentence, and the full stop isn't part of it")
        say(["我知道了。", "谢谢你"])
        XCTAssertEqual(sentences(), ["好的，我马上到", "我今天有点忙，明天再说吧", "我知道了", "谢谢你"], "two sentences")
        say(["我打算", "用GitHub提交"])
        XCTAssertEqual(sentences().count, 4, "not over before English")

        // Taken back, it wasn't meant.
        suggester.inserted("算了，不去了", after: "", field: field)
        suggester.deleted()
        suggester.endPhrase()
        XCTAssertEqual(sentences().count, 4)

        target.text = "好的"
        let model = try makeModel()
        XCTAssertEqual(model.suggestions.first, "，我马上到", "the rest of it")
    }

    func testTextBeforeALatinWordIsNoSentence() {
        let suggester = PhraseSuggester(history: makeHistory(), context: { "" })
        let field = TypingField(id: UUID(), returnKey: .send)
        suggester.inserted("我打算用", after: "", field: field)
        suggester.inserted("S", after: "我打算用", field: field)
        suggester.inserted("我知道了", after: "", field: field)
        suggester.inserted("。", after: "我知道了", field: field)
        let matches = makeHistory().matches(for: PhraseContext(before: "", returnKey: .send))
        XCTAssertEqual(matches.filter(\.isSentence).map(\.phrase), ["我知道了"])
    }

    func testTypedSentencesAreOfferedAgain() throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        let typed = makeTyped()
        typed.record("好的，我晚上七点到。装修队下周进场")
        typed.record("好的，我晚上七点到")
        XCTAssertEqual(typed.offers(before: "").map(\.phrase), ["好的，我晚上七点到"], "not what was said once")
        XCTAssertEqual(typed.offers(before: "知道了。好的，").map(\.phrase), ["我晚上七点到"])
        XCTAssertEqual(typed.offers(before: "装修队下").map(\.phrase), ["周进场"], "once is enough when it begins the same way")
        XCTAssertEqual(typed.offers(before: "装").map(\.phrase), [], "one character says too little")
        XCTAssertEqual(typed.offers(before: "好的，我晚上七点到。").map(\.phrase), [], "just said")

        let model = try makeModel()
        func assist() {
            model.assist(ranker: nil, suggester: PhraseSuggester(history: makeHistory(), context: { [unowned self] in isSensitive ? nil : target.text }, typed: typed.offers))
        }
        assist()
        XCTAssertEqual(model.suggestions.first, "好的，我晚上七点到")
        react()
        model.choose(suggestion: "好的，我晚上七点到")
        XCTAssertEqual(target.text, "好的，我晚上七点到")
        isSensitive = true
        target.text = ""
        model.fieldChanged()
        XCTAssertEqual(model.suggestions, [])
    }

    /// The bar slides only for these, and stays where it was scrolled to.
    func testOnlyTheModelsAnswerCountsAsARefresh() async throws {
        let fake = FakeModel { _ in #"["那我们几点出发"]"# }
        target.text = "好。"
        let model = try makeModel(fake)
        let round = model.suggestionRound
        XCTAssertEqual(model.suggestionRefreshes, 0)
        try await wait("answered") { model.suggestions.contains("那我们几点出发") }
        XCTAssertEqual(model.suggestionRefreshes, 1)
        XCTAssertEqual(model.suggestionRound, round)
        model.tap(.character("？"))
        XCTAssertEqual(model.suggestionRefreshes, 1)
        XCTAssertGreaterThan(model.suggestionRound, round)
    }

    // MARK: - With the text model

    func testTheModelAddsToTheUsersOwnPhrases() async throws {
        let history = makeHistory()
        use("晚上见", after: "好。", times: 3, history)
        use("在路上", after: "好。", times: 2, history)
        let fake = FakeModel { _ in #"["几点出发","晚上见"]"# }
        target.text = "好。"
        let model = try makeModel(fake)
        XCTAssertEqual(special(model), ["晚上见", "在路上"], "at once, without waiting")
        let before = model.suggestions
        try await wait("answered") { special(model) == ["晚上见", "在路上", "几点出发"] }

        // Just after the change a tap still means the old place.
        let place = try XCTUnwrap(model.suggestions.firstIndex(of: "几点出发"))
        model.choose(suggestion: "几点出发")
        XCTAssertEqual(target.text, "好。" + before[place])
        let asked = await fake.asked
        XCTAssertEqual(asked, ["光标前：好。"])
    }

    func testWithdrawingConsentStopsQuestionsWhileTheKeyboardIsUp() async throws {
        use("晚上见", after: "好。", times: 3, makeHistory())
        let fake = FakeModel { _ in #"["几点出发"]"# }
        target.text = "好。"
        let model = try makeModel(fake)
        agrees = false
        try await settle()
        let asked = await fake.asked
        XCTAssertEqual(asked, [], "withdrawn during the pause")
        XCTAssertEqual(special(model), ["晚上见"], "the user's own phrases stay on the device")
    }

    func testHelpThatArrivesAfterTheKeyboardIsUp() throws {
        use("晚上见", times: 3, makeHistory())
        let model = try makeModel()
        model.appeared(enabled: true, usedBefore: false)
        XCTAssertEqual(model.suggestions, [])
        func assist() {
            model.assist(ranker: nil, suggester: PhraseSuggester(history: makeHistory(), context: { [unowned self] in target.text }))
        }
        model.touched(.candidates, isDown: true)
        assist()
        XCTAssertEqual(model.suggestions, [], "not under a finger")
        model.touched(.candidates, isDown: false)
        XCTAssertEqual(model.suggestions.first, "晚上见")

        type("ni", model)
        assist()
        XCTAssertEqual(model.reading, "ni", "what was typed meanwhile stays")
        XCTAssertEqual(model.suggestions, [])
    }

    func testNothingMovesUnderAFinger() async throws {
        let fake = FakeModel { _ in #"["几点出发"]"# }
        target.text = "好。"
        let model = try makeModel(fake)
        react()
        model.touched(.candidates, isDown: true)
        try await wait("asked") { await fake.asked.count == 1 }
        try await settle()
        XCTAssertEqual(special(model), [])
        let before = model.suggestions
        model.touched(.candidates, isDown: false)
        XCTAssertEqual(model.suggestions, before, "nor once it is gone")
        model.choose(suggestion: before[0])
        XCTAssertEqual(target.text, "好。" + before[0])
        react()
        target.text = "好。"
        model.fieldChanged()
        try await wait("answered") { special(model) == ["几点出发"] }
        react()
        model.choose(suggestion: "几点出发")
        XCTAssertEqual(target.text, "好。几点出发")
    }

    func testAnAnswerToOlderTextIsDropped() async throws {
        let fake = FakeModel { user in
            // Answers even though it was cancelled, as a late reply would.
            if user.hasSuffix("好。") { try? await Task.detached { try await Task.sleep(for: .milliseconds(60)) }.value }
            return user.hasSuffix("好。") ? #"["旧的"]"# : #"["新的"]"#
        }
        target.text = "好。"
        let model = try makeModel(fake)
        try await wait("asked") { await fake.asked.count == 1 }
        XCTAssertTrue(model.isAskingModel)
        model.tap(.character("？"))
        XCTAssertFalse(model.isAskingModel)
        try await wait("answered") { special(model) == ["新的"] }
        XCTAssertFalse(model.isAskingModel)
        try await settle()
        XCTAssertEqual(special(model), ["新的"])

        target.text = "好。"
        model.fieldChanged()
        type("ta", model)
        try await settle()
        XCTAssertEqual(model.suggestions, [], "typing wins")
        XCTAssertTrue(model.isComposing)
    }

    func testAnEmptyFieldAsksNothing() async throws {
        let fake = FakeModel { _ in #"["好的"]"# }
        _ = try makeModel(fake)
        try await settle()
        let asked = await fake.asked
        XCTAssertEqual(asked, [])
    }

    func testWhyNothingIsSuggestedIsReported() async throws {
        var reported: [TypingAssistanceOutcome] = []
        func open(_ before: String, _ complete: ModelQuestions.Complete?) throws -> TypingModel {
            reported = []
            target.text = before
            let model = try makeModel()
            let timing = PhraseSuggester.Timing(pause: .milliseconds(10), timeout: .seconds(5))
            model.appeared(enabled: true, usedBefore: false, suggester: PhraseSuggester(
                history: makeHistory(), context: { [unowned self] in isSensitive ? nil : target.text },
                timing: timing, report: { reported.append($0) }, complete: complete
            ))
            return model
        }
        let model = try open("好。", nil)
        XCTAssertEqual(reported, [.commonPhrasesOnly])
        model.show(.voice)
        model.show(.typing)
        model.tap(.language)
        XCTAssertEqual(reported, [.commonPhrasesOnly, .onVoicePanel, .commonPhrasesOnly, .notTypingChinese])
        _ = try open("OK", nil)
        XCTAssertEqual(reported, [.noOwnPhrases])
        use("晚上见", times: 2, makeHistory())
        _ = try open("", nil)
        XCTAssertEqual(reported, [.ownPhrasesOnly])

        // Kept: the questions end with the model that asks them.
        let empty = try open("", { _, _ in "[]" })
        try await wait("no text") { reported == [.noText] }
        let nothing = try open("好。", { _, _ in "[]" })
        try await wait("empty") { reported == [.answered, .empty] }
        isSensitive = true
        let hidden = try open("好。", { _, _ in "[]" })
        XCTAssertEqual(reported, [.privateField])
        withExtendedLifetime([empty, nothing, hidden]) {}
    }

    func testATechnicalFieldStaysOneOnceItIsEmpty() throws {
        target.text = "帮我重构这段代码"
        let model = try makeModel()
        model.tap(.enter)
        target.text = ""
        model.fieldChanged()
        XCTAssertEqual(model.suggestions, PhraseHistory.starters(for: PhraseContext(before: "", returnKey: .send, isTechnical: true)))
        target.field.id = UUID()
        model.fieldChanged()
        XCTAssertEqual(model.suggestions, PhraseHistory.starters(for: PhraseContext(before: "", returnKey: .send)))
    }

    func testSomethingIsOfferedBeforeAnyHistory() throws {
        let model = try makeModel()
        XCTAssertEqual(model.suggestions.count, PhraseSuggester.maxShown, "new message")
        XCTAssertFalse(model.suggestions.contains(""))
        for before in ["明天", "谢", "我们一起", "好的，", "吃饭了。"] {
            target.text = before
            model.fieldChanged()
            XCTAssertGreaterThanOrEqual(model.suggestions.count, 3, before)
        }
        target.text = "你明天"
        model.fieldChanged()
        XCTAssertTrue(model.suggestions.contains("会"), "\(model.suggestions)")
        target.text = "真的谢谢。"
        model.fieldChanged()
        XCTAssertFalse(model.suggestions.contains("谢谢"), "just said")

        target.field = TypingField(id: UUID(), returnKey: .search)
        target.text = ""
        model.fieldChanged()
        XCTAssertEqual(model.suggestions, [], "nobody to greet in a search field")
    }

    /// The engine looks up what follows in the memory of its search.
    func testAssociationsDoNotDisturbTheNextWord() throws {
        let composition = PinyinComposition(decoder: try XCTUnwrap(AOSPPinyinDecoder.shared))
        func spell(_ letters: String) -> [String] {
            defer { composition.clear() }
            for letter in letters { composition.append(letter) }
            composition.append("x")
            composition.deleteBackward()
            return composition.candidates.map(\.text)
        }
        let words = ["nihaoma", "hlm", "womenmingtian"]
        let expected = words.map(spell)
        for (word, candidates) in zip(words, expected) {
            XCTAssertFalse(composition.associations(after: "今天").isEmpty)
            XCTAssertEqual(spell(word), candidates, word)
        }
        XCTAssertEqual(composition.associations(after: "ok"), [])
        XCTAssertEqual(composition.associations(after: ""), [])
        composition.append("n")
        XCTAssertEqual(composition.associations(after: "今天"), [], "not while composing")
        composition.clear()
    }

    // MARK: - Personal context

    func testTheModelIsToldTheUsersHabits() throws {
        let phrases = makeHistory()
        use("项目周会", times: 3, phrases)
        use("好了吗", after: "代码。", times: 2, phrases)
        use("只说过一次", times: 1, phrases)
        let picksFile = file.appendingPathExtension("picks")
        defer { try? FileManager.default.removeItem(at: picksFile) }
        let picks = PickHistory(file: picksFile, now: { [unowned self] in clock })
        for _ in 0..<3 { picks.record(Pick(input: "xmzh", syllables: ["x", "m", "z", "h"], phrase: "项目周会")) }
        picks.record(Pick(input: "hlm", syllables: ["h", "l", "m"], phrase: "好了吗"))
        picks.record(Pick(input: "nihao", syllables: ["ni", "hao"], phrase: "你好", isDeliberate: false))

        var mayTell = true
        let habits = PersonalHabits(phrases: phrases, picks: picks) { mayTell }
        func question(_ letters: String, _ syllables: [String]) -> RankingRequest {
            RankingRequest(before: "吃饭", letters: letters, syllables: syllables, candidates: ["黄历", "好了吗"])
        }
        for (letters, syllables) in [("haolema", ["hao", "le", "ma"]), ("hlm", ["h", "l", "m"]), ("hl'm", ["h", "l", "m"]), ("hlm", []), ("chatgpthlm", ["c", "h", "a", "t", "g", "p", "t", "h", "l", "m"])] {
            XCTAssertEqual(habits.context(for: question(letters, syllables)).lines, ["用户常说：项目周会、好了吗", "用户选过：hlm=好了吗、xmzh=项目周会"], "\(letters): what fits the letters first")
        }
        for index in 0..<20 { for _ in 0..<2 { picks.record(Pick(input: "qt\(index)", syllables: ["q", "t"], phrase: "其他")) } }
        XCTAssertEqual(habits.context(for: question("hlm", [])).picks.first, "hlm=好了吗", "however many others there are")
        try FileManager.default.removeItem(at: picksFile)
        for _ in 0..<3 { picks.record(Pick(input: "xmzh", syllables: ["x", "m", "z", "h"], phrase: "项目周会")) }
        picks.record(Pick(input: "hlm", syllables: ["h", "l", "m"], phrase: "好了吗"))
        XCTAssertEqual(habits.context().picks, ["xmzh=项目周会", "hlm=好了吗"])
        var request = question("hlm", ["h", "l", "m"])
        let bare = request.user
        request.personal = habits.context(for: request)
        XCTAssertTrue(request.user.hasSuffix(bare) && request.user.contains("hlm=好了吗"))
        mayTell = false
        XCTAssertTrue(habits.context(for: request).isEmpty, "sensitive, or Field Context is off")
    }

    func testHabitsAreEnoughToAskForANewMessage() async throws {
        let habits = PersonalContext(phrases: ["项目周会"])
        XCTAssertNil(SuggestionRequest(before: ""))
        XCTAssertNil(SuggestionRequest(before: "尾号 1234", personal: habits), "digits are being typed")
        XCTAssertEqual(SuggestionRequest(before: "", personal: habits)?.user, "用户常说：项目周会\n光标前：")
    }

    // MARK: - Typed text

    private var typedFile: URL { file.appendingPathExtension("typed") }
    private func makeTyped() -> TypedTextHistory { TypedTextHistory(file: typedFile, now: { [unowned self] in clock }) }

    /// Gives the model a recorder, as Smart Ranking does.
    private func keepTyped(_ model: TypingModel) {
        model.assist(ranker: nil, suggester: nil, typed: TypedTextRecorder(history: makeTyped(), mayKeep: { [unowned self] in !isSensitive }, isSensitive: { _ in false }))
    }

    func testRecentTextFadesAndIsCapped() throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        let typed = makeTyped()
        typed.record("上周去了杭州出差")
        clock += 8 * 86_400
        typed.record("下午评审新版设计稿。记得带上合同！好的\n周五交季度总结")
        XCTAssertEqual(typed.recent(before: ""), ["周五交季度总结", "记得带上合同", "下午评审新版设计稿", "上周去了杭州出差"].sorted { a, b in
            (a == "上周去了杭州出差" ? 1 : 0, a) < (b == "上周去了杭州出差" ? 1 : 0, b)
        }, "whole sentences, short ones left out, older ones last")
        XCTAssertFalse(typed.recent(before: "记得带上合同！").contains("记得带上合同"), "still on screen")
        XCTAssertEqual(makeTyped().recent(before: "").count, 4, "another session, another app")

        for text in ["订单号是 20481024 请查收", "写信到 a@example.com 吧", "看这个 https://example.com 页面", "电话一三八 138 0000 0000"] { typed.record(text) }
        XCTAssertEqual(typed.recent(before: "").count, 4, "numbers, addresses and links are not kept")

        clock += 23 * 86_400
        XCTAssertEqual(typed.recent(before: "").count, 3, "30 days at most")
        for index in 0..<12 { typed.record(String(repeating: "很长的一句话", count: 7) + String(UnicodeScalar(0x4E00 + index)!)) }
        XCTAssertLessThanOrEqual(typed.recent(before: "").joined().count, TypedTextHistory.maxRecentLength)
        for index in 0..<300 { typed.record("同样的开头" + String(UnicodeScalar(0x4E00 + index)!)) }
        let kept = try JSONDecoder().decode([TypedTextHistory.Entry].self, from: Data(contentsOf: typedFile))
        XCTAssertEqual(kept.count, TypedTextHistory.maxEntries)
        try FileManager.default.removeItem(at: typedFile)
        XCTAssertEqual(typed.recent(before: ""), [], "cleared by the app")
    }

    func testOnlyWhatStaysInTheFieldIsKept() throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        let model = try makeModel()
        keepTyped(model)
        type("women", model); model.tap(.space)
        type("mingtian", model); model.tap(.space)
        XCTAssertEqual(makeTyped().recent(before: ""), [], "not before it is finished")
        type("chuqu", model); model.tap(.space)
        model.tap(.delete); model.tap(.delete)
        type("kaihui", model); model.tap(.space)
        XCTAssertEqual(target.text, "我们明天开会")
        clock += TypingModel.returnPause
        model.tap(.enter)
        XCTAssertEqual(makeTyped().recent(before: ""), ["我们明天开会"], "without what was deleted")

        // The app sent it and emptied the field.
        target.text = ""
        type("zhoumo", model); model.tap(.space)
        type("jiaban", model); model.tap(.space)
        target.text = ""
        model.fieldChanged()
        XCTAssertEqual(Set(makeTyped().recent(before: "")), ["我们明天开会", "周末加班"])

        isSensitive = true
        type("yinhang", model); model.tap(.space)
        type("mima", model); model.tap(.space)
        model.willDisappear()
        XCTAssertEqual(makeTyped().recent(before: "").count, 2, "nothing from a private field")
        let recorder = TypedTextRecorder(history: makeTyped(), mayKeep: { true }, isSensitive: { $0.contains("密钥") })
        recorder.type("服务器的密钥是这个", after: "")
        recorder.finish()
        XCTAssertEqual(makeTyped().recent(before: "").count, 2, "or that looks like a secret")
    }

    /// End to end: what was typed in one app helps the question in another.
    func testRecentTextGoesWithTheQuestions() async throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        let typed = makeTyped()
        typed.record("装修队下周进场")
        let habits = PersonalHabits(recent: typed) { [unowned self] in !isSensitive }
        let fake = FakeModel { _ in "[]" }
        let model = try makeModel()
        target.text = "你家装修还要"
        let timing = CandidateRanker.Timing(pause: .zero, fullPause: .zero)
        let ranker = CandidateRanker(context: { [unowned self] in target.text }, personal: { habits.context(for: $0, before: $1) }, timing: timing) { _, user in try await fake.complete(user) }
        let suggester = PhraseSuggester(history: makeHistory(), context: { [unowned self] in target.text }, personal: { habits.context(before: $0) }, timing: .init(pause: .zero)) { _, user in try await fake.complete(user) }
        model.assist(ranker: ranker, suggester: suggester)
        try await wait("suggestions asked") { await fake.asked.last == "用户最近打过：装修队下周进场\n光标前：你家装修还要" }
        type("duojiuhao", model)
        try await wait("ranking asked") { await fake.asked.last?.hasPrefix("用户最近打过：装修队下周进场\n光标前：你家装修还要\n原始字母：duojiuhao\n切分参考：duo jiu hao\n") == true }
        isSensitive = true
        model.tap(.delete)
        try await wait("asked again") { await fake.asked.last?.hasPrefix("光标前：") == true }
    }

    // MARK: - Turned off meanwhile

    private var usesTyped = true

    /// Everything goes by one sentence typed often, 周末一起爬山, which stays in
    /// its file. `answer` is given while the model is being asked.
    private func makeTypedModel(ranks: Bool = false, _ answer: (@MainActor @Sendable () -> String)?) throws -> TypingModel {
        let typed = TypedTextHistory(file: typedFile, mayUse: { [unowned self] in usesTyped }, now: { [unowned self] in clock })
        for _ in 1...2 { typed.record("周末一起爬山") }
        let habits = PersonalHabits(recent: typed) { true }
        let complete: ModelQuestions.Complete? = answer.map { answer in
            { @Sendable _, user in
                XCTAssertTrue(user.hasPrefix("用户最近打过：周末一起爬山\n"), user)
                return await answer()
            }
        }
        let suggester = PhraseSuggester(history: makeHistory(), context: { [unowned self] in target.text }, personal: { habits.context(before: $0) }, typed: { typed.offers(before: $0) }, timing: .init(pause: .zero), complete: ranks ? nil : complete)
        let ranker = ranks ? complete.map { CandidateRanker(context: { [unowned self] in target.text }, personal: { habits.context(for: $0, before: $1) }, timing: .init(pause: .zero, fullPause: .zero), complete: $0) } : nil
        let model = try makeModel()
        model.assist(ranker: ranker, suggester: suggester)
        return model
    }

    /// Off while the model is asked: what was looked up before isn't shown
    /// again, and what the model made of it isn't either.
    func testAnAnswerDoesNotBringBackSentencesTurnedOffMeanwhile() async throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        for (reply, turnsOff) in [(#"["看电影"]"#, false), (#"["看电影"]"#, true), ("no list", true)] {
            usesTyped = true
            var answers = 0
            let model = try makeTypedModel { [unowned self] in
                answers += 1
                usesTyped = !turnsOff
                return reply
            }
            XCTAssertEqual(model.suggestions.first, "周末一起爬山")
            try await wait("answered") { answers == 1 && !model.isAskingModel }
            XCTAssertEqual(model.suggestions.contains("周末一起爬山"), !turnsOff, reply)
            XCTAssertEqual(model.suggestions.contains("看电影"), !turnsOff, reply)
            guard turnsOff else { continue }
            // For a moment a tap still means the bar before.
            model.choose(suggestion: try XCTUnwrap(model.suggestions.first))
            XCTAssertEqual(target.text, "")
        }
    }

    func testAnAnswerHeldBackByATouchIsCheckedWhenItShows() async throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        var answers = 0
        let model = try makeTypedModel {
            answers += 1
            return #"["看电影"]"#
        }
        model.touched(.keys, isDown: true)
        try await wait("answered") { answers == 1 && !model.isAskingModel }
        XCTAssertFalse(model.suggestions.contains("看电影"), "held back")
        usesTyped = false
        model.touched(.keys, isDown: false)
        XCTAssertFalse(model.suggestions.isEmpty)
        XCTAssertTrue(Set(model.suggestions).isDisjoint(with: ["周末一起爬山", "看电影"]))
    }

    func testASentenceTurnedOffWhileItShowsDoesNotGoIn() throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        var model = try makeTypedModel(nil)
        react()
        let common = try XCTUnwrap(model.suggestions.last)
        XCTAssertNotEqual(common, "周末一起爬山")
        usesTyped = false
        model.choose(suggestion: "周末一起爬山")
        XCTAssertEqual(target.text, "")
        XCTAssertFalse(model.suggestions.contains("周末一起爬山"))

        usesTyped = true
        model = try makeTypedModel(nil)
        react()
        usesTyped = false
        model.choose(suggestion: common)
        XCTAssertEqual(target.text, common, "anyone might say it")
    }

    func testAnOrderMadeFromSentencesTurnedOffMeanwhileIsNotUsed() async throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        for turnsOff in [false, true] {
            usesTyped = true
            var answers = 0
            let model = try makeTypedModel(ranks: true) { [unowned self] in
                answers += 1
                usesTyped = !turnsOff
                return #"{"text":"多酒好","order":[]}"#
            }
            type("duojiuhao", model)
            let local = model.candidates.map(\.text)
            XCTAssertFalse(local.contains("多酒好"))
            try await wait("answered") { answers == 1 && !model.isAskingModel }
            if turnsOff { XCTAssertEqual(model.candidates.map(\.text), local) } else { XCTAssertEqual(model.candidates.first?.text, "多酒好") }
        }
    }

    private enum Change: CaseIterable { case none, turnedOff, clearedAndTypedAgain }

    private func make(_ change: Change) throws {
        switch change {
        case .none: break
        case .turnedOff: usesTyped = false
        case .clearedAndTypedAgain:
            try SharedContainer.clearTypedText(typedFile)
            for _ in 1...2 { makeTyped().record("周末一起爬山") }
        }
    }

    /// The answer is there before the change, and waits for a key to be let go
    /// or for the list of all candidates to close.
    func testAnOrderHeldBackIsCheckedWhenItIsUsed() async throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        for browses in [false, true] {
            for change in Change.allCases {
                let label = "\(change), \(browses ? "browsing" : "key held")"
                usesTyped = true
                try? FileManager.default.removeItem(at: typedFile)
                var answers = 0
                let model = try makeTypedModel(ranks: true) {
                    answers += 1
                    return #"{"text":"多酒好","order":[]}"#
                }
                type("duojiuhao", model)
                let local = model.candidates.map(\.text)
                if browses { model.toggleAllCandidates() } else { model.touched(.keys, isDown: true) }
                try await wait("answered") { answers == 1 && !model.isAskingModel }
                XCTAssertEqual(model.candidates.map(\.text), local, "held back: \(label)")
                try make(change)
                if browses { model.toggleAllCandidates() } else { model.touched(.keys, isDown: false) }
                if change == .none {
                    XCTAssertEqual(model.candidates.first?.text, "多酒好", label)
                } else {
                    XCTAssertEqual(model.candidates.map(\.text), local, label)
                }
            }
        }
    }

    /// The same sentence is there again, but the answer is from the cleared one.
    func testAnAnswerFromClearedSentencesIsNotUsedOnceThereAreNewOnes() async throws {
        defer { try? FileManager.default.removeItem(at: typedFile) }
        for ranks in [false, true] {
            try? FileManager.default.removeItem(at: typedFile)
            var answers = 0
            let model = try makeTypedModel(ranks: ranks) { [unowned self] in
                answers += 1
                do { try make(.clearedAndTypedAgain) } catch { XCTFail("\(error)") }
                return ranks ? #"{"text":"多酒好","order":[]}"# : #"["看电影"]"#
            }
            if ranks { type("duojiuhao", model) }
            try await wait("answered") { answers == 1 && !model.isAskingModel }
            if ranks {
                XCTAssertFalse(model.candidates.contains { $0.text == "多酒好" })
            } else {
                XCTAssertFalse(model.suggestions.contains("看电影"))
                XCTAssertEqual(model.suggestions.first, "周末一起爬山", "typed since")
            }
        }
    }

    // MARK: - Steady and quick

    func testTheUsersOwnSentenceStaysFirstWhenTheModelAnswers() async throws {
        use("项目周会", after: "好。", times: 2, makeHistory())
        target.text = "好。"
        let model = try makeModel(FakeModel { _ in #"["看电影","去爬山"]"# })
        XCTAssertEqual(model.suggestions.first, "项目周会", "at once")
        try await wait("answered") { model.suggestions.contains("看电影") }
        XCTAssertEqual(Array(model.suggestions[...2]), ["项目周会", "看电影", "去爬山"])
        XCTAssertEqual(Set(model.suggestions).count, model.suggestions.count)
    }

    /// Before, every keyboard asked again and waited 300 ms and the service.
    func testKnownSuggestionsAreThereAtOnce() async throws {
        let fake = FakeModel { _ in #"["看电影"]"# }
        let cache = PhraseSuggester.makeCache()
        func suggester() -> PhraseSuggester {
            PhraseSuggester(history: makeHistory(), context: { [unowned self] in isSensitive ? nil : target.text }, mayAsk: { [unowned self] in agrees }, timing: .init(pause: .milliseconds(20)), cache: cache) { _, user in try await fake.complete(user) }
        }
        target.text = "我们明天"
        let model = try makeModel()
        model.assist(ranker: nil, suggester: suggester())
        try await wait("answered") { model.suggestions.contains("看电影") }
        model.willDisappear()
        model.appeared(enabled: true, usedBefore: false, suggester: suggester())
        XCTAssertTrue(model.suggestions.contains("看电影"), "in the same moment")
        try await settle()
        let asked = await fake.asked
        XCTAssertEqual(asked.count, 1)
        agrees = false
        model.appeared(enabled: true, usedBefore: false, suggester: suggester())
        XCTAssertFalse(model.suggestions.contains("看电影"), "not without the agreement")
    }

    func testAfterDeletingTheModelIsAskedLater() async throws {
        let fake = FakeModel { _ in "[]" }
        target.text = "我们明天见"
        let model = try makeModel()
        model.assist(ranker: nil, suggester: PhraseSuggester(history: makeHistory(), context: { [unowned self] in target.text }, timing: .init(pause: .milliseconds(1), deletePause: .milliseconds(150))) { _, user in try await fake.complete(user) })
        try await wait("asked at once") { await fake.asked.count == 1 }
        for _ in 0..<3 { model.tap(.delete) }
        try await Task.sleep(for: .milliseconds(50))
        let early = await fake.asked
        XCTAssertEqual(early.count, 1)
        try await wait("asked once") { await fake.asked == ["光标前：我们明天见", "光标前：我们"] }
    }

    func testTheOldestAnswersMakeRoom() {
        let cache = AnswerCache<Int, String>(limit: 2)
        cache[1] = "a"; cache[2] = "b"
        XCTAssertEqual(cache[1], "a")
        cache[3] = "c"
        XCTAssertNil(cache[2])
        XCTAssertEqual(cache[1], "a")
        XCTAssertEqual(cache[3], "c")
    }
}
