import XCTest

/// Acceptance: a suggested sentence that the user changes comes back the way
/// they changed it.
@MainActor
final class SuggestionEditTests: XCTestCase {
    private final class Field: TypingTarget {
        var field: TypingField {
            get {
                var field = traits
                field.hasText = !text.isEmpty
                return field
            }
            set { traits = newValue }
        }
        private var traits = TypingField(id: UUID(), returnKey: .send)
        var textBefore = ""
        var selected = ""
        var after = ""
        var text: String { textBefore + selected + after }
        func insert(_ text: String) { textBefore += text; selected = "" }
        func deleteBackward() { if selected.isEmpty { _ = textBefore.popLast() } else { selected = "" } }
        func returnKey() { empty() }
        func moveCursor(by offset: Int) {}
        func empty() { (textBefore, selected, after) = ("", "", "") }

        func tap(behind text: String, selecting selection: String = "") {
            let all = self.text
            let start = all.index(all.range(of: text + selection)!.lowerBound, offsetBy: text.count)
            let end = all.index(start, offsetBy: selection.count)
            (textBefore, selected, after) = (String(all[..<start]), String(all[start..<end]), String(all[end...]))
        }
    }

    private static let original = "我大概十分钟后到"
    private static let edited = "我大概二十分钟后到"

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var mayLearn = true
    private var secret: String?
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SuggestionEditTests-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private lazy var phrases = PhraseHistory(file: folder.appendingPathComponent("phrases"), now: { [unowned self] in clock })
    private lazy var history = CorrectionHistory(file: folder.appendingPathComponent("corrections"), now: { [unowned self] in clock })
    private lazy var blocked = BlockedWords(file: folder.appendingPathComponent("blocked"), now: { [unowned self] in clock })
    private var learned: [String] { history.entries.map { "\($0.input)>\($0.right)x\($0.count)" }.sorted() }

    /// The keyboard as it opens in an empty field where `original` is offered.
    private func open(after before: String = "", learns: Bool = true, answer: String? = nil) throws -> TypingModel {
        target.empty()
        target.textBefore = before
        if answer == nil, phrases.entries(for: Self.original).isEmpty {
            phrases.record([(Self.original, PhraseContext(before: "", returnKey: .send), true)])
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SuggestionEditTests"))
        defaults.removePersistentDomain(forName: "SuggestionEditTests")
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: TypingMemory(defaults: defaults), now: { [unowned self] in clock })
        let complete: ModelQuestions.Complete? = answer.map { answer in { _, _ in answer } }
        model.appeared(
            enabled: true, usedBefore: false,
            suggester: PhraseSuggester(history: phrases, context: { [unowned self] in target.textBefore }, timing: .init(pause: .milliseconds(10)), complete: complete),
            corrections: learns ? CorrectionLearner(history: history, mayLearn: { [unowned self] in mayLearn }, isSensitive: { [unowned self] in $0 == secret }, isWord: { _ in false }) : nil,
            control: LearningControl(blocked: blocked, corrections: history, phrases: phrases)
        )
        clock += 1
        return model
    }

    private func choose(_ suggestion: String? = nil, in model: TypingModel) {
        let suggestion = suggestion ?? Self.original
        XCTAssertTrue(model.suggestions.contains(suggestion), "\(model.suggestions)")
        clock += 1
        model.choose(suggestion: suggestion)
        clock += 1
        model.fieldChanged()
    }

    private func pick(_ phrase: String, for letters: String, _ model: TypingModel) throws {
        for letter in letters { model.tap(.character(String(letter))) }
        clock += 1
        model.choose(try XCTUnwrap(model.candidates.first { $0.text == phrase }, "\(phrase) for \(letters)"))
        clock += 1
        model.fieldChanged()
    }

    /// 十 becomes 二十, with the cursor in the middle.
    private func edit(_ model: TypingModel) throws {
        target.tap(behind: "我大概十")
        model.fieldChanged()
        model.tap(.delete)
        try pick("二十", for: "ershi", model)
        XCTAssertEqual(target.text, Self.edited)
    }

    // MARK: - Learning

    func testOneEditPutsTheUsersVersionFirstAndASecondReplacesTheOriginal() throws {
        let model = try open()
        choose(in: model)
        try edit(model)
        XCTAssertEqual(learned, [], "not before it is sent")
        model.tap(.enter)
        XCTAssertEqual(learned, ["\(Self.original)>\(Self.edited)x1"])
        XCTAssertEqual(target.text, "")

        let next = try open()
        XCTAssertEqual(Array(next.suggestions.prefix(2)), [Self.edited, Self.original])
        choose(in: next)
        try edit(next)
        next.tap(.enter)
        let last = try open()
        XCTAssertEqual(last.suggestions.first, Self.edited)
        XCTAssertFalse(last.suggestions.contains(Self.original))
        XCTAssertEqual(Set(last.suggestions).count, last.suggestions.count)
    }

