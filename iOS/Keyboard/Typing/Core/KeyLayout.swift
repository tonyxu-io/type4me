import CoreGraphics
import Foundation

enum Key: Hashable {
    /// Lower case for letters; what it types depends on shift.
    case character(String)
    /// Separates syllables while composing: xi'an.
    case shift
    case delete
    case numbers, symbols, letters
    case language
    case emoji
    case globe
    case space
    case mic
    case enter
    /// Take the bottom row's place once recording is locked.
    case cancelRecording, finishRecording
}

/// Where every key is drawn and where it can be touched. Touch areas leave
/// no gaps: a finger between two keys gets the nearer one.
struct KeyLayout: Equatable {
    struct Placed: Equatable {
        let key: Key
        let face: CGRect
        var touch: CGRect
    }

    enum Rows: Equatable {
        case letters
        case numbers(InputLanguage)
        case symbols(InputLanguage)
        /// Only the bottom row, under the emoji panel and while recording.
        case none
    }

    enum Bottom: Equatable {
        case keys(face: Key, emojiSlot: Key, globe: Bool)
        case lockedRecording
    }

    static let rowHeight: CGFloat = 54
    static let bottomInset: CGFloat = 4
    static let faceHeight: CGFloat = 43
    static let margin: CGFloat = 3
    static let gap: CGFloat = 6
    static let sideKeyWidth: CGFloat = 45
    /// Given up to space and return, whose misses are harmless.
    static let micTouchInset: CGFloat = 3

    let size: CGSize
    let keys: [Placed]

    init(width: CGFloat, rows: Rows, bottom: Bottom) {
        let letter = (width - Self.margin * 2 - Self.gap * 9) / 10
        var lines: [[(Key, CGFloat, CGFloat)]] = []

        func evenly(_ characters: [String]) -> [(Key, CGFloat, CGFloat)] {
            let count = CGFloat(characters.count)
            let start = (width - count * letter - (count - 1) * Self.gap) / 2
            return characters.enumerated().map { index, character in
                (.character(character), start + CGFloat(index) * (letter + Self.gap), letter)
            }
        }

        /// Shift and delete at the edges, the rest filling the middle.
        func flanked(_ left: Key, _ characters: [String], keyWidth: CGFloat?) -> [(Key, CGFloat, CGFloat)] {
            let count = CGFloat(characters.count)
            // The room the letters leave beside shift, so the marks line up
            // with them on every screen.
            let sideGap = (width - Self.margin * 2 - Self.sideKeyWidth * 2 - 7 * letter - 6 * Self.gap) / 2
            let start = Self.margin + Self.sideKeyWidth + sideGap
            let each = keyWidth ?? (width - start * 2 - (count - 1) * Self.gap) / count
            return [(left, Self.margin, Self.sideKeyWidth)]
                + characters.enumerated().map { index, character in
                    (.character(character), start + CGFloat(index) * (each + Self.gap), each)
                }
                + [(.delete, width - Self.margin - Self.sideKeyWidth, Self.sideKeyWidth)]
        }

        switch rows {
        case .letters:
            lines = [evenly("qwertyuiop".map(String.init)), evenly("asdfghjkl".map(String.init)),
                     flanked(.shift, "zxcvbnm".map(String.init), keyWidth: letter)]
        case .numbers(let language):
            lines = [evenly("1234567890".map(String.init)), evenly(language.numberRow),
                     flanked(.symbols, language.numberMarks, keyWidth: nil)]
        case .symbols(let language):
            lines = [evenly("[]{}#%^*+=".map(String.init)), evenly("_\\|~<>€£¥•".map(String.init)),
                     flanked(.numbers, language.symbolMarks, keyWidth: nil)]
        case .none:
            break
        }
        lines.append(Self.bottomRow(bottom, width: width))

        size = CGSize(width: width, height: CGFloat(lines.count) * Self.rowHeight + Self.bottomInset)
        var placed: [Placed] = []
        for (row, line) in lines.enumerated() {
            let top = CGFloat(row) * Self.rowHeight
            let isLast = row == lines.count - 1
            for (index, (key, x, keyWidth)) in line.enumerated() {
                let left = index == 0 ? 0 : (line[index - 1].1 + line[index - 1].2 + x) / 2
                let right = index == line.count - 1 ? width : (x + keyWidth + line[index + 1].1) / 2
                placed.append(Placed(
                    key: key,
                    face: CGRect(x: x, y: top + (Self.rowHeight - Self.faceHeight) / 2, width: keyWidth, height: Self.faceHeight),
                    touch: CGRect(x: left, y: top, width: right - left, height: Self.rowHeight + (isLast ? Self.bottomInset : 0))
                ))
            }
        }
        if let mic = placed.firstIndex(where: { $0.key == .mic }), mic > 0, mic + 1 < placed.count {
            let inner = placed[mic].face.insetBy(dx: Self.micTouchInset, dy: 0)
            placed[mic - 1].touch.size.width = inner.minX - placed[mic - 1].touch.minX
            placed[mic + 1].touch = CGRect(
                x: inner.maxX, y: placed[mic + 1].touch.minY,
                width: placed[mic + 1].touch.maxX - inner.maxX, height: placed[mic + 1].touch.height
            )
            placed[mic].touch.origin.x = inner.minX
            placed[mic].touch.size.width = inner.width
        }
        keys = placed
    }

