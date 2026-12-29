import XCTest

/// Typed text in the history, and what putting it right there teaches.
@MainActor
final class TypingLogTests: XCTestCase {
    private final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var textBefore = ""
        var onInsert: (() -> Void)?
        func insert(_ text: String) {
            textBefore += text
            onInsert?()
        }
        func deleteBackward() { _ = textBefore.popLast() }
        func returnKey() { textBefore += "\n" }
        func moveCursor(by offset: Int) {}
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var mayLog = true
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TypingLogTests-\(UUID().uuidString)")
    private static let words: Set<String> = ["the", "form", "from", "walk", "walked", "there", "their", "good", "swift"]

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private var log: TypingLog { TypingLog(file: directory.appendingPathComponent("log"), now: { [unowned self] in clock }) }
    private var corrections: CorrectionHistory { CorrectionHistory(file: directory.appendingPathComponent("corrections"), now: { [unowned self] in clock }) }
    private var sentences: TypedTextHistory { TypedTextHistory(file: directory.appendingPathComponent("typed"), now: { [unowned self] in clock }) }
    private var learned: [String] { corrections.entries.map { "\($0.input)>\($0.right)x\($0.count)" }.sorted() }

    private func makeModel(_ language: InputLanguage = .chinese) throws -> TypingModel {
        let name = "TypingLogTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let memory = TypingMemory(defaults: defaults)
        memory.language = language
        target.textBefore = ""
        target.field.capitalization = .none
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false)
        model.assist(
            ranker: nil, suggester: nil,
            corrections: CorrectionLearner(history: corrections, isWord: { Self.words.contains($0) }),
            // As without Smart Ranking.
            typed: TypedTextRecorder(history: nil, mayKeep: { false }, log: log, mayLog: { [unowned self] in mayLog }, isSensitive: { $0.contains("密钥") })
        )
        return model
    }

    /// Letters and spaces; "<" deletes.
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

    private func lessons(_ pieces: [TypedPiece], _ fixed: String) -> [String] {
        TypingFix.lessons(from: pieces, to: fixed, isWord: { Self.words.contains($0) }).map { "\($0.input)>\($0.right)" }
    }

    private func fix(_ entry: TypingLog.Entry, to text: String, teaches: Bool = true) {
        let lessons = TypingFix.lessons(from: entry.pieces, to: text, isWord: { Self.words.contains($0) })
        XCTAssertTrue(log.fix(entry.id, to: text, lessons: lessons, corrections: corrections, teaches: teaches))
    }

    // MARK: - Keeping

    func testKeepsWhatStaysInTheFieldWithItsLetters() throws {
        let model = try makeModel()
        type("women mingtian chuqu <<kaihui ", model)
        XCTAssertEqual(log.entries, [], "not before it is finished")
        model.willDisappear()
        let entry = try XCTUnwrap(log.entries.first)
        XCTAssertEqual(entry.text, "我们明天开会")
        XCTAssertEqual(entry.pieces.last, TypedPiece(text: "开会", syllables: ["kai", "hui"]))

        mayLog = false
        type("mima ", model)
        model.willDisappear()
        mayLog = true
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: log, mayLog: { true }, isSensitive: { $0.contains("密钥") })
        for text in ["服务器的密钥", "好"] {
            recorder.type(text, after: "")
            recorder.finish()
        }
        XCTAssertEqual(log.entries.count, 1, "nothing private, secret or too short")

        clock += TypingLog.maxAge
        XCTAssertEqual(log.entries, [])
    }

    func testClearingRightAfterTextGoesInKeepsItOut() throws {
        let file = directory.appendingPathComponent("log")
        let model = try makeModel()
        for insert in [{ self.type("women ", model) }, { model.insertEmoji("😀😀") }] {
            target.onInsert = { try? SharedContainer.clearTypingLog(file, earlierTotals: nil) }
            insert()
            target.onInsert = nil
            model.willDisappear()
            XCTAssertEqual(log.entries, [])
        }
        type("mingtian ", model)
        model.willDisappear()
        XCTAssertEqual(log.entries.map(\.text), ["明天"], "typed after it")
    }

    func testDeletingLeavesTheRightLetters() {
        var pieces = [TypedPiece(text: "开会", syllables: ["kai", "hui"])]
        pieces.removeLastCharacter()
        XCTAssertEqual(pieces, [TypedPiece(text: "开", syllables: ["kai"])])
        pieces = [TypedPiece(text: "from ", typed: "fomr")]
        pieces.removeLastCharacter()
        XCTAssertEqual(pieces.first?.typed, "fomr", "only the space went")
        pieces.removeLastCharacter()
        XCTAssertNil(pieces.first?.typed)
        for _ in 0..<5 { pieces.removeLastCharacter() }
        XCTAssertEqual(pieces, [])
    }

    func testEachStoreKeepsOnlyWhatItMay() {
        let recorder = TypedTextRecorder(history: sentences, mayKeep: { false }, log: log, mayLog: { true }, isSensitive: { _ in false })
        recorder.type("我们明天开会", after: "")
        recorder.finish()
        XCTAssertEqual(log.entries.map(\.text), ["我们明天开会"])
        XCTAssertEqual(sentences.recent(before: ""), [], "without Smart Ranking")
    }

    func testTheAppIsInFrontOnlyForAWhile() {
        XCTAssertFalse(SharedSettings.isInFront(since: nil, now: clock))
        XCTAssertTrue(SharedSettings.isInFront(since: clock, now: clock + 60))
        XCTAssertFalse(SharedSettings.isInFront(since: clock, now: clock + 7_200), "it crashed")
    }

    // MARK: - Learning

    /// End to end: put right in the history, right on the keyboard.
    func testAFixComesFirstTheNextTime() throws {
        let model = try makeModel()
        type("kaihui ", model)
        model.willDisappear()
        XCTAssertEqual(target.textBefore, "开会")
        fix(try XCTUnwrap(log.entries.first), to: "开汇")
        XCTAssertEqual(log.entries.first?.text, "开汇")
        XCTAssertEqual(log.entries.first?.original, "开会")

        let next = try makeModel()
        type("kaihui", next)
        XCTAssertEqual(next.candidates.first?.text, "开汇")
    }

    func testAFixIsOfferedWithinASentence() throws {
        corrections.record(pinyin: ["kai", "hui"], right: "开汇")
        let model = try makeModel()
        type("mingtiankaihui", model)
        XCTAssertEqual(model.candidates.prefix(2).map(\.text), ["明天开会", "明天开汇"], "the usual word may be meant here")
        model.choose(model.candidates[1])
        XCTAssertEqual(target.textBefore, "明天开汇")

        type("mingtiankai", model)
        XCTAssertFalse(model.candidates.contains { $0.text.contains("汇") })
        model.tap(.enter)
    }

    /// Corrections are never sent.
    func testTheTextModelIsNotToldOfAFixWithinASentence() throws {
        corrections.record(pinyin: ["kai", "hui"], right: "开汇")
        let composition = PinyinComposition(decoder: try XCTUnwrap(AOSPPinyinDecoder.shared), options: TypingOptions(correctsKeys: true))
        composition.corrections = corrections
        for letter in "mingtiankaihui" { composition.append(letter) }
        XCTAssertEqual(composition.candidates[1].text, "明天开汇")
        let request = composition.rankingRequest(before: "")
        XCTAssertEqual(request?.candidates.first, "明天开会")
        XCTAssertEqual(request?.candidates.contains("明天开汇"), false)
        XCTAssertEqual(composition.localQuestion(before: "")?.others.contains("明天开汇"), true, "this phone may know")
    }

    func testEachWordFixedInASentenceIsLearnedByItself() {
        let syllables = ["wo", "gei", "li", "na", "fa", "le", "xiao", "xi", "ye", "zhao", "wang", "yu"]
        let sentence = [TypedPiece(text: "我给李娜发了消息也找王宇", syllables: syllables)]
        XCTAssertEqual(lessons(sentence, "我给李那发了消息也找王羽"), ["lina>李那", "wangyu>王羽"])
        XCTAssertEqual(lessons(sentence, "我给李那发了消息也找王宇"), ["lina>李那"])
    }

    func testLongerFixesWinWithoutHidingSeparateWords() {
        let history = corrections
        history.record(pinyin: ["si", "yuan"], right: "思远")
        history.record(pinyin: ["chen", "si", "yuan"], right: "陈思媛")
        history.record(pinyin: ["wang", "yu"], right: "王羽")
        let syllables = ["chen", "si", "yuan", "he", "wang", "yu"]
        let parts = history.parts(of: syllables, excluding: [])
        XCTAssertEqual(parts.map(\.place), [0..<3, 4..<6])
        XCTAssertEqual(parts.map(\.right), ["陈思媛", "王羽"])
        XCTAssertEqual(history.parts(of: syllables, excluding: ["陈思媛", "王羽"]).map(\.right), ["思远"])
    }

    func testLearnsWordsTypedMuchTheSameWay() {
        let chinese = [TypedPiece(text: "明天", syllables: ["ming", "tian"]), TypedPiece(text: "开会", syllables: ["kai", "hui"])]
        XCTAssertEqual(lessons(chinese, "明天开汇"), ["kaihui>开汇"])
        XCTAssertEqual(lessons(chinese, "好的，明天开汇！"), ["kaihui>开汇"], "with more around it")
        XCTAssertEqual(lessons(chinese, "明天吃饭"), [], "a change of mind")
        XCTAssertEqual(lessons(chinese, "明天开"), [], "taken out")
        XCTAssertEqual(lessons([TypedPiece(text: "开会", syllables: ["k", "h"])], "开汇"), ["kh>开汇"], "initials")

        let long = [TypedPiece(text: "我们明天下午一起开会", syllables: ["wo", "men", "ming", "tian", "xia", "wu", "yi", "qi", "kai", "hui"])]
        XCTAssertEqual(lessons(long, "我们明天下午一起开汇"), ["kaihui>开汇"], "a sentence isn't typed twice")

        XCTAssertEqual(lessons([TypedPiece(text: "I saw teh cat")], "I saw the cat"), ["teh>the"])
        XCTAssertEqual(lessons([TypedPiece(text: "form ", typed: "fomr")], "from "), ["fomr>from"], "for what was typed, not what it became")
        XCTAssertEqual(lessons([TypedPiece(text: "I walk")], "I walked"), [], "another form")
        XCTAssertEqual(lessons([TypedPiece(text: "good")], "terrible"), [])
    }

    func testFixingAgainTakesBackWhatWasLearned() throws {
        log.record([TypedPiece(text: "开会", syllables: ["kai", "hui"])])
        func entry() throws -> TypingLog.Entry { try XCTUnwrap(log.entries.first) }
        fix(try entry(), to: "开汇")
        fix(try entry(), to: "开汇！")
        XCTAssertEqual(learned, ["kaihui>开汇x1"], "once, however often it is saved")
        fix(try entry(), to: "开慧")
        XCTAssertEqual(learned, ["kaihui>开慧x1"])
        fix(try entry(), to: "开会")
        XCTAssertEqual(learned, [])
        XCTAssertNil(try entry().fixed)
        fix(try entry(), to: "开汇", teaches: false)
        XCTAssertEqual(try entry().text, "开汇")
        XCTAssertEqual(learned, [], "learning is off")
    }

    func testAnEntryThatExpiredMeanwhileCannotBeFixed() throws {
        log.record([TypedPiece(text: "开会", syllables: ["kai", "hui"])])
        let entry = try XCTUnwrap(log.entries.first)
        clock += TypingLog.maxAge
        let lessons = TypingFix.lessons(from: entry.pieces, to: "开汇", isWord: { Self.words.contains($0) })
        XCTAssertFalse(lessons.isEmpty)
        XCTAssertFalse(log.fix(entry.id, to: "开汇", lessons: lessons, corrections: corrections, teaches: true))
        XCTAssertEqual(learned, [])
    }

    func testTheTextModelNoLongerGoesByTheMistake() {
        sentences.record("我们明天开会。周末一起爬山")
        sentences.replace("我们明天开会。周末一起爬山", with: "我们明天开汇。周末一起爬山")
        XCTAssertEqual(Set(sentences.recent(before: "")), ["我们明天开汇", "周末一起爬山"])
        sentences.replace("从来没有记过这句", with: "所以也不会加上")
        XCTAssertEqual(sentences.recent(before: "").count, 2)
        sentences.replace("周末一起爬山", with: nil)
        XCTAssertEqual(sentences.recent(before: ""), ["我们明天开汇"])
    }

    // MARK: - Dictated

    func testOffersMisheardWordsAsHotwords() {
        func misheard(_ heard: String, _ fixed: String) -> [TypingFix.Misheard] {
            TypingFix.misheard(from: heard, to: fixed, isWord: { Self.words.contains($0) }) { text, place in
                text.hasSuffix("张薇") ? place.lowerBound - 1..<place.upperBound : place
            }
        }
        XCTAssertEqual(misheard("deploy it with cube control today", "deploy it with kubectl today"), [.init(wrong: "cube control", right: "kubectl", isTerm: true)])
        XCTAssertEqual(misheard("问一下张威", "问一下张薇"), [.init(wrong: "威", right: "张薇", isTerm: false)], "the whole name")
        XCTAssertEqual(misheard("over there", "over their").map(\.isTerm), [false], "a common word")
        XCTAssertEqual(misheard("明天见", "明天再见"), [], "only added")
        XCTAssertEqual(misheard("the plan", "The plan"), [], "only a capital")
        XCTAssertEqual(misheard("that is good", "that is terrible"), [], "a change of mind")
    }

    func testHistoryFromBeforeFixesStillOpens() throws {
        var entry = HistoryEntry(mode: .quick, rawText: "a", finalText: "b", delivered: .inserted)
        let old = try JSONEncoder().encode(entry)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("fixedText"))
        XCTAssertEqual(try JSONDecoder().decode(HistoryEntry.self, from: old).text, "b")
        entry.fixedText = "c"
        XCTAssertEqual(try JSONDecoder().decode(HistoryEntry.self, from: JSONEncoder().encode(entry)).text, "c")
    }
}
