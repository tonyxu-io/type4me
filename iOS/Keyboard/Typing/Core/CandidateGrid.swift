import CoreGraphics
import Foundation

/// Where the words go when all the candidates are shown: rows as high as the
/// keys, in columns that words start at, so that the eye runs down them.
struct CandidateGrid {
    typealias Candidate = PinyinComposition.Candidate

    struct Cell: Identifiable, Equatable {
        let candidate: Candidate
        /// The columns it can be touched in.
        var span: Int
        /// Two lines rather than letters too small to read.
        let lines: Int
        var id: Int { candidate.id }
    }

    struct Row: Identifiable, Equatable {
        var cells: [Cell]
        var id: Int { cells.first?.id ?? 0 }
    }

    static let columns = 4
    static let rowHeight = KeyLayout.rowHeight
    /// In the place of the four key rows.
    static let visibleRows = 4
    static let fontSize: CGFloat = 19
    /// Between the panel and the edges of the keyboard, and its two parts.
    static let margin: CGFloat = 6
    static let sideWidth: CGFloat = 56
    /// From the edge of the paper to the first column.
    static let inset: CGFloat = 6
    /// Around a word, inside its highlight.
    static let wordPadding: CGFloat = 7

    /// The width of a column on a keyboard this wide.
    static func unit(width: CGFloat) -> CGFloat {
        max(1, (width - margin * 3 - sideWidth - inset * 2) / CGFloat(columns))
    }

    /// Long words take more columns. What is left of a full row belongs to
    /// its last word, so no touch in it is lost.
    static func rows(_ candidates: [Candidate], unit: CGFloat) -> [Row] {
        var rows: [Row] = []
        var used = columns
        for candidate in candidates {
            let needed = width(of: candidate.text) + wordPadding * 2
            let wanted = max(1, Int((needed / max(unit, 1)).rounded(.up)))
            let span = min(columns, wanted)
            if used + span > columns {
                if let last = rows.indices.last { rows[last].cells[rows[last].cells.count - 1].span += columns - used }
                rows.append(Row(cells: []))
                used = 0
            }
            rows[rows.count - 1].cells.append(Cell(candidate: candidate, span: span, lines: wanted > columns ? 2 : 1))
            used += span
        }
        return rows
    }

    /// Near enough without a font: Chinese is as wide as it is high, Latin
    /// letters a little over half.
    static func width(of text: String) -> CGFloat {
        text.reduce(0) { $0 + ($1.isASCII ? 11 : fontSize) }
    }

    /// Where the list goes for the next or previous page: whole rows, and
    /// never past an end.
    static func page(from offset: CGFloat, by direction: Int, rows: Int) -> CGFloat {
        let row = Int((offset / rowHeight).rounded()) + direction * visibleRows
        return CGFloat(min(max(0, row), max(0, rows - visibleRows))) * rowHeight
    }
}
