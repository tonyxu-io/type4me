import Foundation

/// What the keyboard's language key is set to. Dictation follows it, in the
/// keyboard and in the app.
enum InputLanguage: String, Codable, Sendable {
    case chinese, english

    /// Whether `text` is clearly in the other language. Names and terms from
    /// the other language don't count; a Chinese character weighs about as
    /// much as a word.
    func isContradicted(by text: String) -> Bool {
        var ideographs = 0
        var words = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x41...0x5A, 0x61...0x7A:
                if !inWord { words += 1 }
                inWord = true
            case 0x3400...0x4DBF, 0x4E00...0x9FFF:
                ideographs += 1
                inWord = false
            case 0x27, 0x2019:
                break
            default:
                inWord = false
            }
        }
        switch self {
        case .english: return ideographs > words
        case .chinese: return words >= 3 && ideographs * 2 < words
        }
    }
}
