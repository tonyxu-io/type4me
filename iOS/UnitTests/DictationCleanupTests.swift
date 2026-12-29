import XCTest

/// Coming from the mode picker: nothing the user wrote is lost, and nothing
/// more is sent because of the update.
final class DictationCleanupTests: XCTestCase {
    private static let keys = [
        "modes.v1", "selectedMode", "dictationCleanup", "simplifiedKeyboardNotice", "translationTarget",
        "keyboardRankingConsent", "keyboardAssistConsent", "keyboardAssistIsSeparate",
        "intelliSenseContext",
    ]
    private var saved: [String: Any] = [:]
    private var defaults: UserDefaults { SharedContainer.defaults! }
    private let own = ModeDefinition(id: "my-notes", kind: .custom, name: "周报", prompt: "整理成周报：{text}", onKeyboard: true)

    override func setUp() {
        super.setUp()
        for key in Self.keys {
            saved[key] = defaults.object(forKey: key)
            defaults.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in Self.keys {
            if let value = saved[key] { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    private func leaveOn(_ mode: String?) {
        for key in Self.keys { defaults.removeObject(forKey: key) }
        ModeLibrary.all = ModeLibrary.defaults + [own]
        defaults.set(mode, forKey: "selectedMode")
    }

    func testEveryModeHasItsCounterpart() {
        let cases: [(String?, DictationCleanup, DictationMode, Bool)] = [
            ("quick", .raw, .quick, false),
            ("intelliSense", .smart, .intelliSense, false),
            ("formalWriting", .smart, .intelliSense, true),
            ("translateEnglish", .smart, .intelliSense, true),
            ("agentMode", .smart, .intelliSense, true),
            ("my-notes", .custom("my-notes"), DictationMode(own), false),
            (nil, .smart, .intelliSense, false),
            ("deleted-long-ago", .smart, .intelliSense, false),
        ]
        for (old, cleanup, mode, notice) in cases {
            leaveOn(old)
            XCTAssertEqual(SharedSettings.dictationCleanup, cleanup, old ?? "never chosen")
            XCTAssertEqual(SharedSettings.dictationCleanup.mode, mode, old ?? "never chosen")
            XCTAssertEqual(SharedSettings.awaitsSimplifiedNotice, notice, old ?? "never chosen")
            XCTAssertEqual(defaults.string(forKey: "selectedMode"), old, "left for an earlier version")
        }
    }

    func testARewrittenPolishGoesOn() {
        leaveOn("formalWriting")
        var modes = ModeLibrary.all
        modes[modes.firstIndex { $0.id == "formalWriting" }!].prompt = "写得像公告：{text}"
        ModeLibrary.all = modes
        defaults.set("formalWriting", forKey: "selectedMode")
        XCTAssertEqual(SharedSettings.dictationCleanup.mode, .formalWriting)
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice, "it does what it did before")
        XCTAssertEqual(DictationCleanup.choices, [.smart, .raw, .custom("formalWriting"), .custom("my-notes")])
        XCTAssertEqual(SharedSettings.dictationCleanup.title, DictationMode.formalWriting.title)
    }

    func testTheNoticeComesOnce() {
        leaveOn("translateEnglish")
        SharedSettings.confirmSimplifiedNotice()
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice)

        leaveOn("translateEnglish")
        SharedSettings.dictationCleanup = .raw
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice, "they have found the setting")
        XCTAssertEqual(SharedSettings.dictationCleanup.mode, .quick)
    }

    /// Importing the Mac's own Voice Polish must not switch dictation to it.
    func testALibraryChangedLaterDoesNotChangeDictation() {
        leaveOn("formalWriting")
        SharedSettings.convertSelectedModeIfNeeded()
        XCTAssertTrue(SharedSettings.awaitsSimplifiedNotice, "converting tells the user nothing")
        ModeLibrary.all = ModeLibrary.all.map {
            var mode = $0
            if mode.id == "formalWriting" { mode.prompt = "写得像公告：{text}" }
            return mode
        }
        XCTAssertEqual(SharedSettings.dictationCleanup, .smart)
        XCTAssertTrue(SharedSettings.awaitsSimplifiedNotice)
        SharedSettings.confirmSimplifiedNotice()
        SharedSettings.convertSelectedModeIfNeeded()
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice)
        XCTAssertEqual(SharedSettings.dictationCleanup, .smart)
    }

