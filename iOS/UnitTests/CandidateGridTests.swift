import XCTest

final class CandidateGridTests: XCTestCase {
    /// iPhone widths in portrait: Display Zoom, SE, 17, 17 Pro Max.
    private let widths: [CGFloat] = [320, 375, 402, 440]

    private func candidates(_ texts: [String]) -> [PinyinComposition.Candidate] {
        texts.enumerated().map { .init(id: $0.offset, text: $0.element) }
    }

    private func spans(_ texts: [String], width: CGFloat = 402) -> [[Int]] {
        CandidateGrid.rows(candidates(texts), unit: CandidateGrid.unit(width: width)).map { $0.cells.map(\.span) }
    }

    func testEveryWordIsKeptInOrderAndEasyToTouch() {
        let texts = ["你好", "你", "呢", "你好吗", "good morning", "尼", "今天下午三点开会", "拟", "泥", "你们好", "妮"]
        for width in widths {
            let unit = CandidateGrid.unit(width: width)
            let rows = CandidateGrid.rows(candidates(texts), unit: unit)
            XCTAssertEqual(rows.flatMap(\.cells).map(\.candidate.text), texts, "\(width)")
            XCTAssertGreaterThanOrEqual(unit, 44, "\(width)")
            XCTAssertEqual(
                unit * CGFloat(CandidateGrid.columns) + CandidateGrid.inset * 2 + CandidateGrid.margin * 3 + CandidateGrid.sideWidth,
                width, accuracy: 0.01, "fills the keyboard"
            )
            for row in rows.dropLast() {
                XCTAssertEqual(row.cells.map(\.span).reduce(0, +), CandidateGrid.columns, "no gap that ignores a touch, \(width)")
            }
        }
    }

    func testThreeCharactersFitOneColumnFromTheSmallestPhoneUp() {
        XCTAssertEqual(spans(["你好吗", "你们好", "你好啊", "你好呀"], width: 375), [[1, 1, 1, 1]])
        XCTAssertEqual(spans(["你好吗", "你们好"], width: 320), [[2, 2]], "zoomed, they take two")
    }

    func testOnlyAFullRowGivesItsRestToTheLastWord() {
        XCTAssertEqual(spans(["你", "呢", "今天下午三点开会", "尼"]), [[1, 3], [3, 1]])
        XCTAssertEqual(spans(["你", "呢"]), [[1, 1]], "more may still come")
    }

    func testASentenceTooLongForARowTakesTwoLines() {
        let texts = ["明天下午三点我们在公司楼下见面然后一起去", "你好"]
        let rows = CandidateGrid.rows(candidates(texts), unit: CandidateGrid.unit(width: 402))
        XCTAssertEqual(rows.map { $0.cells.map(\.lines) }, [[2], [1]])
        XCTAssertEqual(rows[0].cells[0].span, CandidateGrid.columns)
    }

    func testPagesShowEveryRowOnceAndStopAtTheEnds() {
        let row = CandidateGrid.rowHeight
        XCTAssertEqual(CandidateGrid.page(from: 0, by: 1, rows: 10), 4 * row)
        XCTAssertEqual(CandidateGrid.page(from: 4 * row, by: 1, rows: 10), 6 * row, "the last page is full")
        XCTAssertEqual(CandidateGrid.page(from: 6 * row, by: 1, rows: 10), 6 * row)
        XCTAssertEqual(CandidateGrid.page(from: 2 * row, by: -1, rows: 10), 0)
        XCTAssertEqual(CandidateGrid.page(from: 0, by: -1, rows: 10), 0)
        XCTAssertEqual(CandidateGrid.page(from: 0, by: 1, rows: 3), 0, "nothing to turn to")
        XCTAssertEqual(CandidateGrid.page(from: 1.4 * row, by: 1, rows: 10), 5 * row, "stops on a row after a drag")
    }
}
