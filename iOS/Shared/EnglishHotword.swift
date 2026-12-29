import Foundation

/// The hotwords the keyboard can read among pinyin. The app copies only these
/// to it.
enum EnglishHotword {
    /// What is typed for one. nil for one that can't be used: in Chinese, with
    /// digits or signs as in an address, too short or too long.
    static func letters(of word: String) -> String? {
        let letters = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().filter { $0 != " " && $0 != "-" }
        return (3...24).contains(letters.count) && letters.allSatisfy { $0.isASCII && $0.isLetter } ? letters : nil
    }

    static func usable(_ words: [String]) -> [String] { words.filter { letters(of: $0) != nil } }
}
