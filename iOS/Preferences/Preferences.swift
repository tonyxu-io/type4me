import Foundation

/// What a preference file carries from one iPhone to another.
enum PreferenceSection: String, CaseIterable, Identifiable, Sendable {
    case hotwords, quickPhrases, fuzzyPinyin, picks, corrections, phrases, sentences, blocked

    var id: String { rawValue }
}

struct Preferences: Equatable {
    var hotwords: [String] = []
    /// Without the user's address, only the place for it.
    var quickPhrases: [String] = []
    var fuzzy: FuzzyPairs = []
    var picks: [PickHistory.Entry] = []
    var corrections: [CorrectionHistory.Entry] = []
    var phrases: [PhraseHistory.Entry] = []
    var sentences: [TypedTextHistory.Entry] = []
    var blocked: [BlockedWords.Entry] = []

    func count(_ section: PreferenceSection) -> Int {
        switch section {
        case .hotwords: return hotwords.count
        case .quickPhrases: return quickPhrases.count
        case .fuzzyPinyin: return fuzzy.count
        case .picks: return picks.count
        case .corrections: return corrections.count
        case .phrases: return phrases.count
        case .sentences: return sentences.count
        case .blocked: return blocked.count
        }
    }

    func only(_ sections: Set<PreferenceSection>) -> Preferences {
        Preferences(
            hotwords: sections.contains(.hotwords) ? hotwords : [],
            quickPhrases: sections.contains(.quickPhrases) ? quickPhrases : [],
            fuzzy: sections.contains(.fuzzyPinyin) ? fuzzy : [],
            picks: sections.contains(.picks) ? picks : [],
            corrections: sections.contains(.corrections) ? corrections : [],
            phrases: sections.contains(.phrases) ? phrases : [],
            sentences: sections.contains(.sentences) ? sentences : [],
            blocked: sections.contains(.blocked) ? blocked : []
        )
    }
}

/// What becomes of the entries of one section. Each is counted once.
struct PreferenceCounts: Equatable {
    var added = 0
    /// Already here, but used more often or more recently there.
    var updated = 0
    var unchanged = 0
    /// The same entry again in the same file.
    var duplicates = 0
    var sensitive = 0
    /// Not something this version can use.
    var invalid = 0
    var expired = 0
    var noRoom = 0

    var changes: Int { added + updated }
    var skipped: Int { sensitive + invalid + expired + noRoom }
    var total: Int { changes + unchanged + duplicates + skipped }
}

/// What may be in a file that leaves the phone, or come in from one. The same
/// rules both ways: a file may have been edited, or made by another version.
/// With `anything`, for iCloud Sync, what is sensitive may stay: it is sealed,
/// and only goes to the user's own iPhones.
enum PreferenceFilter {
    enum Verdict<Entry> {
        case keep(Entry)
        case sensitive, invalid, expired
    }

    /// Counts above this say nothing more.
    static let maxCount = 999
    static let maxHotwordLength = 200
    private static let maxInputLength = 64

    /// The entries that may be kept. The others are counted in `counts`.
    static func keep<Entry>(_ entries: [Entry], counts: inout PreferenceCounts, _ judge: (Entry) -> Verdict<Entry>) -> [Entry] {
        entries.compactMap {
            switch judge($0) {
            case let .keep(entry): return entry
            case .sensitive: counts.sensitive += 1
            case .invalid: counts.invalid += 1
            case .expired: counts.expired += 1
            }
            return nil
        }
    }