    func testConvertingKeepsWhatWasSettled() {
        leaveOn("translateEnglish")
        SharedSettings.confirmSimplifiedNotice()
        SharedSettings.convertSelectedModeIfNeeded()
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice, "told by the keyboard, before the app was opened")

        leaveOn("translateEnglish")
        SharedSettings.convertSelectedModeIfNeeded()
        SharedSettings.dictationCleanup = .raw
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice, "they have found the setting")
        SharedSettings.convertSelectedModeIfNeeded()
        XCTAssertEqual(SharedSettings.dictationCleanup, .raw)

        leaveOn("quick")
        SharedSettings.convertSelectedModeIfNeeded()
        XCTAssertEqual(SharedSettings.dictationCleanup, .raw)
        XCTAssertFalse(SharedSettings.awaitsSimplifiedNotice)
    }

    func testACorrectionSendsNothingAroundItBeforeTheNotice() {
        func request() -> CorrectionRequest {
            CorrectionRequest(selected: "会议", textBefore: String(repeating: "前", count: 301), textAfter: String(repeating: "后", count: 101), attempts: ["汇议"])
        }
        let bare = CorrectionRequest(selected: "会议", attempts: ["汇议"])
        for converts in [false, true] {
            leaveOn("translateEnglish")
            if converts { SharedSettings.convertSelectedModeIfNeeded() }
            XCTAssertEqual(request(), bare)
            SharedSettings.confirmSimplifiedNotice()
            XCTAssertEqual(request(), CorrectionRequest(
                before: String(repeating: "前", count: 300), selected: "会议", after: String(repeating: "后", count: 100), attempts: ["汇议"]
            ))
        }
        defaults.set(false, forKey: "intelliSenseContext")
        XCTAssertEqual(request(), bare, "Field Context is off")
    }

    func testADeletedModeGoesBackToSmartCleanup() {
        leaveOn("quick")
        SharedSettings.dictationCleanup = .custom("my-notes")
        XCTAssertEqual(SharedSettings.dictationCleanup.mode.rawValue, "my-notes")
        ModeLibrary.all = ModeLibrary.defaults
        XCTAssertEqual(SharedSettings.dictationCleanup.mode, .intelliSense)
        XCTAssertEqual(DictationCleanup.choices, [.smart, .raw])
    }

    func testTranslateKeepsItsLanguage() {
        leaveOn("quick")
        XCTAssertEqual(SharedSettings.translationTarget, .english)
        ModeLibrary.all = ModeLibrary.all.map {
            var mode = $0
            if mode.kind == .translation { mode.targetLanguage = TranslationLanguage.japanese.rawValue }
            return mode
        }
        XCTAssertEqual(SharedSettings.translationTarget, .japanese)
        SharedSettings.translationTarget = .french
        XCTAssertEqual(SharedSettings.translationTarget, .french)
    }

    // MARK: - AI Assist's own agreement

    private func key(_ version: Int, _ service: String = "openai") -> String { "typing:\(version):\(service)@https://api.example.com" }

    func testAssistKeepsWhatWasAgreedToAndNothingMore() {
        let keys: Set<String> = ["asr:volcano", key(2), key(5)]
        let assist = TypingConsent.assist(from: keys)
        XCTAssertEqual(assist, [key(5)], "the first notices named none of it")
        let service = TypingConsent.key(provider: "openai", baseURL: "https://api.example.com")
        let standing = TypingConsent.standing(in: assist, for: .service(service))
        XCTAssertTrue(TypingConsent.allows(standing, service, .rewriting))
        XCTAssertTrue(TypingConsent.allows(standing, service, .replying))
        XCTAssertFalse(TypingConsent.allows(standing, service, .commanding))
        XCTAssertNil(TypingConsent.standing(in: assist, for: .service(key(7, "other"))))
    }

    /// The keyboard may come up before the app was opened after the update.
    func testTheKeyboardGoesByTheOldAgreementUntilTheAppSeparatesThem() {
        SharedSettings.keyboardRankingConsent = key(7)
        XCTAssertEqual(SharedSettings.keyboardAssistConsent, key(7))
        SharedSettings.keyboardAssistConsent = nil
        XCTAssertNil(SharedSettings.keyboardAssistConsent, "withdrawn alone")
        XCTAssertEqual(SharedSettings.keyboardRankingConsent, key(7))
        SharedSettings.keyboardAssistConsent = key(7)
        SharedSettings.keyboardRankingConsent = nil
        XCTAssertEqual(SharedSettings.keyboardAssistConsent, key(7), "and it stands alone")
    }
}