    func testACommaPutInCountsAsAnEdit() throws {
        let model = try open()
        choose(in: model)
        target.tap(behind: "我大概")
        model.tap(.character("，"))
        model.tap(.enter)
        XCTAssertEqual(learned, ["\(Self.original)>我大概，十分钟后到x1"])
    }

    /// Chats send with a button of their own, and the field is simply empty.
    func testTheAppsOwnSendButtonAndSelectedTextCountToo() throws {
        let model = try open()
        choose(in: model)
        target.tap(behind: "我大概", selecting: "十")
        try pick("二十", for: "ershi", model)
        target.empty()
        clock += 1
        model.fieldChanged()
        XCTAssertEqual(learned, ["\(Self.original)>\(Self.edited)x1"])
    }

    /// Sent so soon that the empty field was taken for an old picture of it.
    func testTheNextMessageIsNoPartOfTheSentence() throws {
        let model = try open()
        choose(in: model)
        try edit(model)
        target.tap(behind: Self.edited)
        model.fieldChanged()
        model.tap(.character("，"))
        XCTAssertEqual(learned.count, 1, "a mark ends it as well")
        target.empty()
        model.fieldChanged()
        clock += 1
        choose(in: model)
        target.empty()
        try pick("好的", for: "haode", model)
        model.tap(.enter)
        XCTAssertEqual(learned, [], "taken as it was; nothing new")
    }

    func testTheModelsSentenceIsPutTheUsersWay() async throws {
        history.record(sentence: Self.original, right: Self.edited)
        history.record(sentence: Self.original, right: Self.edited)
        let model = try open(after: "你到哪了？", answer: #"["我大概十分钟后到。","你先点菜吧"]"#)
        for _ in 0..<400 where model.suggestionRefreshes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(Array(model.suggestions.prefix(2)), [Self.edited + "。", "你先点菜吧"])
    }

    // MARK: - Unlearning

    func testUsingTheOriginalAgainUnlearnsIt() throws {
        history.record(sentence: Self.original, right: Self.edited)
        let model = try open()
        choose(in: model)
        model.tap(.enter)
        XCTAssertEqual(learned, [])
        XCTAssertFalse(try open().suggestions.contains(Self.edited))
    }

    func testChangingItBackUnlearnsRatherThanGoingInCircles() throws {
        history.record(sentence: Self.original, right: Self.edited)
        let model = try open()
        choose(Self.edited, in: model)
        target.tap(behind: "我大概二")
        model.tap(.delete)
        XCTAssertEqual(target.text, Self.original)
        model.tap(.enter)
        XCTAssertEqual(learned, [])
    }

    func testItCanBeUndoneAndBlockedFromTheBar() throws {
        let model = try open()
        choose(in: model)
        try edit(model)
        model.tap(.enter)
        let next = try open()
        XCTAssertTrue(next.longPressed(suggestion: Self.edited, isTouch: false))
        next.perform(.block)
        XCTAssertEqual(learned, [])
        XCTAssertFalse(next.suggestions.contains(Self.edited))
        XCTAssertTrue(next.suggestions.contains(Self.original))
    }

    // MARK: - What isn't an edit

    func testGoingOnCuttingShortOrRewritingTeachesNothing() throws {
        let goingOn = try open()
        choose(in: goingOn)
        try pick("了", for: "le", goingOn)
        goingOn.tap(.enter)
        XCTAssertEqual(learned, [], "went on")

        let cut = try open()
        choose(in: cut)
        for _ in 0..<3 { cut.tap(.delete) }
        cut.tap(.enter)
        XCTAssertEqual(learned, [], "cut short")

        let other = try open()
        choose(in: other)
        target.tap(behind: "我", selecting: "大概十分钟后")
        try pick("不", for: "bu", other)
        other.tap(.enter)
        XCTAssertEqual(learned, [], "another sentence")

        let pasted = try open()
        choose(in: pasted)
        try edit(pasted)
        target.insert("左右")
        pasted.textEdited(inserted: true)
        pasted.tap(.enter)
        XCTAssertEqual(learned, [], "changed from elsewhere")
    }

    func testNothingIsLearnedWhereItMayNotBe() throws {
        func editAndSend(learns: Bool = true) throws {
            let model = try open(learns: learns)
            choose(in: model)
            try edit(model)
            model.tap(.enter)
        }
        try editAndSend(learns: false)
        XCTAssertEqual(learned, [], "turned off")
        mayLearn = false
        try editAndSend()
        XCTAssertEqual(learned, [], "a private field")
        mayLearn = true
        secret = Self.edited
        try editAndSend()
        XCTAssertEqual(learned, [], "looks like a secret")
        secret = nil
        try editAndSend()
        XCTAssertEqual(learned.count, 1)
    }

    /// Exported and brought to another iPhone.
    func testItSurvivesThePreferenceFile() throws {
        history.record(sentence: Self.original, right: Self.edited)
        let entry = try XCTUnwrap(history.entries.first)
        let merge = PreferenceMerge(PreferenceFile(content: Preferences(corrections: [entry])), into: Preferences(), now: clock)
        XCTAssertEqual(merge.result.corrections, [entry])
    }
}
