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

    func testSinglesFillTheWidthAndPageBelowTheStrokes() {
        let singles = candidates(Array(repeating: "你", count: 48))
        for width in widths {
            let columns = CandidateGrid.columns(for: singles, width: width)
            let unit = CandidateGrid.unit(width: width, columns: columns)
            XCTAssertEqual(columns, width == 320 ? 5 : 6)
            XCTAssertGreaterThanOrEqual(unit, 44)
            let rows = CandidateGrid.rows(singles, unit: unit, columns: columns)
            XCTAssertEqual(rows.first?.cells.count, columns)
            XCTAssertEqual(rows.flatMap(\.cells).map(\.candidate), singles)
        }
        XCTAssertEqual(CandidateGrid.columns(for: candidates(["你", "你好"]), width: 402), 4)
        let row = CandidateGrid.rowHeight
        let visible = CandidateGrid.rowsBelowStrokes
        XCTAssertEqual(CandidateGrid.page(from: 0, by: 1, rows: 8, visibleRows: visible), 3 * row)
        XCTAssertEqual(CandidateGrid.page(from: 3 * row, by: 1, rows: 8, visibleRows: visible), 5 * row)
        XCTAssertEqual(CandidateGrid.page(from: 5 * row, by: -1, rows: 8, visibleRows: visible), 2 * row)
    }

    func testTheRailLeavesRoomForWordsThatAreEasyToTouch() {
        for width in widths {
            let unit = CandidateGrid.unit(width: width, hasRail: true)
            XCTAssertEqual(CandidateGrid.unit(width: width) - unit, CandidateGrid.railWidth / CGFloat(CandidateGrid.columns), accuracy: 0.01)
            let singles = candidates(Array(repeating: "你", count: 12))
            let columns = CandidateGrid.columns(for: singles, width: width, hasRail: true)
            XCTAssertGreaterThanOrEqual(CandidateGrid.unit(width: width, columns: columns, hasRail: true), 44, "\(width)")
        }
    }

    func testWordsOfTwoFitAColumnBesideTheRail() {
        let words = candidates(["一下", "以下", "异象", "一线", "胰腺", "遗像", "移项"])
        for width in widths {
            let columns = CandidateGrid.columns(for: words, width: width, hasRail: true)
            let unit = CandidateGrid.unit(width: width, columns: columns, hasRail: true)
            XCTAssertEqual(columns, width == 320 ? 3 : 4)
            XCTAssertEqual(CandidateGrid.rows(words, unit: unit, columns: columns).first?.cells.count, columns, "\(width)")
        }
    }

    func testTheRailShowsThatItGoesOnAndIsEasyToTouch() {
        XCTAssertGreaterThanOrEqual(CandidateGrid.railKeyHeight, 44)
        for rows in [CandidateGrid.visibleRows, CandidateGrid.rowsBelowStrokes] {
            let keys = CGFloat(rows) * CandidateGrid.rowHeight / CandidateGrid.railKeyHeight
            XCTAssertTrue((0.3...0.7).contains(keys.truncatingRemainder(dividingBy: 1)), "\(keys) keys: the last one is cut")
        }
    }

    /// Every syllable there is, also as the first of two lines.
    func testNoSyllableIsCutOffInTheRail() throws {
        let room = CandidateGrid.railWidth - CandidateGrid.railPadding * 2
        // SF Pro, semibold, in thousandths of the size and rounded up.
        let wide: [Character: CGFloat] = ["i": 270, "l": 270, "r": 390, "t": 370, "f": 370, "j": 270, "m": 890, "w": 800, "…": 860]
        func width(_ text: String, _ size: CGFloat) -> CGFloat { text.reduce(0) { $0 + (wide[$1] ?? 610) } * size / 1_000 }
        let spellings = try XCTUnwrap(AOSPPinyinDecoder.shared).spellings
        XCTAssertTrue(spellings.contains("zhuang"))
        for syllable in spellings {
            for (text, size) in [(syllable, CandidateGrid.railFontSize(lines: 1)), (syllable + "…", CandidateGrid.railFontSize(lines: 2)), (syllable + "…", CandidateGrid.railFontSize(lines: 3))] {
                XCTAssertLessThanOrEqual(width(text, size) * CandidateGrid.railMinimumScale, room, text)
            }
        }
    }

    private func labels(_ titles: String...) -> [String] { ReadingLabel.labels(for: titles).map { $0.lines.joined(separator: "/") } }

    func testAReadingIsCalledByWhatTellsItApart() {
        XCTAssertEqual(labels("ce shi yi xia", "che shi yi xia", "e shi yi xia"), ["ce", "che", "e"])
        XCTAssertEqual(labels("ce shi yi xia", "ce shi yi xian", "che shi yi xia"), ["ce", "ce…/xian", "che"])
        XCTAssertEqual(labels("dan ai", "da nao", "dao nai", "da bai"), ["dan", "da/nao", "dao", "da/bai"])
        XCTAssertEqual(labels("wo men ming", "ni men ming", "ni men min"), ["wo", "ni…/ming", "ni…/min"])
        XCTAssertEqual(labels("xia n", "xia", "xian"), ["xia/n", "xia", "xian"], "one is the beginning of the other")
        XCTAssertEqual(labels("yu"), ["yu"])
        XCTAssertEqual(labels(), [])
    }

    func testNoTwoReadingsAreCalledTheSame() {
        let titles = ["a b c", "a b d", "a e c", "a e d", "a e", "a", "f b c", "f e c"]
        let labels = ReadingLabel.labels(for: titles).map(\.lines)
        XCTAssertEqual(Set(labels).count, titles.count, "\(labels)")
        // Whichever is in use. Two syllables on one line are cut off.
        for first in titles {
            let all = ReadingLabel.labels(for: [first] + titles.filter { $0 != first }).map(\.lines)
            XCTAssertEqual(Set(all).count, titles.count, "\(all)")
            for lines in all {
                XCTAssertFalse(lines.joined().contains(" "), "\(lines)")
                XCTAssertLessThanOrEqual(CGFloat(lines.count) * CandidateGrid.railFontSize(lines: lines.count) * 1.2, CandidateGrid.railKeyHeight, "\(lines)")
            }
        }
        XCTAssertEqual(self.labels("a b c", "a b d", "a e c", "a e d").last, "a/e/d")
    }

    func testFirstStrokeLabelsFollowTheInterfaceLanguage() {
        let saved = AppLanguage.override
        defer { AppLanguage.override = saved }
        AppLanguage.override = .zh
        XCTAssertEqual(FirstStroke.allCases.map(\.name), ["横", "竖", "撇", "点", "折"])
        AppLanguage.override = .en
        XCTAssertEqual(FirstStroke.allCases.map(\.name), ["Horizontal", "Vertical", "Left-falling", "Dot", "Turning"])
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
