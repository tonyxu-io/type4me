import XCTest

/// What a quick phrase turns into when it goes into the field.
@MainActor
final class QuickPhraseTests: XCTestCase {
    private var language: AppLanguage?

    override func setUp() async throws { language = AppLanguage.override }
    override func tearDown() async throws { AppLanguage.override = language }

    /// 24 December 2026, 14:05 in Shanghai: a Thursday.
    private func fill(_ phrase: String, address: String = "", zone: String = "Asia/Shanghai") -> String? {
        QuickPhrase.fill(phrase, with: .init(address: address, now: Date(timeIntervalSince1970: 1_798_092_300), timeZone: TimeZone(identifier: zone)!))
    }

    func testPlacesAreFilledInTheLanguageOfThePhrase() {
        AppLanguage.override = .en
        XCTAssertEqual(fill("今天是{日期}，{星期}，现在{时间}"), "今天是2026年12月24日，星期四，现在14:05")
        XCTAssertEqual(fill("今天是{date}"), "今天是2026年12月24日", "either name works")
        AppLanguage.override = .zh
        XCTAssertEqual(fill("Report for {weekday}, {date}, {time}"), "Report for Thursday, December 24, 2026, 2:05 PM")
        XCTAssertEqual(fill("Report for {日期}"), "Report for December 24, 2026")
        XCTAssertEqual(fill("{日期}"), "2026年12月24日", "nothing to go by but the interface")
        AppLanguage.override = .en
        XCTAssertEqual(fill("{日期}"), "December 24, 2026")
        XCTAssertEqual(fill("{date}", zone: "Pacific/Kiritimati"), "December 24, 2026")
        XCTAssertEqual(fill("{time}", zone: "America/New_York"), "1:05 AM")
    }

    func testAPlaceForTheAddressIsNeverLeftOpen() {
        XCTAssertNil(fill("请寄到{地址}"))
        XCTAssertNil(fill("{Address}", address: " \n "))
        XCTAssertEqual(fill("请寄到{地址}，谢谢", address: " 示例路 1 号\n"), "请寄到示例路 1 号，谢谢")
        XCTAssertEqual(fill("Send it to { address }.", address: "1 Example St"), "Send it to 1 Example St.")
        XCTAssertEqual(fill("｛地址｝", address: "{date}"), "{date}", "what is filled in isn't read again")
        XCTAssertEqual(fill("不用地址"), "不用地址")
    }

    func testOtherBracesAreJustText() {
        for text in ["{}", "{name}", "{date", "date}", "a { b } c", "{{", "}{"] { XCTAssertEqual(fill(text), text) }
        XCTAssertEqual(fill("{{date}}"), "{December 24, 2026}".replacingOccurrences(of: "December 24, 2026", with: fill("{date}")!))
        XCTAssertEqual(fill("{x{time}, ok"), "{x2:05 PM, ok")
    }

    func testWhatIsKept() {
        XCTAssertEqual(QuickPhrase.clean("  第一行\n第二行 \n"), "第一行\n第二行")
        XCTAssertNil(QuickPhrase.clean(" \n"))
        XCTAssertNotNil(QuickPhrase.clean(String(repeating: "字", count: 500)))
        XCTAssertNil(QuickPhrase.clean(String(repeating: "字", count: 501)))
        XCTAssertTrue(QuickPhrase.uses(.address, in: "到 {address}"))
        XCTAssertFalse(QuickPhrase.uses(.address, in: "到 address"))
        for variable in QuickPhrase.Variable.allCases { XCTAssertTrue(QuickPhrase.uses(variable, in: variable.placeholder)) }
    }
}
