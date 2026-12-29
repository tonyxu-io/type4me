import XCTest

/// Holding a word on the bar: undoing, forgetting and blocking it.
@MainActor
final class LearningControlTests: XCTestCase {
    private final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var textBefore = ""
        func insert(_ text: String) { textBefore += text }
        func deleteBackward() { _ = textBefore.popLast() }
        func returnKey() { textBefore += "\n" }
        func moveCursor(by offset: Int) {}
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 0)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LearningControlTests-\(UUID().uuidString)")

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private var picks: PickHistory { PickHistory(file: folder.appendingPathComponent("picks"), now: { [unowned self] in clock }) }
    private var corrections: CorrectionHistory { CorrectionHistory(file: folder.appendingPathComponent("corrections"), now: { [unowned self] in clock }) }
    private var phrases: PhraseHistory { PhraseHistory(file: folder.appendingPathComponent("phrases"), forgotten: folder.appendingPathComponent("forgotten"), now: { [unowned self] in clock }) }
    private var blocked: BlockedWords { BlockedWords(file: folder.appendingPathComponent("blocked"), now: { [unowned self] in clock }) }

    private func makeModel(_ language: InputLanguage = .chinese, reply: String? = nil) throws -> TypingModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LearningControlTests"))
        defaults.removePersistentDomain(forName: "LearningControlTests")
        let memory = TypingMemory(defaults: defaults)
        memory.language = language
        target.field.capitalization = .none
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false)
        let (picks, corrections, phrases) = (picks, corrections, phrases)
        let ranker = reply.map { reply in
            CandidateRanker(context: { "" }, timing: .init(pause: .milliseconds(5), fullPause: .milliseconds(5))) { _, _ in reply }
        }
        model.assist(
            ranker: ranker,
            suggester: PhraseSuggester(history: phrases, context: { "" }),
            picks: PickLearner(history: picks),
            corrections: CorrectionLearner(history: corrections, isWord: { ["form", "from"].contains($0) }),
            control: LearningControl(blocked: blocked, picks: picks, corrections: corrections, phrases: phrases)
        )
        return model
    }

    private func type(_ letters: String, _ model: TypingModel) {
        for letter in letters {
            clock += 1
            model.tap(.character(String(letter)))
        }
        clock += 1
    }

    private func candidate(_ text: String, _ model: TypingModel) throws -> PinyinComposition.Candidate {
        while !model.candidates.contains(where: { $0.text == text }) {
            let known = model.candidates.count
            model.loadMoreCandidates()
            guard model.candidates.count > known else { break }
        }
        return try XCTUnwrap(model.candidates.first { $0.text == text }, text)
    }

    /// Picks `text` and goes on, so that it is learned.
    private func pick(_ text: String, for letters: String, _ model: TypingModel) throws {
        type(letters, model)
        model.choose(try candidate(text, model))
        clock += 1
        model.tap(.character("，"))
    }

    private func texts(_ model: TypingModel) -> [String] {
        while true {
            let known = model.candidates.count
            model.loadMoreCandidates()
            if model.candidates.count == known { return model.candidates.map(\.text) }
        }
    }

    private func actions(_ model: TypingModel) -> [LearningAction] {
        guard case let .choosing(actions) = model.learning?.step else { return [] }
        return actions
    }

    // MARK: - Pinyin

    func testUndoTakesBackOnlyTheLastPick() throws {
        let model = try makeModel()
        type("shiji", model)
        let usual = try XCTUnwrap(model.candidates.first?.text)
        model.discardComposition()
        let other = usual == "实际" ? "世纪" : "实际"
        try pick(other, for: "shiji", model)
        try pick(other, for: "shiji", model)
        XCTAssertEqual(picks.entries(for: other).map(\.count), [2])

        type("shiji", model)
        XCTAssertEqual(model.candidates.first?.text, other)
        XCTAssertTrue(model.longPressed(model.candidates[0]))
        XCTAssertEqual(actions(model), [.undo(phrase: other), .forget, .block])
        model.perform(.undo(phrase: other))
        XCTAssertEqual(model.learning, LearningPrompt(phrase: other, step: .done(.undo(phrase: other))))
        XCTAssertEqual(picks.entries(for: other).map(\.count), [1])
    }

    func testAWrongPickIsOfferedForUndoAtAnotherWord() throws {
        let model = try makeModel()
        type("shiji", model)
        let usual = try XCTUnwrap(model.candidates.first?.text)
        model.discardComposition()
        let wrong = usual == "实际" ? "世纪" : "实际"
        try pick(wrong, for: "shiji", model)
        type("shiji", model)
        model.longPressed(try candidate(usual, model))
        XCTAssertEqual(actions(model), [.undo(phrase: wrong), .block])
        model.perform(.undo(phrase: wrong))
        XCTAssertEqual(picks.entries(for: wrong), [])
        XCTAssertEqual(model.candidates.first?.text, usual, "at once, not at the next key")
    }

    func testForgettingRemovesEveryRecordAndCanBeTakenBack() throws {
        picks.record(Pick(input: "nihao", syllables: ["ni", "hao"], phrase: "拟好"))
        picks.record(Pick(input: "nh", syllables: ["n", "h"], phrase: "拟好"))
        corrections.record(pinyin: ["ni", "hao"], right: "拟好")
        let model = try makeModel()
        type("nihao", model)
        XCTAssertEqual(model.candidates.first?.text, "拟好")
        model.longPressed(model.candidates[0])
        model.perform(.forget)
        XCTAssertEqual(model.candidates.first?.text, "你好")
        XCTAssertEqual(picks.entries(for: "拟好"), [])
        XCTAssertEqual(corrections.entries, [])

        model.revertLearning()
        XCTAssertNil(model.learning)
        XCTAssertEqual(model.candidates.first?.text, "拟好")
        XCTAssertEqual(picks.entries(for: "拟好").count, 2)
        XCTAssertEqual(corrections.entries.count, 1)
    }

    func testABlockedWordIsGoneUntilItIsUnblocked() throws {
        let model = try makeModel()
        type("nihao", model)
        model.longPressed(model.candidates[0])
        model.perform(.block)
        XCTAssertFalse(texts(model).contains("你好"))
        XCTAssertEqual(model.candidates.first?.text.count, 2, "space still takes something for all of it")
        model.revertLearning()
        XCTAssertEqual(model.candidates.first?.text, "你好")

        XCTAssertTrue(blocked.block("你好"))
        model.discardComposition()
        type("nihao", model)
        XCTAssertFalse(texts(model).contains("你好"), "blocked in the app meanwhile")
        // One character after the other it can still be written, and isn't learned.
        model.choose(try candidate("你", model))
        model.choose(try candidate("好", model))
        model.tap(.character("，"))
        XCTAssertEqual(target.textBefore, "你好，")
        XCTAssertEqual(picks.entries(for: "你好"), [])
    }

    func testBlockingAndRestoringARareCharacterKeepsTheStrokeFilter() throws {
        let model = try makeModel()
        type("yu", model)
        model.toggleAllCandidates()
        model.showSingles(true)
        model.toggle(.leftFalling)
        let rare = try XCTUnwrap(model.listed.first { $0.text == "與" })
        XCTAssertFalse(model.candidates.contains(rare))
        XCTAssertTrue(model.longPressed(listed: rare))
        model.perform(.block)
        XCTAssertEqual(model.filter.stroke, .leftFalling)
        XCTAssertFalse(model.listed.contains(rare))
        model.revertLearning()
        XCTAssertEqual(model.filter.stroke, .leftFalling)
        XCTAssertTrue(model.listed.contains(rare))
        model.choose(listed: rare)
        XCTAssertEqual(target.textBefore, "", "the long press is not a tap")
    }

    func testTheModelCannotBringABlockedWordBack() async throws {
        XCTAssertTrue(blocked.block("你号码"))
        let model = try makeModel(reply: #"{"text": "你号码", "order": [1]}"#)
        type("nihaoma", model)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(texts(model).contains("你号码"))
    }

    func testThereIsAlwaysSomethingToTake() throws {
        let model = try makeModel()
        for _ in 0..<12 {
            type("nihao", model)
            let first = try XCTUnwrap(model.candidates.first)
            guard first.id != PinyinComposition.Candidate.rawID else { break }
            XCTAssertTrue(blocked.block(first.text))
            model.discardComposition()
        }
        type("nihao", model)
        XCTAssertTrue(model.isComposing)
        XCTAssertTrue(blocked.phrases.isDisjoint(with: texts(model)))
    }

    // MARK: - The bar

    func testLiftingTheFingerIsNoTap() throws {
        let model = try makeModel()
        type("nihao", model)
        let first = model.candidates[0]
        model.touched(.candidates, isDown: true)
        model.longPressed(first)
        model.touched(.candidates, isDown: false)
        model.choose(first)
        XCTAssertEqual(target.textBefore, "")
        model.closeLearning()
        model.touched(.candidates, isDown: true)
        model.touched(.candidates, isDown: false)
        model.choose(first)
        XCTAssertEqual(target.textBefore, "你好")
    }

    func testAKeyGoesOnTyping() throws {
        let model = try makeModel()
        type("niha", model)
        model.longPressed(model.candidates[0])
        XCTAssertNotNil(model.learning)
        type("o", model)
        XCTAssertNil(model.learning)
        XCTAssertEqual(model.candidates.first?.text, "你好")
    }

    func testASuggestionCanBeBlocked() throws {
        let model = try makeModel()
        let first = try XCTUnwrap(model.suggestions.first)
        XCTAssertTrue(model.longPressed(suggestion: first))
        model.perform(.block)
        XCTAssertFalse(model.suggestions.contains(first))
        XCTAssertEqual(model.learning?.step, .done(.block))
        model.revertLearning()
        XCTAssertEqual(model.suggestions.first, first)
    }

    func testAForgottenPhraseIsNoLongerRecommendedByDefault() throws {
        let start = PhraseContext(before: "", returnKey: .standard)
        phrases.record([("你好", start, true)])
        let model = try makeModel()
        XCTAssertTrue(model.longPressed(suggestion: "你好"))
        model.perform(.forget)
        XCTAssertFalse(model.suggestions.contains("你好"), "it is one of the common phrases too")
        XCTAssertTrue(model.suggestions.contains("好的"))
        model.revertLearning()
        XCTAssertTrue(model.suggestions.contains("你好"))
        XCTAssertEqual(phrases.entries(for: "你好").count, 1)

        model.longPressed(suggestion: "你好")
        model.perform(.forget)
        let later = try makeModel()
        XCTAssertFalse(later.suggestions.contains("你好"), "nor when the keyboard comes up again")
        type("nihao", later)
        XCTAssertTrue(texts(later).contains("你好"), "still a candidate")
        later.discardComposition()

        phrases.record([("你好", start, true)])
        XCTAssertTrue(try makeModel().suggestions.contains("你好"), "typed again")
        XCTAssertEqual(phrases.forgotten, [])
    }

    func testForgettingCoversEveryDefaultRecommendation() {
        let history = phrases
        let suggester = PhraseSuggester(history: history, context: { "" })
        func offered(_ before: String, _ associations: [String] = []) -> [String] {
            suggester.suggestions(before: before, field: TypingField(), associations: associations) { _ in }
        }
        for (before, associations) in [("", []), ("我到了。", []), ("哈哈，", []), ("尊敬的客户，", []), ("代码改完了。", []), ("明天", ["会", "早上"]), ("好的，", [])] {
            for phrase in offered(before, associations) {
                XCTAssertTrue(history.forget(phrase))
                XCTAssertFalse(offered(before, associations).contains(phrase), "\(phrase) after \(before)")
            }
        }
    }

    func testUnblockingBringsADefaultRecommendationBack() throws {
        let model = try makeModel()
        model.longPressed(suggestion: "你好")
        model.perform(.block)
        XCTAssertTrue(blocked.unblock(["你好"]))
        XCTAssertTrue(try makeModel().suggestions.contains("你好"))
    }

    func testWithoutAccessThereIsNothingToDecide() throws {
        let model = try makeModel()
        model.assist(ranker: nil, suggester: nil)
        type("nihao", model)
        XCTAssertFalse(model.longPressed(model.candidates[0]))
        XCTAssertNil(model.learning)
    }

    func testWhatIsNotSavedIsNotClaimed() throws {
        let model = try makeModel()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("blocked"), withIntermediateDirectories: true)
        type("nihao", model)
        model.longPressed(model.candidates[0])
        model.perform(.block)
        XCTAssertEqual(model.learning?.step, .failed)
        XCTAssertEqual(model.candidates.first?.text, "你好")
    }

    // MARK: - English

    func testTheUsersEnglishCorrection() throws {
        for _ in 0..<2 { corrections.record(word: "teh", right: "the") }
        let model = try makeModel(.english)
        type("teh", model)
        XCTAssertEqual(model.candidates.map(\.text), ["the", "teh"])
        XCTAssertFalse(model.longPressed(model.candidates[1]), "the letters as typed stay")
        model.longPressed(model.candidates[0])
        XCTAssertEqual(actions(model), [.forget, .block])
        model.perform(.block)
        XCTAssertEqual(model.candidates.map(\.text), ["teh"])
        XCTAssertEqual(corrections.entries, [])
    }
}
