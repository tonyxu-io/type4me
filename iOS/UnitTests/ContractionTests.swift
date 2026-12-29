import CoreGraphics
import XCTest

/// Acceptance for typing English without the apostrophes, from the keys to
/// the text. Without a text model unless a test brings one.
@MainActor
final class ContractionTests: XCTestCase {
    private final class Field: TypingTarget {
        var text = ""
        var field = TypingField(id: UUID())
        var textBefore: String { text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { text += "\n" }
        func moveCursor(by offset: Int) {}
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 0)

    /// `answer` is the model's for a line of input; without it there is none.
    private func makeModel(before: String = "", asked: ((String) -> Void)? = nil, answer: (@Sendable (String) -> String)? = nil) throws -> TypingModel {
        let name = "ContractionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let memory = TypingMemory(defaults: defaults)
        memory.language = .english
        target.text = before
        let model = TypingModel(target: target, decoder: nil, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false)
        if let answer {
            model.assist(ranker: CandidateRanker(
                context: { [target] in target.text }, timing: .init(pause: .milliseconds(5), fullPause: .milliseconds(5))
            ) { _, user in
                let input = user.components(separatedBy: "\n").first { $0.hasPrefix("输入：") }.map { String($0.dropFirst(3)) } ?? ""
                await MainActor.run { asked?(input) }
                return #"{"text":"\#(answer(input))"}"#
            }, suggester: nil)
        }
        return model
    }

    /// Letters, marks and spaces; "<" deletes and "\n" is return.
    private func type(_ keys: String, _ model: TypingModel) {
        for key in keys {
            clock += 1
            switch key {
            case "<": model.tap(.delete)
            case " ": model.tap(.space)
            case "\n": model.tap(.enter)
            default: model.tap(.character(String(key)))
            }
        }
    }

    private func result(_ keys: String, before: String = "so ") throws -> String {
        let model = try makeModel(before: before)
        type(keys, model)
        return String(target.text.dropFirst(before.count))
    }

    private func wait(_ what: String, until condition: () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("never: \(what)")
    }

    // MARK: - Letters that are nothing else

    func testAcceptanceEveryCertainContractionLeadsAtOnce() throws {
        XCTAssertEqual(Contractions.certain.count + Contractions.ambiguous.count, 103)
        XCTAssertTrue(Set(Contractions.certain.keys).isDisjoint(with: Contractions.ambiguous.keys))
        for (typed, meant) in Contractions.certain {
            let model = try makeModel(before: "so ")
            type(typed, model)
            XCTAssertEqual(target.text, "so ", "nothing is there to be replaced")
            XCTAssertEqual(model.candidates.map(\.text), [meant, typed])
            model.tap(.space)
            XCTAssertEqual(target.text, "so \(meant) ")
        }
    }

    func testAcceptanceSentences() throws {
        for (typed, meant) in [
            ("i dont know ", "I don't know "), ("im coming ", "I'm coming "), ("i cant and i wont ", "I can't and I won't "), ("thats what theyre doing ", "that's what they're doing "),
            ("its raining ", "it's raining "), ("its color ", "its color "), ("were going ", "we're going "), ("we were going ", "we were going "),
            ("well see ", "we'll see "), ("well done ", "well done "), ("ill be there ", "I'll be there "), ("feel ill now ", "feel ill now "),
            ("id like it ", "I'd like it "), ("my id card ", "my id card "), ("lets go ", "let's go "), ("he lets go ", "he lets go "),
            ("hell be late ", "he'll be late "), ("what the hell is ", "what the hell is "), ("shell come ", "she'll come "), ("wed love to ", "we'd love to "),
            ("a shed is ", "a shed is "), ("of its being ", "of its being "), ("its building ", "its building "), ("were you ", "were you "),
            ("they ate and were going ", "they ate and were going "), ("i think its fine, dont worry.", "I think it's fine, don't worry."), ("as was his wont ", "as was his wont "),
        ] {
            XCTAssertEqual(try result(typed), meant, typed)
        }
    }

