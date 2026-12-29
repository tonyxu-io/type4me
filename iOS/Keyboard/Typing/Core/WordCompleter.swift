import Foundation

/// Finishes the English word being typed, from the common words and the user's
/// own. Only ever an offer: space never takes one.
struct WordCompleter {
    private static let maxShown = 3
    /// Two letters begin too many words for any but the likeliest.
    private static let minLetters = 2, minForOthers = 3
    /// One more letter is typed sooner than a word is found in the bar.
    private static let minSaved = 2

    private struct Entry {
        let letters: String
        let text: String
        /// Lower comes first.
        let rank: Int
    }

    /// The most common words are ranked by their place among themselves.
    private static let own = 1_000, contraction = 1_001, common = 1_002, name = 1_003

    private let hotwords: [Entry]

    init(names: EnglishNames = .builtIn) {
        hotwords = names.known.filter { EnglishNames.names[$0.key] != $0.value }.map { Entry(letters: $0.key, text: $0.value, rank: Self.own) }
    }

    /// The likeliest first, and the shorter of two that are as likely.
    func completions(of typed: String, allowed: (String) -> Bool = { _ in true }) -> [String] {
        let isUpper = typed.allSatisfy(\.isUppercase)
        guard typed.count >= Self.minLetters, typed.allSatisfy({ $0.isASCII && $0.isLetter }), isUpper || typed.dropFirst().allSatisfy(\.isLowercase) else { return [] }
        let letters = typed.lowercased()
        let found = (hotwords.filter { $0.letters.hasPrefix(letters) } + Self.entries(beginning: letters)).filter {
            $0.text.count >= letters.count + Self.minSaved && (letters.count >= Self.minForOthers || $0.rank <= Self.own)
        }.sorted { ($0.rank, $0.letters.count, $0.letters) < ($1.rank, $1.letters.count, $1.letters) }
        var shown: [String] = []
        for entry in found where shown.count < Self.maxShown {
            let text = Self.fitted(entry.text, isUpper: isUpper, isCapital: typed.first?.isUppercase == true)
            if !shown.contains(text), allowed(text) { shown.append(text) }
        }
        return shown
    }

    /// iPhone and BCD Tofu House keep the capitals they have.
    private static func fitted(_ text: String, isUpper: Bool, isCapital: Bool) -> String {
        guard !text.dropFirst().contains(where: \.isUppercase) else { return text }
        return isUpper ? text.uppercased() : isCapital ? text.prefix(1).uppercased() + text.dropFirst() : text
    }

    private static func entries(beginning letters: String) -> ArraySlice<Entry> {
        var low = all.startIndex, high = all.endIndex
        while low < high {
            let middle = (low + high) / 2
            if all[middle].letters < letters { low = middle + 1 } else { high = middle }
        }
        return all[low...].prefix { $0.letters.hasPrefix(letters) }
    }

    /// In the order of the alphabet.
    private static let all: [Entry] = {
        var entries: [String: Entry] = [:]
        func add(_ text: String, _ letters: String, _ rank: Int) {
            if entries[letters] == nil { entries[letters] = Entry(letters: letters, text: text, rank: rank) }
        }
        for (place, word) in CommonWords.most.enumerated() { add(word, word, place) }
        for (letters, text) in Contractions.certain { add(text, letters, contraction) }
        for word in EnglishCapitals.words { add(word, word.lowercased(), common) }
        for word in CommonWords.many where !unwelcome.contains(word) { add(word, word, common) }
        for (letters, text) in EnglishNames.names { add(text, letters, name) }
        return entries.values.sorted { $0.letters < $1.letters }
    }()

    /// Nobody wants to see these for the start of another word.
    private static let unwelcome: Set<String> = ["cancer", "death", "disease", "stupid", "horrible", "terrible"]
}
