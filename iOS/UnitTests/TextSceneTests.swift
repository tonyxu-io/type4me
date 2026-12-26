import XCTest

/// Acceptance: what kind of talk it is comes from the text before the cursor
/// and nothing else, and what is offered fits it.
@MainActor
final class TextSceneTests: XCTestCase {
    private final class Field: TypingTarget {
        var text = ""
        var field = TypingField(id: UUID(), returnKey: .send)
        var textBefore: String { text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { text = "" }
        func moveCursor(by offset: Int) {}
    }

    private let target = Field()
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("TextSceneTests-\(UUID().uuidString).json")
    private lazy var history = PhraseHistory(file: file)

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: file) }

    private func makeModel(after before: String, complete: ModelQuestions.Complete? = nil) throws -> TypingModel {
        target.text = before
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TextSceneTests"))
        defaults.removePersistentDomain(forName: "TextSceneTests")
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: TypingMemory(defaults: defaults))
        model.appeared(enabled: true, usedBefore: false, suggester: PhraseSuggester(
            history: history, context: { [unowned self] in target.text }, timing: .init(pause: .milliseconds(10)), complete: complete
        ))
        return model
    }

    // MARK: - Inferring

    func testTheTextTellsTheScene() {
        let scenes: [(TextScene?, [String])] = [
            (.technical, ["这段代码改完了。", "修了一个 bug，", "哈哈，又报错了，"]),
            (.formal, ["尊敬的王总，", "附件是合同，请查收。", "贵公司的方案已收到，", "Dear Ms. Li, "]),
            (.casual, ["哈哈，", "你干啥呢？", "明天见～", "到家啦😄", "LOL，"]),
        ]
        for (scene, texts) in scenes {
            for text in texts { XCTAssertEqual(TextScene.infer(from: text), scene, text) }
        }
    }

    func testNothingIsGuessedWithoutAClearSign() {
        for text in ["", "我们明天", "好的。", "附件发你了哈哈，", "打开 ~/Downloads，", "Deary me, ", "3 点 12 分，", "哈哈" + String(repeating: "远", count: 200)] {
            XCTAssertNil(TextScene.infer(from: text), text)
        }
    }

    // MARK: - What it changes

    func testEachSceneHasItsOwnSentencesFirst() throws {
        let formal = try makeModel(after: "附件是合同，请查收。").suggestions
        XCTAssertEqual(formal.first, "如有疑问请随时与我联系")
        let casual = try makeModel(after: "哈哈，").suggestions
        XCTAssertEqual(casual.first, "你在干嘛呀")
        let technical = try makeModel(after: "这段代码改完了。").suggestions
        XCTAssertEqual(technical.first, "好了吗")
        let plain = try makeModel(after: "我到了。").suggestions
        XCTAssertEqual(plain.first, "你觉得怎么样")
        for list in [formal, casual, technical, plain] {
            XCTAssertGreaterThanOrEqual(list.first?.count ?? 0, PhraseHistory.sentenceLength)
        }
    }

    /// The same text in another field, with other traits, is the same scene.
    func testNothingButTheTextCounts() throws {
        var fields = [TypingField(id: UUID(), returnKey: .send), TypingField(id: nil, returnKey: .standard)]
        fields.append(TypingField(id: UUID(), capitalization: .words, returnKey: .done, returnNeedsText: true, correctsWords: false))
        for before in ["附件是合同，请查收。", "哈哈，", "我到了。"] {
            let lists = try fields.map { field in
                target.field = field
                return try makeModel(after: before).suggestions
            }
            XCTAssertEqual(Set(lists).count, 1, before)
        }
    }

    /// One field, where the talk was about code before.
    func testTheTextNowBeatsWhatWasTalkedAboutBefore() throws {
        let model = try makeModel(after: "这段代码改完了。")
        XCTAssertEqual(model.suggestions.first, "好了吗")
        target.text = "尊敬的王总，"
        model.fieldChanged()
        XCTAssertEqual(model.suggestions.first, "如有疑问请随时与我联系")
        target.text = ""
        model.fieldChanged()
        XCTAssertEqual(model.suggestions.first, "好了吗", "nothing to go by, as before")
    }

    func testTheUsersOwnWordsStayWhereTheyFit() throws {
        for phrase in ["哈哈，我知道了", "我明天给您答复"] {
            for before in ["附件是合同，请查收。", "哈哈。", "我到了。"] {
                for _ in 1...3 { history.record([(phrase, PhraseContext(before: before, returnKey: .send), true)]) }
            }
        }
        let formal = try makeModel(after: "附件是合同，请查收。").suggestions
        XCTAssertEqual(formal.first, "我明天给您答复")
        XCTAssertFalse(formal.contains("哈哈，我知道了"))
        XCTAssertTrue(try makeModel(after: "哈哈。").suggestions.contains("哈哈，我知道了"))
        XCTAssertTrue(try makeModel(after: "我到了。").suggestions.contains("哈哈，我知道了"))
    }

    /// The text model reads the same text and judges for itself.
    func testTheQuestionCarriesNothingMore() async throws {
        var asked: [String] = []
        let model = try makeModel(after: "附件是合同，请查收。") { _, user in
            await MainActor.run { asked.append(user) }
            return #"["有问题请您随时联系我"]"#
        }
        for _ in 0..<400 where model.suggestionRefreshes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(asked, ["光标前：附件是合同，请查收。"])
        XCTAssertEqual(model.suggestions.first, "有问题请您随时联系我")
        XCTAssertTrue(SuggestionRequest.system.contains("只凭光标前的文字判断这是什么场合"))
    }
}
