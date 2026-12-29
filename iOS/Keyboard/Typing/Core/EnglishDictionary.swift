import Foundation

/// The system's English dictionaries, as far as they can be asked. One that
/// isn't on this phone may find nothing wrong with any letters, which would
/// make a word of every slip and leave nothing to correct.
final class EnglishDictionary {
    /// Found out when the first word is looked up, which takes a moment.
    private(set) lazy var usable: [String] = {
        let wanted = preferred.filter(works)
        return wanted.isEmpty ? others().filter { $0.hasPrefix("en") && !preferred.contains($0) }.filter(works) : wanted
    }()

    private let preferred: [String]
    private let others: () -> [String]
    private let isMisspelled: (_ word: String, _ language: String) -> Bool
    private static let wrong = ["recieve", "wrnog", "qzvkxj"], right = "receive"

    /// `others` are asked only where none of the `preferred` can be.
    init(_ preferred: [String], others: @escaping () -> [String] = { [] }, isMisspelled: @escaping (_ word: String, _ language: String) -> Bool) {
        self.preferred = preferred
        self.others = others
        self.isMisspelled = isMisspelled
    }

    /// Without any dictionary everything may be a word, so that only what is
    /// known to be misspelled is changed.
    func isWord(_ word: String) -> Bool {
        usable.isEmpty || usable.contains { !isMisspelled(word, $0) }
    }

    private func works(_ language: String) -> Bool {
        Self.wrong.contains { isMisspelled($0, language) } && !isMisspelled(Self.right, language)
    }
}
