import XCTest

/// Acceptance: the bar offers the one thing that fits: to rewrite where there
/// is text to work on, after a copy to reply, or to take back what went in. A tap shows what would be sent,
/// only Send sends it, and only accepting the result changes the field.
@MainActor
final class RewriteChipTests: XCTestCase {
    private final class Field: TypingTarget {
        var text = ""
        /// What the field still shows of an edit it hasn't caught up with.
        var stale: String?
        var field = TypingField(id: UUID(), returnKey: .send)
        var textBefore: String { stale ?? text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { text = "" }
        func moveCursor(by offset: Int) {}
    }

    private actor Service {
        private(set) var asked: [(system: String, user: String)] = []
        func complete(_ system: String, _ user: String) -> String {
            asked.append((system, user))
            return #"{"text":"麻烦您明天把报告发给我"}"#
        }
    }

    private let target = Field()
    private let service = Service()
    private var clock = Date(timeIntervalSince1970: 1_000_000)

    private func makeModel(_ before: String = "", language: InputLanguage = .chinese) throws -> TypingModel {
        target.text = before
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "RewriteChipTests"))
        defaults.removePersistentDomain(forName: "RewriteChipTests")
        let memory = TypingMemory(defaults: defaults)
        memory.language = language
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory, now: { [unowned self] in clock })
        model.assistContext = AssistContext(mayRewrite: true, mayReply: true)
        model.appeared(enabled: true, usedBefore: false)
        return model
    }

    private func makeRewriter() -> Rewriter {
        Rewriter(
            target: .english, service: "api.example.com",
            read: { [unowned self] in .success(RewriteSource(target.text, isSelection: false)) },
            isUnchanged: { [unowned self] in $0.isStill(selected: "", before: target.text) },
            mayAsk: { true },
            replace: { [unowned self] source, new in target.text = String(target.text.dropLast(source.original.count)) + new },
            complete: { [service] in await service.complete($0, $1) }
        )
    }

    private func type(_ letters: String, _ model: TypingModel) {
        for letter in letters { model.tap(.character(String(letter))) }
    }

    /// Four characters and more, picked with space.
    private func commit(_ model: TypingModel) {
        type("womenmingtianjian", model)
        model.tap(.space)
        XCTAssertFalse(model.isComposing)
    }

    private func react() { clock += TypingModel.reactionTime }

    // MARK: - When they show

    func testTheyShowOnceTextIsCommittedAndNotWhileComposing() throws {
        let model = try makeModel()
        XCTAssertNil(model.chip)
        type("womenmingtianjian", model)
        XCTAssertNil(model.chip)
        model.tap(.space)
        XCTAssertEqual(model.chip, .rewrite, target.text)
        type("b", model)
        XCTAssertNil(model.chip)
    }

    func testAWordOrTwoIsNotWorthIt() {
        for text in ["", "好的", "我们去", "ok", "thank you", "😂😂😂😂😂", "13800138000", "  \n", "到了，见"] {
            XCTAssertFalse(RewriteSource.isWorthRewriting(text), text)
        }
        for text in ["明天开会", "see you tomorrow", "明天 meeting 改到三点", "I'm on it"] {
            XCTAssertTrue(RewriteSource.isWorthRewriting(text), text)
        }
        XCTAssertFalse(RewriteSource.isWorthRewriting(String(repeating: "字", count: RewriteSource.maxLength + 1)), "too much to rewrite")
    }

    func testADraftThatIsAlreadyThereHasThem() throws {
        XCTAssertEqual(try makeModel("明天下午三点开会").chip, .rewrite)
    }

    func testTheyStayWhileThereIsEnoughText() throws {
        let steps: [(String, (TypingModel) -> Void)] = [
            ("delete", { $0.tap(.delete) }),
            ("the cursor", { $0.moveCursor(by: -1) }),
            ("an emoji", { $0.insertEmoji("👋") }),
            ("the voice panel", { $0.show(.voice) }),
            ("dictation", { [unowned self] in target.text += "好"; $0.textEdited(inserted: true) }),
            ("a panel, closed again", { $0.open(.quickPhrases); $0.closePanel() }),
        ]
        for (name, step) in steps {
            let model = try makeModel()
            commit(model)
            clock += 1
            step(model)
            XCTAssertEqual(model.chip, .rewrite, name)
        }
    }

    func testTheyGoWithTheText() throws {
        let steps: [(String, (TypingModel) -> Void)] = [
            ("return", { $0.tap(.enter) }),
            ("a panel", { $0.open(.quickPhrases) }),
            ("the app's send button", { [unowned self] in target.text = ""; $0.fieldChanged() }),
            ("a tap elsewhere in the text", { [unowned self] in target.text = "我们"; $0.fieldChanged() }),
            ("undo", { [unowned self] in target.text = ""; $0.textEdited(inserted: false) }),
            ("another field", { [unowned self] in target.text = ""; target.field.id = UUID(); $0.fieldChanged() }),
        ]
        for (name, step) in steps {
            let model = try makeModel()
            commit(model)
            XCTAssertEqual(model.chip, .rewrite, name)
            clock += 1
            step(model)
            XCTAssertNil(model.chip, name)
        }
    }

    /// The field shows an edit late, and long text only in part.
    func testAnOldPictureOfTheFieldChangesNothing() throws {
        let model = try makeModel()
        target.stale = ""
        commit(model)
        model.fieldChanged()
        XCTAssertEqual(model.chip, .rewrite)
        clock += 1
        target.stale = String(target.text.suffix(3))
        model.fieldChanged()
        XCTAssertEqual(model.chip, .rewrite)
    }

    /// Only the field knows what was dictated, and it shows it late.
    func testDictatedTextGetsThemToo() throws {
        let model = try makeModel()
        target.stale = ""
        target.text = "明天把报告发我"
        model.textEdited(inserted: true)
        XCTAssertNil(model.chip)
        target.stale = nil
        model.fieldChanged()
        XCTAssertEqual(model.chip, .rewrite)
    }

    func testOnlyPlainTextFieldsHaveThem() throws {
        for kind in [TypingField.Kind.latin, .email, .url, .numeric] {
            target.field = TypingField(id: UUID(), kind: kind)
            let model = try makeModel("see you tomorro")
            model.assistContext.copyExpires = clock + 180
            model.tap(.character("w"))
            XCTAssertNil(model.chip, "\(kind)")
        }
    }

    func testWhatTheUserAllowsDecides() {
        let text = "明天下午三点开会", copied = clock + 180
        func chip(_ before: String, isEmpty: Bool = false, isTyping: Bool = true, _ change: (inout AssistContext) -> Void) -> AssistChip? {
            var context = AssistContext(mayRewrite: true, mayReply: true)
            change(&context)
            return context.chip(kind: .text, before: before, isEmpty: isEmpty, isTyping: isTyping, at: clock)
        }
        XCTAssertNil(chip(text) { $0.mayRewrite = false })
        XCTAssertNil(chip(text) { $0.readsField = false }, "nothing around the cursor may be read")
        XCTAssertEqual(chip("") { $0.readsField = false; $0.selection = "好" }, .correct, "but a selection was made for this")
        XCTAssertNil(chip(text) { $0.selection = " \n" })
        XCTAssertNil(chip(text) { $0.selection = String(repeating: "字", count: 1_001) })
        XCTAssertEqual(chip(text) { $0.copyExpires = copied }, .rewrite, "one at a time")
        XCTAssertEqual(chip("好") { $0.copyExpires = copied }, .reply)
        XCTAssertNil(chip("好") { $0.copyExpires = copied; $0.mayReply = false })
        XCTAssertEqual(chip("", isEmpty: true) { $0.hasPhrases = true }, .quickPhrases)
        XCTAssertEqual(chip("", isEmpty: true) { $0.hasPhrases = true; $0.copyExpires = copied }, .reply)
        XCTAssertNil(chip("好") { $0.hasPhrases = true }, "only to begin with")
        XCTAssertEqual(chip(text) { $0.canUndo = true }, .undo)
        XCTAssertEqual(chip("", isEmpty: true) { $0.canRedo = true; $0.hasPhrases = true }, .redo)
        XCTAssertEqual(chip(text) { $0.canUndo = true; $0.selection = "好" }, .correct)
        XCTAssertNil(chip(text) { $0.mayRewrite = false; $0.selection = "好" }, "no text model, or a private field")
        XCTAssertEqual(chip(text, isTyping: false) { $0.canUndo = true }, .rewrite, "the voice layer has a key for it")
    }

    func testUndoTakesThePlaceUntilItIsUsedUp() throws {
        let model = try makeModel("明天下午三点开会")
        react()
        model.assistContext.canUndo = true
        XCTAssertEqual(model.chip, .undo)
        XCTAssertFalse(model.choose(.undo), "the finger was on its way to Rewrite")
        XCTAssertFalse(model.choose(.rewrite), "which is gone")
        react()
        XCTAssertTrue(model.choose(.undo))
        XCTAssertNil(model.panel)
        model.show(.voice)
        XCTAssertEqual(model.chip, .rewrite)
        model.show(.typing)
        XCTAssertEqual(model.chip, .undo)
        model.assistContext.canUndo = false
        XCTAssertEqual(model.chip, .rewrite)
    }

    func testASelectionPutsCorrectInTheOnePlace() throws {
        let model = try makeModel("明天下午三点开会")
        XCTAssertEqual(model.chip, .rewrite)
        model.assistContext.selection = "下午"
        XCTAssertEqual(model.chip, .correct)
        XCTAssertFalse(model.choose(.correct), "the finger was on its way to Rewrite")
        react()
        XCTAssertTrue(model.choose(.correct))
        XCTAssertEqual(model.panel, .rewrite)
        model.closePanel()
        model.assistContext.selection = ""
        XCTAssertEqual(model.chip, .rewrite)
    }

    // MARK: - What a tap does

    /// As the bar does: choose the style, then the panel comes up.
    private func tap(_ style: RewriteStyle, _ model: TypingModel, _ rewriter: Rewriter) {
        guard model.choose(.rewrite) else { return }
        rewriter.prepare(style)
        rewriter.show()
    }

    func testATapShowsSendAsksAndOnlyAcceptingChangesTheField() async throws {
        let model = try makeModel(), rewriter = makeRewriter()
        commit(model)
        let typed = target.text
        react()
        tap(.polite, model, rewriter)
        XCTAssertEqual(model.panel, .rewrite)
        XCTAssertEqual(rewriter.step, .choosing)
        XCTAssertEqual(rewriter.style, .polite, "the panel coming up keeps what was chosen")
        XCTAssertEqual(rewriter.source?.text, typed)
        try await Task.sleep(for: .milliseconds(30))
        let early = await service.asked
        XCTAssertEqual(early.count, 0)

        rewriter.ask(.polite)
        XCTAssertEqual(rewriter.step, .asking(.polite))
        for _ in 0..<200 where rewriter.step == .asking(.polite) { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(rewriter.step, .ready(.polite, "麻烦您明天把报告发给我"))
        XCTAssertEqual(target.text, typed)
        let asked = await service.asked
        XCTAssertEqual(asked.map(\.user), [#"{"text":"\#(typed)"}"#])
        XCTAssertTrue(asked[0].system.contains("more polite"))

        XCTAssertTrue(rewriter.accept())
        XCTAssertEqual(target.text, "麻烦您明天把报告发给我")
    }

    /// The candidates were there a moment ago, and this sends text.
    func testATapMeantForACandidateAsksNothing() async throws {
        let model = try makeModel(), rewriter = makeRewriter()
        commit(model)
        clock += TypingModel.reactionTime - 0.01
        tap(.shorter, model, rewriter)
        XCTAssertNil(model.panel)
        try await Task.sleep(for: .milliseconds(30))
        let asked = await service.asked
        XCTAssertEqual(asked.count, 0)
        XCTAssertEqual(model.chip, .rewrite, "still there for the next one")
    }

    /// The place at the end had something else in it a moment ago.
    func testAnotherOneInItsPlaceWaitsAgain() throws {
        let model = try makeModel("好")
        react()
        model.assistContext.copyExpires = clock + 180
        XCTAssertFalse(model.choose(.reply))
        react()
        XCTAssertTrue(model.choose(.reply))
        XCTAssertEqual(model.panel, .reply)
    }

    /// Nothing tells the bar that three minutes are over.
    func testReplyGoesWhenTheCopyGetsOld() async throws {
        let model = try makeModel("好")
        model.assistContext.copyExpires = clock + 0.05
        XCTAssertEqual(model.chip, .reply)
        clock += 0.05
        for _ in 0..<200 where model.chip != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(model.chip)
    }

    func testATapOnReplyJustTooLateAsksNothing() throws {
        let model = try makeModel("好")
        model.assistContext.copyExpires = clock + 180
        clock += 180
        XCTAssertEqual(model.chip, .reply, "the timer hasn't come round")
        XCTAssertFalse(model.choose(.reply))
        XCTAssertNil(model.panel)
        XCTAssertNil(model.chip)
    }

    func testOneThatIsGoneAsksNothing() throws {
        let model = try makeModel()
        commit(model)
        clock += 1
        model.tap(.enter)
        XCTAssertFalse(model.choose(.rewrite))
        XCTAssertNil(model.panel)
    }

    /// Opened from the assistant it still waits for a choice.
    func testThePanelAloneAsksNothing() async throws {
        let model = try makeModel(), rewriter = makeRewriter()
        commit(model)
        model.open(.rewrite)
        rewriter.show()
        XCTAssertEqual(rewriter.step, .choosing)
        XCTAssertEqual(rewriter.source?.text, target.text)
        try await Task.sleep(for: .milliseconds(30))
        let asked = await service.asked
        XCTAssertEqual(asked.count, 0)
    }
}
