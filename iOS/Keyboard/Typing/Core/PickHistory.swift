import Foundation

/// What the letters became: the candidate picked for them.
struct Pick: Equatable {
    /// As typed, without the marks between syllables.
    var input: String
    /// The letters of each character: h l m, or hao le ma.
    var syllables: [String]
    var phrase: String
    /// Something else came first. Taking what was first anyway says less.
    var isDeliberate = true
    /// Put together here, of a verdict in English and what came after it. That
    /// it was taken as it came doesn't make it a phrase of the user's.
    var isGuess = false
}

/// Which candidate the user picks for which letters, so that it comes first
/// the next time.
final class PickHistory {
    struct Entry: Codable, Equatable {
        var input: String
        /// Empty for a phrase with English in it.
        var syllables: [String]
        var phrase: String
        var count: Int
        /// Whether the user ever passed over the first candidate for it.
        var isDeliberate: Bool
        var lastUsed: Date
    }

    struct Match: Equatable {
        var phrase: String
        /// The letters are sure to be a way to write it. Otherwise it only
        /// counts where the dictionary offers it too.
        var isCertain: Bool
        var isDeliberate: Bool
        var uses: Int
    }

    static let maxEntries = 1_000
    static let maxMatches = 3
    static let halfLife: TimeInterval = 60 * 86_400
    /// What the same phrase written another way says about these letters.
    private static let otherSpelling = 0.5

    private let file: PrivateFile<Entry>
    private let now: () -> Date
    var onLearn: ((LearnedChange) -> Void)?

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = PrivateFile(file)
        self.now = now
    }

    /// What the user decided on, and how often.
    var counts: [(text: String, count: Int)] {
        file.refresh()
        return file.entries.filter(\.isDeliberate).map { ($0.phrase, $0.count) }
    }

    /// Chinese, English or both, as in 我在用GitHub. No numbers or addresses.
    static func isPhrase(_ text: String) -> Bool {
        text.count <= PhraseHistory.maxLength && text.contains(where: \.isLetter)
            && text.unicodeScalars.allSatisfy { $0.properties.isIdeographic || $0.isASCII && $0.properties.isAlphabetic || " '-&".unicodeScalars.contains($0) }
    }

    /// English letters aren't syllables that another spelling could share.
    static func hasSyllables(_ phrase: String) -> Bool { PhraseHistory.isChinese(phrase) }

    func record(_ pick: Pick) {
        guard !pick.isGuess, !pick.input.isEmpty, pick.phrase != pick.input, Self.isPhrase(pick.phrase) else { return }
        let syllables = Self.hasSyllables(pick.phrase) ? pick.syllables : []
        var learned: LearnedChange?
        let isSaved = file.update { entries in
            if let index = entries.firstIndex(where: { $0.input == pick.input && $0.phrase == pick.phrase }) {
                let before = entries[index]
                entries[index].count += 1
                entries[index].isDeliberate = entries[index].isDeliberate || pick.isDeliberate
                entries[index].lastUsed = now()
                learned = .pick(entries[index], before: before)
            } else {
                let new = Entry(input: pick.input, syllables: syllables, phrase: pick.phrase, count: 1, isDeliberate: pick.isDeliberate, lastUsed: now())
                entries.append(new)
                learned = .pick(new, before: nil)
            }
            if entries.count > Self.maxEntries {
                entries = Array(entries.sorted { weight($0) > weight($1) }.prefix(Self.maxEntries))
            }
        }
        if isSaved, let learned { onLearn?(learned) }
    }

    // MARK: - Taking it back

    /// However it was typed.
    func entries(for phrase: String) -> [Entry] {
        file.refresh()
        return file.entries.filter { $0.phrase == phrase }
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
            // Unless it was used again since.
            guard let before, entries[index].lastUsed == entry.lastUsed else { return }
            entries[index].isDeliberate = before.isDeliberate
            entries[index].lastUsed = before.lastUsed
        }
    }

    func remove(_ removed: [Entry]) -> Bool {
        file.update { entries in entries.removeAll { entry in removed.contains { Self.isSame($0, entry) } } }
    }

    /// One learned again in the meantime stays as it is now.
    func restore(_ removed: [Entry]) -> Bool {
        file.update { entries in entries += removed.filter { old in !entries.contains { Self.isSame($0, old) } } }
    }

    private static func isSame(_ one: Entry, _ other: Entry) -> Bool { one.input == other.input && one.phrase == other.phrase }

    // MARK: - Using

    /// Best first: picked for these very letters, then for a shorter or
    /// longer spelling of the same syllables.
    func matches(input: String, syllables: [String]) -> [Match] {
        file.refresh()
        var found: [String: (match: Match, isSame: Bool, score: Double, last: Date)] = [:]
        for entry in file.entries {
            let isSame = entry.input == input
            guard isSame || Self.spellsAlike(entry.syllables, syllables) else { continue }
            let isCertain = isSame || zip(entry.syllables, syllables).allSatisfy { $0.hasPrefix($1) }
            var total = found[entry.phrase] ?? (Match(phrase: entry.phrase, isCertain: false, isDeliberate: false, uses: 0), false, 0, .distantPast)
            total.match.isCertain = total.match.isCertain || isCertain
            total.match.isDeliberate = total.match.isDeliberate || entry.isDeliberate
            total.match.uses += entry.count
            total.isSame = total.isSame || isSame
            total.score += weight(entry) * (isSame ? 1 : Self.otherSpelling)
            total.last = max(total.last, entry.lastUsed)
            found[entry.phrase] = total
        }
        return found.values.sorted {
            if $0.isSame != $1.isSame { return $0.isSame }
            // A pick made just now evens out one made a little earlier.
            if abs($0.score - $1.score) > 0.1 { return $0.score > $1.score }
            return ($0.last, $1.match.phrase) > ($1.last, $0.match.phrase)
        }
        .prefix(Self.maxMatches).map(\.match)
    }

    /// Picks that say something about the user: those for these very letters
    /// first, then another spelling of them, a part of them, and the most used.
    func favourites(_ count: Int, for letters: String, syllables: [String], except blocked: Set<String> = []) -> [(input: String, phrase: String)] {
        file.refresh()
        let letters = letters.filter { $0 != "'" }
        func fit(_ entry: Entry) -> Int {
            if entry.input == letters { return 3 }
            if Self.spellsAlike(entry.syllables, syllables) { return 2 }
            return entry.input.count > 1 && letters.contains(entry.input) ? 1 : 0
        }
        let ranked = file.entries.filter { $0.isDeliberate && !blocked.contains($0.phrase) }.map { (entry: $0, fit: fit($0), weight: weight($0)) }
            .sorted { $0.fit != $1.fit ? $0.fit > $1.fit : ($0.weight, $1.entry.input, $1.entry.phrase) > ($1.weight, $0.entry.input, $0.entry.phrase) }
        return ranked.prefix(count).map { ($0.entry.input, $0.entry.phrase) }
    }

    /// Each syllable of one begins the other's, and both have as many.
    static func spellsAlike(_ one: [String], _ other: [String]) -> Bool {
        one.count == other.count && !one.isEmpty && zip(one, other).allSatisfy { $0.hasPrefix($1) || $1.hasPrefix($0) }
    }

    private func weight(_ entry: Entry) -> Double {
        Fading.weight(entry.count, lastUsed: entry.lastUsed, now: now(), halfLife: Self.halfLife)
    }
}
