import XCTest

final class UndeliveredTextTests: XCTestCase {
    private func item(_ text: String, at date: Date = Date()) -> UndeliveredText {
        UndeliveredText(id: UUID(), text: text, reason: .fieldChanged, date: date)
    }

    func testSeveralWaitNewestFirstAndEachGoesOnce() {
        var texts = UndeliveredTexts()
        let first = item("一"), second = item("二")
        XCTAssertTrue(texts.add(first))
        XCTAssertTrue(texts.add(second))
        XCTAssertFalse(texts.add(first), "reported twice")
        XCTAssertEqual(texts.latest, second)

        XCTAssertEqual(texts.take(second.id), second)
        XCTAssertNil(texts.take(second.id), "a second tap")
        XCTAssertFalse(texts.add(second), "reported again after it was dealt with")
        XCTAssertEqual(texts.waiting, [first])
        XCTAssertFalse(texts.add(item("")))
    }

    func testOnlyAFewWaitAndNotForLong() {
        var texts = UndeliveredTexts()
        let start = Date(timeIntervalSince1970: 1_000)
        for number in 0...UndeliveredTexts.limit { texts.add(item("\(number)", at: start.addingTimeInterval(Double(number)))) }
        XCTAssertEqual(texts.waiting.map(\.text), ["5", "4", "3", "2", "1"])
        texts.dropExpired(at: start.addingTimeInterval(UndeliveredTexts.lifetime + 3))
        XCTAssertEqual(texts.waiting.map(\.text), ["5", "4"])
    }
}
