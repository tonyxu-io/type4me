import XCTest

/// Words the user puts in place of others, from the keys to the next time.
@MainActor
final class CorrectionTests: XCTestCase {
    /// A field whose cursor can be anywhere, with text selected.
    private final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var textBefore = ""
        var after = ""
        var selected = ""
        var text: String { textBefore + selected + after }
        func insert(_ text: String) { textBefore += text; selected = "" }
        func deleteBackward() { if selected.isEmpty { _ = textBefore.popLast() } else { selected = "" } }
        func returnKey() { textBefore += "\n" }
        func moveCursor(by offset: Int) {}

        /// A tap behind `text`, or a double tap that selects `selection`.
        func tap(behind text: String, selecting selection: String = "") {
            let all = self.text
            let place = all.range(of: text + selection)!.lowerBound
            let start = all.index(place, offsetBy: text.count)
            let end = all.index(start, offsetBy: selection.count)
            (textBefore, selected, after) = (String(all[..<start]), String(all[start..<end]), String(all[end...]))
        }
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 0)
    private var mayLearn = true
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("CorrectionTests-\(UUID().uuidString).json")
    private static let words: Set<String> = ["the", "form", "from", "walk", "walked", "then", "tea", "until", "definitely", "receive", "there"]

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: file) }

    private var history: CorrectionHistory { CorrectionHistory(file: file, now: { [unowned self] in clock }) }
    private var learned: [String] { history.entries.map { "\($0.input)>\($0.right)x\($0.count)" }.sorted() }

    private func makeModel(_ language: InputLanguage, picks: PickLearner? = nil, sensitive: String? = nil) throws -> TypingModel {
        let name = "CorrectionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let memory = TypingMemory(defaults: defaults)
        memory.language = language
        target.field.capitalization = .none
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false)
        model.assist(ranker: nil, suggester: nil, picks: picks, corrections: CorrectionLearner(
            history: history, mayLearn: { [unowned self] in mayLearn }, isSensitive: { $0 == sensitive }, isWord: { Self.words.contains($0.lowercased()) }
        ))
        return model
    }

    /// Letters, marks and spaces; "<" deletes.
    private func type(_ keys: String, _ model: TypingModel) {
        for key in keys {
            clock += 1
            switch key {
            case "<": model.tap(.delete)
            case " ": model.tap(.space)
            default: model.tap(.character(String(key)))
            }
        }
    }

    private func pick(_ phrase: String, for letters: String, _ model: TypingModel) throws {
        type(letters, model)
        while !model.candidates.contains(where: { $0.text == phrase }) {
            let shown = model.candidates.count
            model.loadMoreCandidates()
            guard model.candidates.count > shown else { break }
        }
        clock += 1
        model.choose(try XCTUnwrap(model.candidates.first { $0.text == phrase }, "\(phrase) for \(letters)"))
    }

    // MARK: - Pinyin

    func testAWordPutInPlaceOfAnotherComesFirst() throws {
        let model = try makeModel(.chinese)
        try pick("事实", for: "shishi", model)
        type("<<", model)
        try pick("实施", for: "shishi", model)
        XCTAssertEqual(learned, [], "not before the next key")
        type("，", model)
        XCTAssertEqual(target.text, "实施，")
        XCTAssertEqual(learned, ["shishi>实施x1"])

        // Also in another keyboard, and for other spellings of it.
        let next = try makeModel(.chinese)
        for letters in ["shishi", "shis"] {
            type(letters, next)
            XCTAssertEqual(next.candidates.first?.text, "实施", letters)
            XCTAssertEqual(next.candidates.filter { $0.text == "实施" }.count, 1)
            next.discardComposition()
        }
    }

    func testOneWrongCharacterCorrectsTheWord() throws {
        let model = try makeModel(.chinese)
        try pick("事实", for: "shishi", model)
        type("<", model)
        try pick("时", for: "shi", model)
        type("。", model)
        XCTAssertEqual(target.text, "事时。")
        XCTAssertEqual(learned, ["shishi>事时x1"])
        type("shishi", model)
        XCTAssertEqual(model.candidates.first?.text, "事时", "even one the dictionary doesn't have")
    }

    func testLettersThatSlippedGiveTheRightWord() throws {
        let model = try makeModel(.chinese)
        try pick("你好", for: "nihao", model)
        type("<<", model)
        try pick("你还", for: "nihai", model)
        type("，", model)
        XCTAssertEqual(learned, ["nihao>你还x1"], "typed one letter off")
        type("nihai", model)
        XCTAssertNotEqual(model.candidates.first?.text, "你好")
    }

    func testAnEarlierWordIsFoundAgainAfterMovingTheCursor() throws {
        let model = try makeModel(.chinese)
        try pick("我们", for: "women", model)
        try pick("事实", for: "shishi", model)
        try pick("明天", for: "mingtian", model)
        target.tap(behind: "我们", selecting: "事实")
        try pick("实施", for: "shishi", model)
        target.tap(behind: "我们实施明天")
        type("，", model)
        XCTAssertEqual(target.text, "我们实施明天，")
        XCTAssertEqual(learned, ["shishi>实施x1"])
    }

    func testAPartOfALongerPickIsLearnedByItselfToo() throws {
        let model = try makeModel(.chinese)
        type("mingtianshishi", model)
        clock += 1
        model.tap(.space)
        XCTAssertEqual(target.text.prefix(2), "明天")
        let wrong = String(target.text.dropFirst(2))
        let right = wrong == "实施" ? "事实" : "实施"
        target.tap(behind: "明天", selecting: wrong)
        try pick(right, for: "shishi", model)
        type("，", model)
        XCTAssertEqual(learned, ["mingtianshishi>明天\(right)x1", "shishi>\(right)x1"])
    }

    func testWhatIsNoCorrection() throws {
        let cases: [(String, (TypingModel) throws -> Void)] = [
            ("another word", { [self] in try pick("明天", for: "mingtian", $0) }),
            ("the same again", { [self] in try pick("事实", for: "shishi", $0) }),
            ("taken back", { [self] in try pick("实施", for: "shishi", $0); type("<<", $0) }),
            ("an emoji", { $0.insertEmoji("🙂") }),
            ("a paste in between", { [self] in $0.textEdited(inserted: true); try pick("实施", for: "shishi", $0) }),
            ("one more deleted", { [self] in type("<", $0); try pick("实施", for: "shishi", $0) }),
            ("elsewhere", { [self] in target.textBefore = "别处"; try pick("实施", for: "shishi", $0) }),
        ]
        for (name, act) in cases {
            target.textBefore = "好"
            let model = try makeModel(.chinese)
            try pick("事实", for: "shishi", model)
            type("<<", model)
            try act(model)
            type("，", model)
            model.willDisappear()
            XCTAssertEqual(learned, [], name)
        }
    }

    func testGoingBackToTheOldWordTakesItBack() throws {
        history.record(pinyin: ["shi", "shi"], right: "实施")
        let model = try makeModel(.chinese)
        try pick("事实", for: "shishi", model)
        type("<<", model)
        XCTAssertEqual(learned, ["shishi>实施x1"], "deleted at once, it wasn't kept")
        try pick("事实", for: "shishi", model)
        type("，", model)
        XCTAssertEqual(learned, [])
    }

    func testACorrectionPassesAnOlderHabit() throws {
        let picksFile = file.appendingPathExtension("picks")
        defer { try? FileManager.default.removeItem(at: picksFile) }
        let picks = PickHistory(file: picksFile, now: { [unowned self] in clock })
        for _ in 0..<9 { picks.record(Pick(input: "shishi", syllables: ["shi", "shi"], phrase: "事实")) }
        let model = try makeModel(.chinese, picks: PickLearner(history: picks))
        type("shishi", model)
        XCTAssertEqual(model.candidates.first?.text, "事实")
        model.discardComposition()
        history.record(pinyin: ["shi", "shi"], right: "实施")
        type("shishi", model)
        XCTAssertEqual(model.candidates.prefix(2).map(\.text), ["实施", "事实"])
    }

    // MARK: - English

    func testAMisspelledWordIsPutRightOnceItWasCorrectedTwice() throws {
        for (keys, text) in [("teh <<<he ", "the "), ("teh<<he ", "the "), ("Teh <<<he ", "The "), ("teh,<<<<the,", "the,")] {
            target.textBefore = "so "
            history.remove(history.entries)
            let model = try makeModel(.english)
            type(keys, model)
            type("b", model)
            XCTAssertEqual(target.text, "so " + text + "b", keys)
            XCTAssertEqual(learned, ["teh>thex1"], keys)
        }
        target.textBefore = "so "
        let model = try makeModel(.english)
        type("teh", model)
        XCTAssertEqual(target.text, "so ", "nothing is there to be replaced")
        XCTAssertEqual(model.candidates.map(\.text), ["teh", "the"], "once may have been a slip")
        type(" ", model)
        XCTAssertEqual(target.text, "so teh ")
        type("<<<he b", model)
        XCTAssertEqual(learned, ["teh>thex2"])
        type(" teh", model)
        XCTAssertEqual(model.candidates.map(\.text), ["the", "teh"])
        type(" ", model)
        XCTAssertEqual(target.text, "so the b the ")
        type("TEH Teh, teh", model)
        clock += 1
        model.tap(.enter)
        XCTAssertEqual(target.text, "so the b the THE The, teh\n", "return takes the letters as typed")
    }

    func testAMisspellingLeftForNowIsStillCorrectedTheSecondTime() throws {
        for again in 1...2 {
            target.textBefore = "so "
            let model = try makeModel(.english)
            type("teh big ", model)
            XCTAssertEqual(learned, again == 1 ? [] : ["teh>thex1"], "left as it was, which says nothing yet")
            target.tap(behind: "so ", selecting: "teh")
            type("the", model)
            model.willRecord()
            target.tap(behind: "the big ")
            type("b", model)
            XCTAssertEqual(learned, ["teh>thex\(again)"])
        }
        // Taken as typed once it leads, it was meant after all.
        target.textBefore = "so "
        let model = try makeModel(.english)
        type("teh", model)
        clock += 1
        model.choose(model.candidates[1])
        type("b", model)
        XCTAssertEqual(learned, ["teh>thex1"])
    }

    func testOtherWordsGoStraightIn() throws {
        history.record(word: "teh", right: "the")
        let model = try makeModel(.english)
        type("b", model)
        XCTAssertEqual(target.text, "b")
        type("y te", model)
        XCTAssertEqual(target.text, "by ")
        type("a", model)
        XCTAssertEqual(target.text, "by tea")
        XCTAssertFalse(model.isComposing)
        type("teh ", model)
        XCTAssertEqual(target.text, "by teateh ", "not in the middle of a word")
        target.field.correctsWords = false
        model.fieldChanged()
        type("teh ", model)
        XCTAssertEqual(target.text, "by teateh teh ")
    }

    func testAWordOfItsOwnLeadsOnlyAfterTwoCorrections() throws {
        let model = try makeModel(.english)
        type("form <<<<rom a ", model)
        XCTAssertEqual(learned, ["form>fromx1"])
        type("form", model)
        XCTAssertEqual(model.candidates.map(\.text), ["form", "from"])
        type(" ", model)
        XCTAssertEqual(target.text, "from a form ")
        type("a ", model)
        XCTAssertEqual(learned, [], "it was meant")
        for _ in 0..<2 { history.record(word: "form", right: "from") }
        type("form", model)
        XCTAssertEqual(model.candidates.map(\.text), ["from", "form"])
        clock += 1
        model.choose(model.candidates[1])
        type("a ", model)
        XCTAssertEqual(learned, ["form>fromx1"])
    }

    func testInTheMiddleOfAWordAndSelected() throws {
        let model = try makeModel(.english)
        type("I recieve it ", model)
        target.tap(behind: "I recie")
        type("<<ei", model)
        target.tap(behind: "I receive it ")
        type("ok ", model)
        XCTAssertEqual(target.text, "I receive it ok ")
        XCTAssertEqual(learned, ["recieve>receivex1"])

        type("definately yes ", model)
        target.tap(behind: "ok ", selecting: "definately")
        type("definitely", model)
        target.tap(behind: "definitely yes ")
        type("ba", model)
        XCTAssertEqual(learned, ["definately>definitelyx1", "recieve>receivex1"])
    }

    func testAWordCorrectedTwiceInARowKeepsTheFirstLetters() throws {
        let model = try makeModel(.english)
        type("teh <<<<ten <<<<the b", model)
        XCTAssertEqual(target.text, "the b")
        XCTAssertEqual(learned, ["teh>thex1"])
    }

    func testWhatIsNoMisspelling() throws {
        for keys in ["walk <ed a", "tea <<<<walk a", "teh <<<<a ", "teh <<<<teh a", "teh << a", "then<<ere a", "Then <<<<<then a", "ab <<<ba a"] {
            target.textBefore = ""
            let model = try makeModel(.english)
            type(keys, model)
            model.willDisappear()
            XCTAssertEqual(learned, [], keys)
        }
    }

    func testCapitals() {
        func right(_ typed: String, _ right: String) -> String? { CorrectionHistory.normalized(typed, right).map { "\($0.input)>\($0.right)" } }
        XCTAssertEqual(right("Teh", "The"), "teh>the")
        XCTAssertEqual(right("TEH", "THE"), "teh>the")
        XCTAssertEqual(right("jhon", "John"), "jhon>John")
        XCTAssertEqual(right("iphone", "iPhone"), "iphone>iPhone")
        XCTAssertEqual(right("dont", "don’t"), "dont>don't")
        XCTAssertNil(right("the", "The"))
        XCTAssertNil(right("The", "the"))
        XCTAssertNil(right("don't", "dont"))
        XCTAssertNil(right("pa55", "pass"))
        history.record(word: "iphone", right: "iPhone")
        XCTAssertEqual(history.word(for: "Iphone")?.text, "iPhone")
        XCTAssertNil(history.word(for: "iPhone"))
    }

    // MARK: - What is kept

    func testNothingIsLearnedWherePrivate() throws {
        mayLearn = false
        var model = try makeModel(.english)
        type("teh <<<he a", model)
        model.willDisappear()
        mayLearn = true
        target.textBefore = ""
        model = try makeModel(.english, sensitive: "the")
        type("teh <<<he a", model)
        model.willDisappear()
        target.textBefore = ""
        target.field.kind = .latin
        model = try makeModel(.english)
        type("teh <<<he a", model)
        model.willDisappear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAnotherFieldEndsIt() throws {
        let model = try makeModel(.english)
        type("teh <<", model)
        target.field.id = UUID()
        model.fieldChanged()
        type("he a", model)
        XCTAssertEqual(learned, [])
    }

    func testDeletingClearsAndTheListIsLimited() throws {
        let model = try makeModel(.chinese)
        history.record(pinyin: ["shi", "shi"], right: "实施")
        type("shishi", model)
        XCTAssertEqual(model.candidates.first?.text, "实施")
        model.discardComposition()
        history.remove(history.entries)
        type("shishi", model)
        XCTAssertNotEqual(model.candidates.first?.text, "实施")

        let letters = Array("abcdefghij")
        for number in 0...CorrectionHistory.maxEntries {
            clock += 86_400
            let word = String(String(format: "%03d", number).map { letters[Int(String($0))!] })
            history.record(word: word, right: word + "z")
        }
        XCTAssertEqual(history.entries.count, CorrectionHistory.maxEntries)
        XCTAssertNil(history.word(for: "aaa"), "the oldest went")
    }
}