    func testAcceptanceCapitals() throws {
        for (typed, meant) in [
            ("Dont ", "Don't "), ("DONT ", "DON'T "), ("dONT ", "dONT "), ("Im ", "I'm "), ("IM ", "I'M "), ("Its raining ", "It's raining "),
            ("ITS RAINING ", "IT'S RAINING "), ("Were going ", "We're going "), ("WELL SEE ", "WE'LL SEE "), ("ID ", "ID "), ("Oclock ", "O'clock "),
        ] {
            target.field.capitalization = .none
            // Shift as a user holds it, so that each letter is as written.
            let model = try makeModel(before: "so ")
            for letter in typed {
                clock += 1
                if letter == " " { model.tap(.space); continue }
                if letter.isUppercase { model.tap(.shift) }
                model.tap(.character(letter.lowercased()))
            }
            XCTAssertEqual(target.text, "so " + meant)
        }
        target.field.capitalization = .sentences
        XCTAssertEqual(try result("dont. dont ", before: ""), "Don't. Don't ", "the keyboard's own capitals")
        XCTAssertEqual(try result("well see. its raining ", before: ""), "We'll see. It's raining ")
    }

    func testAcceptanceOtherWordsAndOtherKeysAreLeftAlone() throws {
        for (typed, meant) in [("want ", "want "), ("dot ", "dot "), ("image ", "image "), ("dont\n", "dont\n"), ("dont'", "dont'"), ("dont1", "dont1"), ("its raining\n", "its raining\n"),
                               ("dont,", "don't,"), ("its raining!", "it's raining!"), ("its. raining ", "its. Raining ")] {
            XCTAssertEqual(try result(typed), meant, typed)
        }
        XCTAssertEqual(try result("nt ", before: "do"), "nt ", "not in the middle of a word")
        target.field.correctsWords = false
        XCTAssertEqual(try result("dont "), "dont ")
        target.field.correctsWords = true
        for kind in [TypingField.Kind.latin, .email, .url] {
            target.field.kind = kind
            XCTAssertEqual(try result("dont "), "dont ")
        }
    }

    // MARK: - Letters that are a word too

    func testAcceptanceAnAmbiguousWordGoesInAsTypedUntilTheNextOneTells() throws {
        for (typed, contraction) in Contractions.ambiguous {
            let model = try makeModel(before: "so ")
            type(typed, model)
            XCTAssertEqual(model.candidates.map(\.text), [typed, contraction.text])
        }
        let model = try makeModel(before: "so ")
        type("its ", model)
        XCTAssertEqual(target.text, "so its ")
        type("raining", model)
        XCTAssertEqual(target.text, "so its ", "shown before it is changed")
        XCTAssertEqual(model.candidates.map(\.text), ["it's raining", "raining"])
        clock += 1
        model.choose(model.candidates[1])
        XCTAssertEqual(target.text, "so its raining ")
    }

    func testAcceptanceTheWordBeforeIsOnlyChangedWhereItWasJustTyped() throws {
        var model = try makeModel(before: "so its ")
        type("raining ", model)
        XCTAssertEqual(target.text, "so its raining ", "it stood there before")

        let interruptions: [(TypingModel) -> Void] = [
            { $0.moveCursor(by: 1) }, { $0.textEdited(inserted: true) }, { $0.insertEmoji("") }, { $0.tap(.language) }, { $0.tap(.emoji) },
        ]
        for interrupt in interruptions {
            model = try makeModel(before: "so ")
            type("its ", model)
            interrupt(model)
            type("raining ", model)
            XCTAssertEqual(target.text, "so its raining ")
        }
        model = try makeModel(before: "so ")
        type("its ", model)
        target.text = "elsewhere "
        type("raining ", model)
        XCTAssertEqual(target.text, "elsewhere raining ")

        model = try makeModel(before: "so ")
        type("its", model)
        clock += 1
        model.choose(model.candidates[0])
        type("raining ", model)
        XCTAssertEqual(target.text, "so its raining ", "tapped, so it was meant")

        model = try makeModel(before: "so ")
        type("its r<<raining ", model)
        XCTAssertEqual(target.text, "so itsraining ", "the space went too")
        model = try makeModel(before: "so ")
        type("its rb<aining ", model)
        XCTAssertEqual(target.text, "so it's raining ", "only a letter did")
    }

