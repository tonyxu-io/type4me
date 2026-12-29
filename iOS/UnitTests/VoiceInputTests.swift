import XCTest

final class VoiceInputTests: XCTestCase {
    func testLiveTextSettlesOnlyWhatAnUpdateLeftAlone() {
        var live = LiveTranscript()
        live.update("今天天汽")
        XCTAssertEqual(live.settled, "")
        live.update("今天天气很好")
        XCTAssertEqual(live.settled, "今天天")
        XCTAssertEqual(live.changing, "气很好")

        // A sound level alone brings the same text again.
        live.update("今天天气很好")
        XCTAssertEqual(live.settled, "今天天")
        live.update("")
        XCTAssertEqual(live.settled, "")
    }

    func testLiveTextDoesNotSettleAGrowingWord() {
        var live = LiveTranscript()
        live.update("see you to")
        live.update("see you tomorrow")
        XCTAssertEqual(live.settled, "see you ")
    }

    func testUndoBringsBackWhatWasSaidBeforeWhatItReplaced() throws {
        let insertion = TextInsertion(text: "四点见。", replaced: "旧", spoken: "三点哦不四点见")
        XCTAssertEqual(insertion.undone.text, "三点哦不四点见")
        let next = try XCTUnwrap(insertion.undone.next)
        XCTAssertEqual(next.undone.text, "旧")
        XCTAssertNil(next.undone.next)
    }

    func testUndoTakesOneStepWhenOnlyPunctuationChanged() {
        let insertion = TextInsertion(text: "See you, then.", spoken: "see you then")
        XCTAssertEqual(insertion.undone.text, "")
        XCTAssertNil(insertion.undone.next)
    }
}
