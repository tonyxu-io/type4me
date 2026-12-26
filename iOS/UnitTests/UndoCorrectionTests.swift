import XCTest

/// Delete right after a correction brings the typed letters back.
@MainActor
final class UndoCorrectionTests: XCTestCase {
    private final class Field: TypingTarget {
        var text = ""
        var selected = ""
        var field = TypingField(id: UUID())
        var textBefore: String { text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { text += "\n" }
        func moveCursor(by offset: Int) {}
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 0)
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("UndoCorrectionTests-\(UUID().uuidString).json")

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: file) }

    private var history: CorrectionHistory { CorrectionHistory(file: file) }
    private var learned: [String] { history.entries.map { "\($0.input)>\($0.right)x\($0.count)" }.sorted() }

    /// `answer` is the text model's for every question.
    private func makeModel(before: String = "so ", answer: String? = nil) throws -> TypingModel {
        let name = "UndoCorrectionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let memory = TypingMemory(defaults: defaults)
        memory.language = .english
        target.text = before
        target.field.capitalization = .none
        let model = TypingModel(target: target, decoder: nil, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false)
        let ranker = answer.map { answer in
            CandidateRanker(context: { [target] in target.text }, timing: .init(pause: .milliseconds(5), fullPause: .milliseconds(5))) { _, _ in
                #"{"text":"\#(answer)"}"#
            }
        }
        model.assist(ranker: ranker, suggester: nil, corrections: CorrectionLearner(history: history) { ["the", "form", "from"].contains($0.lowercased()) })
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

    func testAcceptanceDeleteBringsTheTypedLettersBack() throws {
        for (keys, text) in [
            ("dont ", "don't "), ("dont <", "dont"), ("dont <<", "don"), ("dont,<", "dont"), ("dont < ", "dont "), ("dont <,", "dont,"), ("dont <s ", "donts "),
            ("dont  <", "don't "), ("dont b<", "don't "), ("dont b<<", "don't"), ("dont.b<<", "don't"),
            ("its raining ", "it's raining "), ("its raining <", "its raining"), ("its raining!<", "its raining"), ("its raining <<", "its rainin"),
            ("bob <", "bob"), ("its <", "its"),
        ] {
            let model = try makeModel()
            type(keys, model)
            XCTAssertEqual(target.text, "so " + text, keys)
        }
    }

    func testAcceptanceAModelsCorrectionIsTakenBackToo() async throws {
        let model = try makeModel(answer: "hello world")
        type("helloworld", model)
        for _ in 0..<400 where model.candidates.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        type(" ", model)
        XCTAssertEqual(target.text, "so hello world ")
        type("<", model)
        XCTAssertEqual(target.text, "so helloworld")
        type(" helloworld", model)
        for _ in 0..<400 where model.candidates.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        clock += 1
        XCTAssertEqual(model.candidates.map(\.text), ["helloworld", "hello world", "hello"])
        XCTAssertEqual(model.spaceCandidate?.text, "helloworld")
    }

    func testAcceptanceWhatWasTakenBackIsNotCorrectedAgain() throws {
        let model = try makeModel()
        type("dont < dont", model)
        XCTAssertEqual(model.candidates.map(\.text), ["dont", "don't"])
        type(" cant ", model)
        XCTAssertEqual(target.text, "so dont dont can't ", "only that word")
        type("Dont", model)
        clock += 1
        model.choose(model.candidates[1])
        type("dont ", model)
        XCTAssertEqual(target.text, "so dont dont can't Don't don't ", "wanted after all")

        let other = try makeModel()
        type("its raining < its raining", other)
        XCTAssertEqual(other.candidates.map(\.text), ["raining", "it's raining"])
        type(" its going ", other)
        XCTAssertEqual(target.text, "so its raining its raining it's going ")
    }

    func testAcceptanceOnlyRightBehindACorrectionThatCameByItself() throws {
        let between: [(TypingModel) -> Void] = [
            { $0.moveCursor(by: 0) }, { $0.textEdited(inserted: true) }, { $0.tap(.shift) }, { $0.tap(.numbers) }, { $0.insertEmoji("") },
        ]
        for step in between {
            let model = try makeModel()
            type("dont ", model)
            step(model)
            type("<", model)
            XCTAssertEqual(target.text, "so don't")
        }
        var model = try makeModel()
        type("dont ", model)
        model.tap(.space)
        XCTAssertEqual(target.text, "so don't. ")
        type("<", model)
        XCTAssertEqual(target.text, "so don't.")

        model = try makeModel()
        type("dont", model)
        clock += 1
        model.choose(model.candidates[0])
        type("<", model)
        XCTAssertEqual(target.text, "so don't", "picked in the bar")

        model = try makeModel()
        type("dont ", model)
        target.text = "elsewhere"
        type("<", model)
        XCTAssertEqual(target.text, "elsewher")

        model = try makeModel()
        type("dont ", model)
        target.field.id = UUID()
        target.text = "I don't "
        model.fieldChanged()
        type("<", model)
        XCTAssertEqual(target.text, "I don't", "another field")
    }

    func testAcceptanceALearnedCorrectionTakenBackCountsForLess() throws {
        for _ in 0..<2 { history.record(word: "teh", right: "the") }
        let model = try makeModel()
        type("teh ", model)
        XCTAssertEqual(target.text, "so the ")
        type("<", model)
        XCTAssertEqual(target.text, "so teh")
        XCTAssertEqual(learned, ["teh>thex2"], "not yet")
        type(" b", model)
        XCTAssertEqual(learned, ["teh>thex1"])
        type("ob dont <ob ", model)
        XCTAssertEqual(learned, ["teh>thex1"], "taking back teaches nothing")
    }
}
