import XCTest

/// What a pasted list adds to the hotwords, and the counts shown before it does.
@MainActor
final class HotwordPasteTests: XCTestCase {
    private var language: AppLanguage?

    override func setUp() async throws { language = AppLanguage.override }
    override func tearDown() async throws { AppLanguage.override = language }

    private func check(_ text: String, existing: [String] = [], new: [String], skipped: Int, line: UInt = #line) {
        let paste = HotwordPaste(text, existing: existing)
        XCTAssertEqual(paste.new, new, line: line)
        XCTAssertEqual(paste.skipped, skipped, line: line)
    }

    func testNewWordsKeepTheirOrderAndFirstSpelling() {
        check("Claude Code\nkubernetes\nclaude code\n多邻国\nCLAUDE CODE", existing: ["Kubernetes", "SwiftUI"],
              new: ["Claude Code", "多邻国"], skipped: 3)
    }

    func testLinesAreTrimmedAndBlankOnesNotCounted() {
        check("\n  Type4Me \t\n\n \u{3000}\n\u{3000}热词\u{3000}\n type4me\n\n", new: ["Type4Me", "热词"], skipped: 1)
        check(" \n\t\n\u{3000}\n", existing: ["Type4Me"], new: [], skipped: 0)
        check("", new: [], skipped: 0)
    }

    func testOnlyLineBreaksSeparateWords() {
        check("a, b\r\nc d\re、f\n\r\nA, B", new: ["a, b", "c d", "e、f"], skipped: 1)
    }

    func testEverythingAlreadyThere() {
        let paste = HotwordPaste("KUBERNETES\nswiftui\nSwiftUI\n", existing: ["Kubernetes", "SwiftUI"])
        XCTAssertEqual(paste.new, [])
        XCTAssertEqual(paste.skipped, 3)
        XCTAssertFalse(paste.isBlank)
        AppLanguage.override = .zh
        XCTAssertEqual([paste.headline, paste.detail, paste.actionTitle], ["没有新热词", "跳过 3 行，都已经在列表里", "添加"])
        AppLanguage.override = .en
        XCTAssertEqual([paste.headline, paste.detail, paste.actionTitle], ["No new hotwords", "3 lines skipped, all already in your list", "Add"])
    }

    func testCountsReadRightInBothLanguages() {
        let many = HotwordPaste("a\nb\nc\nA\nB", existing: [])
        let one = HotwordPaste("a\nb", existing: ["B"])
        AppLanguage.override = .zh
        XCTAssertEqual([many.headline, many.detail, many.actionTitle], ["3 个新热词", "跳过 2 行重复", "添加 3 个热词"])
        AppLanguage.override = .en
        XCTAssertEqual([many.headline, many.detail, many.actionTitle], ["3 new hotwords", "2 duplicate lines skipped", "Add 3 Hotwords"])
        XCTAssertEqual([one.headline, one.detail, one.actionTitle], ["1 new hotword", "1 duplicate line skipped", "Add 1 Hotword"])
    }
}
