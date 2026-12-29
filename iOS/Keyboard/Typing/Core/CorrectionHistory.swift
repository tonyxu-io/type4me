import Foundation

/// Which word the user put in place of one they had typed, so that the same
/// letters give the right one the next time. Also what they made of a
/// suggested sentence.
final class CorrectionHistory {
    struct Entry: Codable, Equatable {
        /// What was typed for the wrong word: pinyin without marks, or an
        /// English word in lower case. For a sentence, what was suggested.
        var input: String
        /// The letters of each character. Empty for an English word and for
        /// a sentence.
        var syllables: [String]
        var right: String
        var count: Int
        var lastUsed: Date

        var isWord: Bool { syllables.isEmpty }
        var isSentence: Bool { isWord && CorrectionHistory.isSentence(input) && CorrectionHistory.isSentence(right) && input != right }
    }

    static let maxEntries = 500
    static let maxMatches = 2
    static let halfLife: TimeInterval = 90 * 86_400
    /// Characters of a Chinese correction. A longer one is a sentence, which
    /// isn't typed twice.
    static let maxLength = 8
    /// Letters of an English word. Fewer may stand for anything.
    static let wordLength = 3...40

    private let file: PrivateFile<Entry>
    private let now: () -> Date
    var onLearn: ((LearnedChange) -> Void)?

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = PrivateFile(file)
        self.now = now
    }

    /// The last one corrected comes first.
    var entries: [Entry] {
        file.refresh()
        return file.entries.sorted { ($0.lastUsed, $1.input) > ($1.lastUsed, $0.input) }
    }

    // MARK: - Learning

    func record(pinyin syllables: [String], right: String) {
        guard syllables.joined().count > 1, right.count <= Self.maxLength, PhraseHistory.isChinese(right) else { return }
        record(syllables.joined(), syllables, right)
    }

    func record(word typed: String, right: String) {
        guard let (input, right) = Self.normalized(typed, right) else { return }
        record(input, [], right)
    }

    /// Changed back, the first change counts for less instead.
    func record(sentence suggested: String, right: String) {
        let new = Entry(input: suggested, syllables: [], right: right, count: 1, lastUsed: now())
        guard new.isSentence else { return }
        if entries.contains(where: { $0.input == right && $0.right == suggested }) {
            kept(right, for: right, isWord: true)
        } else {
            record(suggested, [], right)
        }
    }

    static func isSentence(_ text: String) -> Bool { text.count >= PhraseHistory.sentenceLength && PhraseHistory.isPhrase(text) }

    private func record(_ input: String, _ syllables: [String], _ right: String) {
        var learned: LearnedChange?
        let isSaved = file.update { entries in
            if let index = entries.firstIndex(where: { $0.input == input && $0.isWord == syllables.isEmpty && $0.right == right }) {
                let before = entries[index]
                entries[index].count += 1
                entries[index].lastUsed = now()
                learned = .correction(entries[index], before: before)
            } else {
                let new = Entry(input: input, syllables: syllables, right: right, count: 1, lastUsed: now())
                entries.append(new)
                learned = .correction(new, before: nil)
            }
            if entries.count > Self.maxEntries {
                entries = Array(entries.sorted { weight($0) > weight($1) }.prefix(Self.maxEntries))
            }
        }
        if isSaved, let learned { onLearn?(learned) }
    }

    /// `text` was typed with these letters and left as it is: whatever says
    /// otherwise counts for less. A misspelling may still be put right later,
    /// so it doesn't take away the first time that was done: there would
    /// never be a second.
    func kept(_ text: String, for input: String, isWord: Bool, isMisspelled: Bool = false) {
        let input = input.lowercased()
        let waits = isMisspelled && text.lowercased() == input
        func disagrees(_ entry: Entry) -> Bool {
            guard entry.input == input, entry.isWord == isWord, !waits || entry.count > 1 else { return false }
            return text != (isWord ? Self.fitted(entry.right, to: text) : entry.right)
        }
        file.refresh()
        guard file.entries.contains(where: disagrees) else { return }
        file.update { entries in
            for index in entries.indices where disagrees(entries[index]) { entries[index].count -= 1 }
            entries.removeAll { $0.count < 1 }
        }
    }

    @discardableResult
    func remove(_ removed: [Entry]) -> Bool {
        file.update { entries in entries.removeAll { entry in removed.contains { Self.isSame($0, entry) } } }
    }

    /// Takes one use away from `entry`; `before` is how it was without it.
    func undo(_ entry: Entry, before: Entry?) -> Bool {
        file.update { entries in
            guard let index = entries.firstIndex(where: { Self.isSame($0, entry) }) else { return }
            guard entries[index].count > 1 else {
                entries.remove(at: index)
                return
            }
            entries[index].count -= 1
            if let before, entries[index].lastUsed == entry.lastUsed { entries[index].lastUsed = before.lastUsed }
        }
    }

    /// One learned again in the meantime stays as it is now.
    func restore(_ removed: [Entry]) -> Bool {
        file.update { entries in entries += removed.filter { old in !entries.contains { Self.isSame($0, old) } } }
    }

    private static func isSame(_ one: Entry, _ other: Entry) -> Bool {
        one.input == other.input && one.isWord == other.isWord && one.right == other.right
    }

    // MARK: - Using

    /// Best first. The same syllables spelled longer or shorter count too,
    /// where the dictionary has the word for them.
    func matches(input: String, syllables: [String]) -> [PickHistory.Match] {
        file.refresh()
        let found = file.entries.filter { !$0.isWord && ($0.input == input || PickHistory.spellsAlike($0.syllables, syllables)) }
            .sorted {
                let same = ($0.input == input, $1.input == input)
                if same.0 != same.1 { return same.0 }
                return (weight($0), $0.lastUsed, $1.right) > (weight($1), $1.lastUsed, $0.right)
            }
        var known = Set<String>()
        return found.filter { known.insert($0.right).inserted }.prefix(Self.maxMatches)
            .map { .init(phrase: $0.right, isCertain: $0.input == input, isDeliberate: true, uses: $0.count) }
    }

    /// Corrections of words within `syllables`, none over another. The longer
    /// ones come first, then the more certain.
    func parts(of syllables: [String], excluding hidden: Set<String>) -> [(place: Range<Int>, right: String)] {
        guard syllables.count > 2 else { return [] }
        file.refresh()
        var matches: [(place: Range<Int>, entry: Entry, weight: Double)] = []
        for entry in file.entries {
            let length = entry.syllables.count
            guard (2..<syllables.count).contains(length), !hidden.contains(entry.right) else { continue }
            for start in 0...(syllables.count - length) where syllables[start] == entry.syllables[0] {
                let place = start..<start + length
                guard syllables[place].elementsEqual(entry.syllables), entry.right.count == length else { continue }
                matches.append((place, entry, weight(entry)))
            }
        }
        matches.sort {
            ($0.place.count, $0.weight, $0.entry.lastUsed, $1.entry.right) >
                ($1.place.count, $1.weight, $1.entry.lastUsed, $0.entry.right)
        }
        var found: [(place: Range<Int>, right: String)] = []
        for match in matches where !found.contains(where: { $0.place.overlaps(match.place) }) {
            found.append((match.place, match.entry.right))
        }
        return found
    }

    /// What the user makes of `suggested`.
    func sentence(for suggested: String) -> (text: String, count: Int)? {
        file.refresh()
        return file.entries.filter { $0.input == suggested && $0.isSentence }
            .max { (weight($0), $0.lastUsed) < (weight($1), $1.lastUsed) }
            .map { ($0.right, $0.count) }
    }

    /// The word for `typed`, with its capitals.
    func word(for typed: String) -> (text: String, count: Int)? {
        file.refresh()
        let input = typed.lowercased()
        guard let best = file.entries.filter({ $0.isWord && $0.input == input }).max(by: { (weight($0), $0.lastUsed) < (weight($1), $1.lastUsed) }) else { return nil }
        let text = Self.fitted(best.right, to: typed)
        return text == typed ? nil : (text, best.count)
    }

    /// Whether `letters` may still become a word that was corrected.
    func hasWord(beginning letters: String) -> Bool {
        file.refresh()
        let letters = letters.lowercased()
        return file.entries.contains { $0.isWord && $0.input.hasPrefix(letters) }
    }

    // MARK: - Words

    /// As they are kept. nil for what isn't a word, or is the same one.
    static func normalized(_ typed: String, _ right: String) -> (input: String, right: String)? {
        let input = typed.lowercased()
        var right = right.replacingOccurrences(of: "’", with: "'")
        guard wordLength.contains(input.count), input.allSatisfy({ $0.isASCII && $0.isLetter }),
              (2...wordLength.upperBound).contains(right.count), right.first != "'", right.last != "'",
              right.allSatisfy({ $0 == "'" || $0.isASCII && $0.isLetter })
        else { return nil }
        // Capitals that come from the place in the sentence.
        if isCapitalized(typed), isCapitalized(right) || isAllCapitals(typed) && isAllCapitals(right) { right = right.lowercased() }
        // So may be a single capital that was all that changed: the, The.
        if right.lowercased() == input, !right.dropFirst().contains(where: \.isUppercase) { return nil }
        return (input, right)
    }

    private static func fitted(_ right: String, to typed: String) -> String {
        guard !right.contains(where: \.isUppercase), typed.first?.isUppercase == true else { return right }
        return isAllCapitals(typed) ? right.uppercased() : right.prefix(1).uppercased() + right.dropFirst()
    }

    private static func isCapitalized(_ word: String) -> Bool {
        word.first?.isUppercase == true && (!word.dropFirst().contains(where: \.isUppercase) || isAllCapitals(word))
    }

    private static func isAllCapitals(_ word: String) -> Bool { word.count > 1 && !word.contains(where: \.isLowercase) }

    /// Letters added, left out, replaced or swapped with the next one.
    static func distance(_ one: String, _ other: String) -> Int {
        let (a, b) = (Array(one), Array(other))
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var rows = [Array(0...b.count)]
        for i in 1...a.count {
            var row = [i]
            for j in 1...b.count {
                var best = min(rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { best = min(best, rows[i - 2][j - 2] + 1) }
                row.append(best)
            }
            rows.append(row)
        }
        return rows[a.count][b.count]
    }

    private func weight(_ entry: Entry) -> Double {
        Fading.weight(entry.count, lastUsed: entry.lastUsed, now: now(), halfLife: Self.halfLife)
    }
}