    /// The key under a finger; a finger just off the edge gets the nearest.
    func key(at point: CGPoint) -> Placed? {
        let inside = CGPoint(
            x: min(max(point.x, 0), size.width - 0.01),
            y: min(max(point.y, 0), size.height - 0.01)
        )
        return keys.first { $0.touch.contains(inside) }
    }

    private static func bottomRow(_ bottom: Bottom, width: CGFloat) -> [(Key, CGFloat, CGFloat)] {
        let widths: [(Key, CGFloat)]
        let flexible: Key
        switch bottom {
        case .lockedRecording:
            widths = [(.cancelRecording, 100), (.finishRecording, 0)]
            flexible = .finishRecording
        case .keys(let face, let emojiSlot, let globe):
            flexible = .space
            let sizes: (language: CGFloat, face: CGFloat, emoji: CGFloat, mic: CGFloat, enter: CGFloat) =
                globe ? (38, 36, 32, 50, 62)
                : width < 390 ? (42, 38, 36, 54, 66)
                : width < 430 ? (44, 40, 38, 56, 70)
                : (50, 46, 42, 62, 80)
            // The most used of these is at the very edge, where the thumb
            // finds it without looking.
            widths = [(.language, sizes.language)] + (globe ? [(.globe, 32)] : []) + [
                (face, sizes.face), (emojiSlot, sizes.emoji),
                (.space, 0), (.mic, sizes.mic), (.enter, sizes.enter),
            ]
        }
        let used = widths.reduce(0) { $0 + $1.1 } + gap * CGFloat(widths.count - 1) + margin * 2
        var x = margin
        return widths.map { key, fixed in
            let keyWidth = key == flexible ? width - used : fixed
            defer { x += keyWidth + gap }
            return (key, x, keyWidth)
        }
    }
}

extension InputLanguage {
    var numberRow: [String] {
        switch self {
        case .chinese: return ["-", "/", "：", "；", "（", "）", "¥", "@", "“", "”"]
        case .english: return ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]
        }
    }

    var numberMarks: [String] {
        switch self {
        case .chinese: return ["。", "，", "、", "？", "！", "."]
        case .english: return [".", ",", "?", "!", "'"]
        }
    }

    var symbolMarks: [String] {
        switch self {
        case .chinese: return ["……", "《", "》", "「", "」", "·"]
        case .english: return ["…", "&", "'", "\"", "§"]
        }
    }
}