    /// The app's own send button takes only what is in the field.
    func testAcceptanceAWordWithNothingToOfferDoesNotStayInTheBar() async throws {
        let model = try makeModel(before: "so ")
        type("what", model)
        XCTAssertEqual(target.text, "so ")
        try await wait("in the field") { target.text == "so what" }
        XCTAssertFalse(model.isComposing)
        type(" dont", model)
        try await Task.sleep(for: .seconds(TypingModel.lettingGoPause + 0.2))
        XCTAssertEqual(target.text, "so what ", "there is something to choose")
        XCTAssertEqual(model.candidates.map(\.text), ["don't", "dont"])
        type(" ", model)
        XCTAssertEqual(target.text, "so what don't ")
    }

    // MARK: - Capitals

    func testAcceptanceWordsThatAlwaysHaveACapitalGetIt() async throws {
        for (typed, meant) in [
            ("see you monday, or on tuesdays ", "see you Monday, or on Tuesdays "), ("i speak english. ", "I speak English. "), ("i'm ", "I'm "), ("i\n", "i\n"),
            ("(i.e. this) ", "(i.e. this) "), ("this, i.e. that ", "this, i.e. that "), ("so do i. ", "so do I. "), ("in may we march ", "in may we march "),
            ("i <", "i"), ("i < i ", "i i "), ("monday <", "monday"),
        ] {
            target.field.capitalization = .none
            let model = try makeCompletingModel()
            type(typed, model)
            XCTAssertEqual(target.text, "so " + meant, typed)
        }
        // Nothing is lost to the app's own send button.
        let model = try makeCompletingModel()
        type("monday", model)
        try await wait("in the field") { target.text == "so Monday" }
        type("<", model)
        XCTAssertEqual(target.text, "so monday")
        type(" i", model)
        try await Task.sleep(for: .seconds(TypingModel.lettingGoPause + 0.2))
        type("n ", model)
        XCTAssertEqual(target.text, "so monday in ", "it was the start of a word")
    }

    // MARK: - Longer words

    /// With a dictionary, as on the phone.
    private func makeCompletingModel(names: [String] = [], corrections: CorrectionLearner? = nil) throws -> TypingModel {
        let model = try makeModel(before: "so ")
        var options = TypingOptions()
        options.names = EnglishNames(own: names)
        model.appeared(enabled: true, usedBefore: false, options: options)
        model.assist(ranker: nil, suggester: nil, corrections: corrections, isWord: { ["see", "tom", "the"].contains($0.lowercased()) })
        return model
    }

    func testAcceptanceAWordCanBeFinishedFromTheBar() throws {
        for (typed, shown) in [
            ("tomor", ["tomor", "tomorrow"]), ("Tomor", ["Tomor", "Tomorrow"]), ("TOMOR", ["TOMOR", "TOMORROW"]), ("toMor", ["toMor"]),
            ("th", ["th", "that", "this", "they"]), ("t", ["t"]), ("wednes", ["wednes", "Wednesday", "Wednesdays"]), ("instagr", ["instagr", "Instagram"]),
            ("bcdt", ["bcdt", "BCD Tofu House"]), ("tomorrow", ["tomorrow"]),
        ] {
            let model = try makeCompletingModel(names: ["BCD Tofu House"])
            for letter in typed {
                if letter.isUppercase { model.tap(.shift) }
                model.tap(.character(letter.lowercased()))
            }
            XCTAssertEqual(model.candidates.map(\.text), shown, typed)
            XCTAssertEqual(Set(model.candidates.map(\.id)).count, shown.count)
            clock += 1
            model.tap(.space)
            XCTAssertEqual(target.text, "so \(typed) ", "space never takes one")
        }
    }

    func testAcceptanceAFinishedWordIsNoCorrection() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ContractionTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let history = CorrectionHistory(file: file)
        target.field.capitalization = .none
        let model = try makeCompletingModel(corrections: CorrectionLearner(history: history) { _ in true })
        for _ in 0..<3 {
            type("tomor", model)
            clock += 1
            model.choose(try XCTUnwrap(model.candidates.first { $0.text == "tomorrow" }))
            type("is fine. ", model)
        }
        XCTAssertEqual(history.entries.map(\.input), [])
        type("tomor", model)
        XCTAssertEqual(model.candidates.first?.text, "tomor")
    }

