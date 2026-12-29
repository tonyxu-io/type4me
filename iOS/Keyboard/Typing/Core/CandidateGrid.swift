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
    /// For single characters, which need no more than a finger does.
    private static let mostColumns = 6
    private static let narrowest: CGFloat = 44
    static let rowHeight = KeyLayout.rowHeight
    /// In the place of the four key rows.
    static let visibleRows = 4
    /// With the strokes in the place of the first.
    static let rowsBelowStrokes = visibleRows - 1
    static let fontSize: CGFloat = 19
    /// Between the panel and the edges of the keyboard, and its two parts.
    static let margin: CGFloat = 6
    static let sideWidth: CGFloat = 56
    /// The readings, at the left edge of the paper: wide enough for zhuang,
    /// and on the smallest phone it leaves four columns of characters.
    static let railWidth: CGFloat = 58
    /// The last one in sight is cut in half, which says that there are more.
    static let railKeyHeight: CGFloat = 48
    static let railFontSize: CGFloat = 16
    /// For two syllables on top of each other.
    static let railPairFontSize: CGFloat = 15
    /// For three.
    static let railTripleFontSize: CGFloat = 12
    /// For the longest syllables only.
    static let railMinimumScale: CGFloat = 0.75
    static let railPadding: CGFloat = 2

    static func railFontSize(lines: Int) -> CGFloat {
        switch lines {
        case ...1: railFontSize
        case 2: railPairFontSize
        default: railTripleFontSize
        }
    }

    /// From the edge of the paper to the first column.
    static let inset: CGFloat = 6
    /// Around a word, inside its highlight.
    static let wordPadding: CGFloat = 7

    /// The width of a column on a keyboard this wide.
    static func unit(width: CGFloat, columns: Int = columns, hasRail: Bool = false) -> CGFloat {
        max(1, (width - margin * 3 - sideWidth - inset * 2 - (hasRail ? railWidth : 0)) / CGFloat(columns))
    }

    /// More of them when there are only single characters: whoever looks for
    /// one of a hundred sees more of them at once. Fewer where a word of two
    /// wouldn't fit in one, as each would then take two.
    static func columns(for candidates: [Candidate], width: CGFloat, hasRail: Bool = false) -> Int {
        let room = unit(width: width, columns: 1, hasRail: hasRail)
        guard candidates.allSatisfy({ $0.text.count == 1 }) else {
            return min(columns, max(1, Int(room / (fontSize * 2 + wordPadding * 2))))
        }
        return min(mostColumns, max(columns, Int(room / narrowest)))
    }

    /// Long words take more columns. What is left of a full row belongs to
    /// its last word, so no touch in it is lost.
    static func rows(_ candidates: [Candidate], unit: CGFloat, columns: Int = columns) -> [Row] {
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
    static func page(from offset: CGFloat, by direction: Int, rows: Int, visibleRows: Int = visibleRows) -> CGFloat {
        let row = Int((offset / rowHeight).rounded()) + direction * visibleRows
        return CGFloat(min(max(0, row), max(0, rows - visibleRows))) * rowHeight
    }
}

/// What the rail says of a reading: the syllable to choose next, and only where
/// another reading begins with it too, the one that tells them apart, or two
/// where one doesn't. All of it wouldn't fit, and is the same for most.
struct ReadingLabel: Equatable {
    /// One syllable each, all of the same size. The dots say that there are
    /// others in between.
    let lines: [String]

    init(syllable: String) { lines = [syllable] }

    /// The first syllable of `reading` and those at `places`.
    private init(_ reading: [String], _ places: [Int]) {
        let all = [0] + places
        lines = all.enumerated().map { index, place in
            reading[place] + (index + 1 < all.count && all[index + 1] > place + 1 ? "…" : "")
        }
    }

    /// `titles` are syllables with spaces between, none twice, and the first is
    /// the reading in use. No two labels are the same.
    static func labels(for titles: [String]) -> [ReadingLabel] {
        let readings = titles.map { $0.split(separator: " ").map(String.init) }
        guard let current = readings.first else { return [] }
        // Short ones have no choice, so the longer ones leave these to them.
        var used = Set(readings.filter { $0.count <= 2 })
        return readings.enumerated().map { index, reading in
            let syllable = reading.first ?? ""
            let alike = readings.indices.filter { $0 != index && readings[$0].first == syllable }.map { readings[$0] }
            var label = ReadingLabel(syllable: syllable)
            // The one in use needs no more, unless another is all of its
            // beginning.
            let isPlain = index == 0 ? !alike.contains { reading.starts(with: $0) } : alike.isEmpty
            if !isPlain, reading.count == 2 {
                label = ReadingLabel(reading, [1])
            } else if !isPlain, reading.count > 2 {
                func differing(from others: [[String]]) -> [Int] {
                    reading.indices.dropFirst().filter { place in
                        others.allSatisfy { !$0.indices.contains(place) || $0[place] != reading[place] }
                    }
                }
                let places = differing(from: alike) + (current.first == syllable && index > 0 ? differing(from: [current]) : [])
                    + reading.indices.dropFirst()
                let later = reading.indices.dropFirst()
                let pairs = later.flatMap { one in later.filter { $0 > one }.map { [one, $0] } }
                // More than there are other readings, so one of them is free.
                let options = (places.map { [$0] } + pairs + [Array(later)]).map { ReadingLabel(reading, $0) }
                label = options.first { !used.contains($0.lines) } ?? options[0]
            }
            used.insert(label.lines)
            return label
        }
    }
}
