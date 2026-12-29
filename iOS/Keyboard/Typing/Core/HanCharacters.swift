import Foundation

/// The stroke a character begins with, by the five kinds children learn.
enum FirstStroke: UInt8, CaseIterable {
    case horizontal = 1, vertical, leftFalling, dot, turning

    var symbol: String {
        switch self {
        case .horizontal: "一"
        case .vertical: "丨"
        case .leftFalling: "丿"
        case .dot: "丶"
        case .turning: "乛"
        }
    }

    var name: String {
        switch self {
        case .horizontal: L("横", "Horizontal")
        case .vertical: L("竖", "Vertical")
        case .leftFalling: L("撇", "Left-falling")
        case .dot: L("点", "Dot")
        case .turning: L("折", "Turning")
        }
    }
}

/// What the dictionary doesn't say about single characters. See
/// PinyinEngine/tools/make_characters.py for the table.
enum HanCharacters {
    private static let first: UInt32 = 0x4E00
    private static let table: [UInt8] = Bundle(for: AOSPPinyinDecoder.self)
        .url(forResource: "characters", withExtension: "txt")
        .flatMap { try? Data(contentsOf: $0) }
        .map { [UInt8]($0) } ?? []

    /// A single character that everyday simplified Chinese does without:
    /// 與, 俁. False for words and for what the table doesn't know.
    static func isRare(_ text: String) -> Bool {
        guard let entry = entry(text) else { return false }
        return entry >= UInt8(ascii: "a") || entry == UInt8(ascii: "-")
    }

    static func firstStroke(_ text: String) -> FirstStroke? {
        guard let entry = entry(text) else { return nil }
        let start = entry >= UInt8(ascii: "a") ? UInt8(ascii: "a") : UInt8(ascii: "1")
        return entry < start ? nil : FirstStroke(rawValue: entry - start + 1)
    }

    private static func entry(_ text: String) -> UInt8? {
        let scalars = text.unicodeScalars
        guard let scalar = scalars.first, scalars.count == 1, scalar.value >= first else { return nil }
        let place = Int(scalar.value - first)
        return table.indices.contains(place) ? table[place] : nil
    }
}
