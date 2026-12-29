import Foundation

/// Adds a file to what is here. Nothing here is removed, lowered or turned
/// off, and the same file twice changes nothing the second time: of two
/// counts the higher one holds, not their sum.
struct PreferenceMerge {
    static let maxHotwords = 10_000

    private(set) var result: Preferences
    private(set) var counts: [PreferenceSection: PreferenceCounts] = [:]

    func changes(in sections: Set<PreferenceSection>) -> Int {
        sections.reduce(0) { $0 + (counts[$1]?.changes ?? 0) }
    }

    /// What of `local` may leave the phone, and how much of it may not.
    static func prepare(_ local: Preferences, now: Date) -> PreferenceMerge {
        PreferenceMerge(PreferenceFile(content: local), into: Preferences(), now: now)
    }

    init(_ file: PreferenceFile, into local: Preferences, now: Date) {
        result = local
        for section in PreferenceSection.allCases { counts[section] = PreferenceCounts(invalid: file.unreadable[section, default: 0]) }
        let content = file.content

        merge(PreferenceFilter.keep(content.hotwords, counts: &counts[.hotwords]!) { PreferenceFilter.hotword($0) }, into: \.hotwords, .hotwords,
              limit: Self.maxHotwords, key: { $0.lowercased() }, combine: { here, _ in here })

        merge(PreferenceFilter.keep(content.quickPhrases, counts: &counts[.quickPhrases]!) { PreferenceFilter.quickPhrase($0) }, into: \.quickPhrases, .quickPhrases,
              limit: QuickPhrase.maxCount, key: { $0 }, combine: { here, _ in here })

        merge(PreferenceFilter.keep(content.picks, counts: &counts[.picks]!) { PreferenceFilter.pick($0, now: now) }, into: \.picks, .picks,
              limit: PickHistory.maxEntries, key: { [$0.input, $0.phrase] },
              combine: Self.combine,
              weight: { Fading.weight($0.count, lastUsed: $0.lastUsed, now: now, halfLife: PickHistory.halfLife) })

        merge(PreferenceFilter.keep(content.corrections, counts: &counts[.corrections]!) { PreferenceFilter.correction($0, now: now) }, into: \.corrections, .corrections,
              limit: CorrectionHistory.maxEntries, key: { [$0.isWord ? "word" : "pinyin", $0.input, $0.right] },
              combine: Self.combine,
              weight: { Fading.weight($0.count, lastUsed: $0.lastUsed, now: now, halfLife: CorrectionHistory.halfLife) })

        merge(PreferenceFilter.keep(content.phrases, counts: &counts[.phrases]!) { PreferenceFilter.phrase($0, now: now) }, into: \.phrases, .phrases,
              limit: PhraseHistory.maxEntries, key: { PhraseKey(phrase: $0.phrase, context: $0.context) },
              combine: Self.combine,
              weight: { Fading.weight($0.count, lastUsed: $0.lastUsed, now: now, halfLife: PhraseHistory.halfLife) })

        merge(PreferenceFilter.keep(content.sentences, counts: &counts[.sentences]!) { PreferenceFilter.sentence($0, now: now) }, into: \.sentences, .sentences,
              limit: TypedTextHistory.maxEntries, key: \.text,
              combine: { here, there in
                  .init(text: here.text, count: max(here.count, there.count), lastUsed: max(here.lastUsed, there.lastUsed))
              },
              // Those out of date take no room: the keyboard drops them the
              // next time it writes.
              isCurrent: { TypedTextHistory.isFresh($0, now: now) },
              weight: { $0.lastUsed.timeIntervalSince1970 })
        // The keyboard lets the first ones go when it is full.
        result.sentences.sort { $0.lastUsed < $1.lastUsed }

        merge(PreferenceFilter.keep(content.blocked, counts: &counts[.blocked]!) { PreferenceFilter.blocked($0, now: now) }, into: \.blocked, .blocked,
              limit: BlockedWords.maxEntries, key: \.phrase, combine: { here, _ in here },
              weight: { $0.blockedAt.timeIntervalSince1970 })

        let new = content.fuzzy.subtracting(local.fuzzy)
        counts[.fuzzyPinyin]!.added = new.count
        counts[.fuzzyPinyin]!.unchanged = content.fuzzy.count - new.count
        result.fuzzy = local.fuzzy.union(new)
    }

    // MARK: - One entry from two places

    static func combine(_ here: PickHistory.Entry, _ there: PickHistory.Entry) -> PickHistory.Entry {
        var entry = here
        entry.count = max(here.count, there.count)
        entry.lastUsed = max(here.lastUsed, there.lastUsed)
        entry.isDeliberate = here.isDeliberate || there.isDeliberate
        return entry
    }

    static func combine(_ here: CorrectionHistory.Entry, _ there: CorrectionHistory.Entry) -> CorrectionHistory.Entry {
        var entry = here
        entry.count = max(here.count, there.count)
        entry.lastUsed = max(here.lastUsed, there.lastUsed)
        return entry
    }

    static func combine(_ here: PhraseHistory.Entry, _ there: PhraseHistory.Entry) -> PhraseHistory.Entry {
        var entry = here
        entry.count = max(here.count, there.count)
        entry.lastUsed = max(here.lastUsed, there.lastUsed)
        entry.isWhole = here.isWhole == true || there.isWhole == true ? true : here.isWhole ?? there.isWhole
        return entry
    }

    private struct PhraseKey: Hashable {
        var phrase: String
        var context: PhraseContext
    }

    /// New ones get the room that is left, those of most weight first.
    private mutating func merge<Entry: Equatable, Key: Hashable>(
        _ incoming: [Entry],
        into path: WritableKeyPath<Preferences, [Entry]>,
        _ section: PreferenceSection,
        limit: Int,
        key: (Entry) -> Key,
        combine: (_ here: Entry, _ there: Entry) -> Entry,
        isCurrent: (Entry) -> Bool = { _ in true },
        weight: (Entry) -> Double = { _ in 0 }
    ) {
        var tally = counts[section] ?? PreferenceCounts()
        var distinct: [Entry] = []
        var places: [Key: Int] = [:]
        for entry in incoming {
            if let place = places[key(entry)] {
                distinct[place] = combine(distinct[place], entry)
                tally.duplicates += 1
            } else {
                places[key(entry)] = distinct.count
                distinct.append(entry)
            }
        }

        var entries = result[keyPath: path]
        let here = Dictionary(entries.enumerated().map { (key($0.element), $0.offset) }, uniquingKeysWith: { first, _ in first })
        var new: [Entry] = []
        for entry in distinct {
            guard let index = here[key(entry)] else {
                new.append(entry)
                continue
            }
            let combined = combine(entries[index], entry)
            if combined == entries[index] { tally.unchanged += 1 } else { tally.updated += 1 }
            entries[index] = combined
        }
        entries = entries.filter(isCurrent)
        let room = max(0, limit - entries.count)
        if new.count > room {
            new = new.enumerated().sorted { (weight($0.element), $1.offset) > (weight($1.element), $0.offset) }.map(\.element)
        }
        tally.added = min(room, new.count)
        tally.noRoom = new.count - tally.added
        result[keyPath: path] = entries + new.prefix(room)
        counts[section] = tally
    }
}