    static func hotword(_ word: String, anything: Bool = false) -> Verdict<String> {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maxHotwordLength).contains(word.count), !word.contains(where: \.isNewline) else { return .invalid }
        return !anything && isSensitive(word) ? .sensitive : .keep(word)
    }

    static func quickPhrase(_ phrase: String, anything: Bool = false) -> Verdict<String> {
        guard let phrase = QuickPhrase.clean(phrase) else { return .invalid }
        return !anything && isSensitive(phrase) ? .sensitive : .keep(phrase)
    }

    static func pick(_ entry: PickHistory.Entry, now: Date, anything: Bool = false) -> Verdict<PickHistory.Entry> {
        var entry = entry
        entry.input = entry.input.lowercased()
        entry.syllables = entry.syllables.map { $0.lowercased() }
        guard isInput(entry.input),
              PickHistory.isPhrase(entry.phrase), entry.count > 0
        else { return .invalid }
        if PickHistory.hasSyllables(entry.phrase) {
            guard (1...PhraseHistory.maxLength).contains(entry.syllables.count), entry.syllables.allSatisfy(isInput) else { return .invalid }
        } else {
            entry.syllables = []
        }
        guard anything || !isSensitive(entry.phrase) else { return .sensitive }
        entry.count = min(entry.count, maxCount)
        entry.lastUsed = min(entry.lastUsed, now)
        return .keep(entry)
    }

    static func correction(_ entry: CorrectionHistory.Entry, now: Date, anything: Bool = false) -> Verdict<CorrectionHistory.Entry> {
        var entry = entry
        guard entry.count > 0 else { return .invalid }
        if entry.isSentence {
            guard anything || !isSensitive(entry.input) else { return .sensitive }
        } else if entry.isWord {
            guard let word = CorrectionHistory.normalized(entry.input, entry.right) else { return .invalid }
            (entry.input, entry.right) = word
        } else {
            entry.syllables = entry.syllables.map { $0.lowercased() }
            entry.input = entry.syllables.joined()
            guard isInput(entry.input), entry.input.count > 1, entry.syllables.count <= CorrectionHistory.maxLength, entry.syllables.allSatisfy(isInput),
                  entry.right.count <= CorrectionHistory.maxLength, PhraseHistory.isChinese(entry.right)
            else { return .invalid }
        }
        guard anything || !isSensitive(entry.right) else { return .sensitive }
        entry.count = min(entry.count, maxCount)
        entry.lastUsed = min(entry.lastUsed, now)
        return .keep(entry)
    }

    static func phrase(_ entry: PhraseHistory.Entry, now: Date, anything: Bool = false) -> Verdict<PhraseHistory.Entry> {
        var entry = entry
        let tail = entry.context.tail
        guard PhraseHistory.isPhrase(entry.phrase), entry.count > 0,
              entry.context.place == .middle ? (1...2).contains(tail.count) && !tail.contains(where: \.isNewline) : tail.isEmpty
        else { return .invalid }
        guard anything || !isSensitive(tail + entry.phrase) else { return .sensitive }
        if !anything { entry.context.tail = String(tail.map { $0.isNumber ? "0" : $0 }) }
        entry.count = min(entry.count, maxCount)
        entry.lastUsed = min(entry.lastUsed, now)
        return .keep(entry)
    }

    static func sentence(_ entry: TypedTextHistory.Entry, now: Date, anything: Bool = false) -> Verdict<TypedTextHistory.Entry> {
        var entry = entry
        entry.text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entry.count > 0, entry.text.count <= TypedTextHistory.maxLength, !entry.text.contains(where: \.isNewline) else { return .invalid }
        // Before its length: leaving out a secret is worth telling as such.
        guard anything || !isSensitive(entry.text) && !TypedTextHistory.hasDetails(entry.text) else { return .sensitive }
        guard TypedTextHistory.isProse(entry.text) else { return .invalid }
        entry.count = min(entry.count, maxCount)
        entry.lastUsed = min(entry.lastUsed, now)
        return TypedTextHistory.isFresh(entry, now: now) ? .keep(entry) : .expired
    }

    static func blocked(_ entry: BlockedWords.Entry, now: Date, anything: Bool = false) -> Verdict<BlockedWords.Entry> {
        var entry = entry
        guard BlockedWords.canBlock(entry.phrase) else { return .invalid }
        guard anything || !isSensitive(entry.phrase) else { return .sensitive }
        entry.blockedAt = min(entry.blockedAt, now)
        return .keep(entry)
    }

    private static func isInput(_ letters: String) -> Bool {
        (1...maxInputLength).contains(letters.count) && letters.utf8.allSatisfy { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
    }
}