    func testAcceptanceCompletionsDoNotKeepAWordOutOfTheField() async throws {
        let model = try makeCompletingModel()
        type("the", model)
        XCTAssertGreaterThan(model.candidates.count, 1)
        try await Task.sleep(for: .seconds(TypingModel.lettingGoPause + 0.3))
        XCTAssertEqual(target.text, "so the")
        type(" tomor", model)
        try await Task.sleep(for: .seconds(TypingModel.lettingGoPause + 0.3))
        XCTAssertEqual(target.text, "so the ", "no word yet, so there is time to look")
        try await wait("in the field") { target.text == "so the tomor" }
    }

    // MARK: - The space a pick brings

    func testAcceptanceAMarkTakesThePlaceOfTheSpaceOfAPick() throws {
        for (keys, text) in [
            (",", "tomorrow,"), (".", "tomorrow."), ("?", "tomorrow?"), (")", "tomorrow)"), ("(", "tomorrow ("), ("\"", "tomorrow \""), ("-", "tomorrow -"), ("1", "tomorrow 1"),
            (" ", "tomorrow "), (" ,", "tomorrow ,"), ("  ", "tomorrow. "), ("<,", "tomorrow,"), ("the ,", "tomorrow the ,"), (", the ", "tomorrow, the "),
        ] {
            let model = try makeCompletingModel()
            type("tomor", model)
            clock += 1
            model.choose(try XCTUnwrap(model.candidates.first { $0.text == "tomorrow" }))
            XCTAssertEqual(target.text, "so tomorrow ")
            model.tap(.numbers)
            // Two quick taps make a full stop.
            if keys == "  " { model.tap(.space); model.tap(.space) } else { type(keys, model) }
            XCTAssertEqual(target.text, "so " + text, keys)
        }
        let between: [(TypingModel) -> Void] = [{ $0.moveCursor(by: 0) }, { $0.textEdited(inserted: true) }, { $0.tap(.language) }]
        for step in between {
            let model = try makeCompletingModel()
            type("tomor", model)
            clock += 1
            model.choose(try XCTUnwrap(model.candidates.first { $0.text == "tomorrow" }))
            step(model)
            type(",", model)
            XCTAssertEqual(target.text, "so tomorrow ,")
        }
    }

    // MARK: - With a text model

    func testAcceptanceTheModelIsOnlyAskedWhatCannotBeToldHere() async throws {
        var asked: [String] = []
        let model = try makeModel(before: "so ", asked: { asked.append($0) }) { $0 == "its zebra" ? "it's zebra" : $0 == "its xylem" ? "" : $0 == "its colro" ? "its color" : "" }
        for word in ["dont", "its", "raining"] {
            type(word, model)
            try await Task.sleep(for: .milliseconds(60))
            type(" ", model)
        }
        XCTAssertEqual(asked, ["its"], "dont and its raining were clear")
        XCTAssertEqual(target.text, "so don't it's raining ")

        for (next, shown, result) in [("zebra", ["it's zebra", "zebra"], "it's zebra "), ("xylem", ["xylem"], "its xylem "), ("colro", ["color", "colro"], "its color ")] {
            asked = []
            target.text = "so "
            type("its ", model)
            type(next, model)
            try await wait("asked about both") { asked.last == "its \(next)" && !model.isAskingModel }
            XCTAssertEqual(model.candidates.map(\.text), shown)
            XCTAssertEqual(target.text, "so its ")
            type(" ", model)
            XCTAssertEqual(target.text, "so " + result)
        }

        asked = []
        target.text = "so "
        type("its ", model)
        type("color", model)
        try await wait("asked about one") { asked.last == "color" }

        type(" ", model)
        asked = []
        target.text = "so "
        for word in ["i", "monday"] {
            type(word, model)
            try await Task.sleep(for: .milliseconds(60))
            type(" ", model)
        }
        XCTAssertEqual(asked, [], "a capital needs no model")
        XCTAssertEqual(target.text, "so I Monday ")
        type("its ", model)
        type("monday", model)
        XCTAssertEqual(model.candidates.map(\.text), ["it's Monday", "Monday", "monday"])
        type(" its ", model)
        type("english", model)
        try await wait("asked about both") { asked == ["its", "its english"] || asked == ["its english"] }
    }
}
