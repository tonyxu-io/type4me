import Foundation
import Type4MeTransferCore

/// Brings this iPhone and the others together. Whatever order their files
/// arrive in, all end up with the same.
struct SyncMerge {
    /// How long a deletion is remembered. An iPhone away for longer adds what
    /// it has, as one that is new.
    static let memory: TimeInterval = 180 * 86_400
    /// A clock further ahead than this is wrong, and would win every time.
    private static let maxAhead: TimeInterval = 86_400

    private(set) var state: SyncState
    /// What this iPhone should have.
    private(set) var local: SyncLocal

    private let now: Date
    private let others: [SyncContent]

    init(_ local: SyncLocal, _ state: SyncState, device: String, with documents: [SyncDocument], now: Date) {
        self.local = local
        self.state = state
        self.now = now
        let isJoining = state.syncedAt.map { now.timeIntervalSince($0) > Self.memory } ?? true
        if isJoining {
            (self.state.content, self.state.seen) = (SyncContent(), SyncSeen())
        }
        let limit = now.addingTimeInterval(Self.maxAhead)
        // Joining again after the app was deleted, its own file is as good as
        // another iPhone's.
        let current = documents.filter { ($0.device != device || isJoining) && $0.savedAt <= limit && now.timeIntervalSince($0.savedAt) <= Self.memory }
        others = current.sorted { $0.device < $1.device }.map(\.content)
        mergeCleared(limit, isJoining: isJoining)

        merge(.hotwords, \.hotwords, \.hotwords, \.hotwords)
        merge(.quickPhrases, \.quickPhrases, \.quickPhrases, \.quickPhrases)
        merge(.snippets, \.snippets, \.snippets, \.snippets)
        merge(.modes, \.modes, \.modes, \.modes)
        merge(.services, \.services, \.services, \.services)
        merge(.blocked, \.blocked, \.blocked, \.blocked)
        merge(.forgotten, \.forgotten, \.forgotten, \.forgotten)
        merge(.picks, \.picks, \.picks, \.picks)
        merge(.corrections, \.corrections, \.corrections, \.corrections)
        merge(.phrases, \.phrases, \.phrases, \.phrases)
        merge(.sentences, \.sentences, \.sentences, \.sentences)
        merge(.dictations, \.dictations, \.dictations, \.dictations)
        merge(.typings, \.typings, \.typings, \.typings)
        mergeSettings()
        self.state.syncedAt = now
    }

    /// Some settings may not have been taken, such as a mode that isn't here.
    mutating func settle(_ settings: [String: String?]) {
        local.settings = settings
        state.seen.settings = settings.mapValues { $0 ?? "" }
    }

    /// One from before this iPhone joined was about this iPhone only, and what
    /// the others cleared before that isn't about this one.
    private mutating func mergeCleared(_ limit: Date, isJoining: Bool) {
        for part in ClearedPart.allCases.map(\.rawValue) {
            let (here, before) = (local.clearedAt[part], state.seen.clearedAt[part])
            let mine = isJoining || here ?? .distantPast <= before ?? .distantPast ? nil : here
            let last = ([state.content.clearedAt[part], mine] + others.map { $0.clearedAt[part] }).compactMap { $0 }.filter { $0 <= limit }.max()
            state.content.clearedAt[part] = last
            if !isJoining, let last, last > before ?? .distantPast { local.clearedAt[part] = last }
            state.seen.clearedAt[part] = [last, here].compactMap { $0 }.max()
        }
    }

    // MARK: - Lists

    private mutating func merge<Entry>(
        _ rule: SyncRule<Entry>,
        _ here: WritableKeyPath<SyncLocal, [Entry]?>,
        _ records: WritableKeyPath<SyncContent, [String: SyncRecord<Entry>]>,
        _ seen: WritableKeyPath<SyncSeen, [String: Entry]?>
    ) {
        let limit = now.addingTimeInterval(Self.maxAhead)
        guard !local.off.contains(here) else {
            // The others keep theirs, and once it is on this one joins.
            state.content[keyPath: records] = [:]
            state.seen[keyPath: seen] = nil
            return
        }
        let before = state.seen[keyPath: seen]
        let isJoining = before == nil || local[keyPath: here] == nil || local.restarted.contains(here)
        let clearedAt = rule.cleared.flatMap { state.content.clearedAt[$0.rawValue] } ?? .distantPast
        func isCleared(_ record: SyncRecord<Entry>) -> Bool {
            rule.cleared != nil && (record.at ?? .distantPast) <= clearedAt && (rule.isDated || record.entry.map { rule.lastUsed($0) <= clearedAt } ?? true)
        }
        func isOld(_ entry: Entry) -> Bool { rule.maxAge.map { now.timeIntervalSince(rule.lastUsed(entry)) >= $0 } ?? false }

        // What may leave this iPhone, by key. The rest stays here as it is.
        let entries = (local[keyPath: here] ?? []).map { entry -> (entry: Entry, key: String?) in
            let key = rule.hash(entry)
            // Judged before, and judging is slow.
            if before?[key] == entry { return (entry, key) }
            guard let clean = rule.clean(entry, now) else { return (entry, nil) }
            return (clean, rule.hash(clean))
        }
        var mine: [String: Entry] = [:]
        for case let (entry, key?) in entries { mine[key] = mine[key].map { rule.combine($0, entry) } ?? entry }

        var all = state.content[keyPath: records].mapValues { record in
            // From a time when this iPhone's own clock was wrong.
            record.at.map { $0 > limit } == true ? SyncRecord(at: now, entry: record.entry) : record
        }
        // A moment apart, so that the others add them in the same order.
        let order = Dictionary(entries.enumerated().compactMap { index, item in item.key.map { ($0, Double(index) * 0.001) } }, uniquingKeysWith: { first, _ in first })
        func stamp(_ key: String) -> Date { max(now.addingTimeInterval(order[key] ?? 0), all[key]?.at?.addingTimeInterval(0.001) ?? now) }

        if !isJoining, let before {
            for (key, entry) in mine where before[key] != entry {
                // Made before it was cleared elsewhere, it goes as well.
                if rule.isDated, before[key] == nil, all[key] == nil {
                    all[key] = SyncRecord(at: min(rule.lastUsed(entry), now), entry: entry)
                    continue
                }
                all[key] = rule.changed(all[key], from: before[key], to: entry, stamp: stamp(key))
            }
            let lowest = rule.isRanked && entries.count >= rule.limit ? mine.values.map { rule.weight($0, now) }.min() : nil
            for (key, entry) in before where mine[key] == nil {
                // Making room for another one isn't deleting it.
                if let lowest, rule.weight(entry, now) <= lowest { continue }
                if isOld(entry) || rule.isDated && isCleared(SyncRecord(at: rule.lastUsed(entry), entry: entry)) { continue }
                all[key] = SyncRecord(at: stamp(key), entry: nil)
            }
        }

        let known = all
        for other in others {
            for (key, record) in other[keyPath: records] where record.at.map({ $0 <= limit }) ?? true {
                var record = record
                if let entry = record.entry, known[key]?.entry != entry {
                    // Under the same rules as what leaves: another version may
                    // have written it.
                    guard let clean = rule.clean(entry, now), rule.hash(clean) == key else { continue }
                    record.entry = clean
                }
                all[key] = all[key].map { rule.merge($0, record) } ?? record
            }
        }
        all = all.filter { !isCleared($1) }
        // Joining takes nothing away from this iPhone.
        if isJoining {
            for (key, entry) in mine {
                if rule.isLearned { all[key] = rule.merge(all[key] ?? SyncRecord(), SyncRecord(at: nil, entry: entry)) }
                if rule.isDated, all[key] == nil, rule.lastUsed(entry) > clearedAt { all[key] = SyncRecord(at: min(rule.lastUsed(entry), now), entry: entry) }
                if all[key].map({ $0.entry == nil || isCleared($0) }) ?? true { all[key] = SyncRecord(at: stamp(key), entry: entry) }
            }
        }
        all = all.filter { _, record in record.entry.map { !isOld($0) } ?? ((record.at ?? .distantPast) > now.addingTimeInterval(-Self.memory)) }

        let live = all.compactMap { key, record in record.entry.map { (key: key, entry: $0, at: record.at ?? .distantPast) } }
        var kept: [String: Entry]
        let staying = entries.filter { $0.key == nil }.count
        let room = max(0, rule.limit - staying)
        if rule.isRanked {
            let ranked = live.map { (item: $0, weight: rule.weight($0.entry, now)) }
                .sorted { ($0.weight, $1.item.key) > ($1.weight, $0.item.key) }.map(\.item)
            for item in ranked.dropFirst(rule.limit) { all[item.key] = nil }
            kept = Dictionary(uniqueKeysWithValues: ranked.prefix(room).map { ($0.key, $0.entry) })
        } else {
            kept = Dictionary(uniqueKeysWithValues: live.filter { mine[$0.key] != nil }.map { ($0.key, $0.entry) })
            let new = live.filter { mine[$0.key] == nil }.sorted { ($0.at, $0.key) < ($1.at, $1.key) }
            for item in new.prefix(max(0, room - kept.count)) { kept[item.key] = item.entry }
        }

        // The order here stays, and new ones go last.
        var result: [Entry] = []
        var placed = Set<String>()
        for (entry, key) in entries {
            guard let key else {
                result.append(entry)
                continue
            }
            if let entry = kept[key], placed.insert(key).inserted { result.append(entry) }
        }
        let added = live.filter { kept[$0.key] != nil && !placed.contains($0.key) }
        result += added.sorted { ($0.at, $0.key) < ($1.at, $1.key) }.map(\.entry)
        if let isBefore = rule.isBefore { result.sort(by: isBefore) }

        state.content[keyPath: records] = all
        state.seen[keyPath: seen] = kept
        if local[keyPath: here] != nil || !result.isEmpty { local[keyPath: here] = result }
    }

    // MARK: - Settings

    private mutating func mergeSettings() {
        let limit = now.addingTimeInterval(Self.maxAhead)
        var all = state.content.settings.mapValues { setting -> SyncSetting in
            var setting = setting
            if setting.at > limit { setting.at = now }
            return setting
        }
        var joining: [String: SyncSetting] = [:]
        for (key, value) in local.settings {
            guard let value else { continue }
            guard let before = state.seen.settings[key] else {
                if value.isEmpty { local.settings[key] = .some(nil) }
                guard !value.isEmpty else { continue }
                joining[key] = SyncSetting(value: value, at: now, isChosen: false)
                continue
            }
            guard value != before else { continue }
            all[key] = SyncSetting(value: value, at: max(now, all[key]?.at.addingTimeInterval(0.001) ?? now), isChosen: true)
        }
        for other in others.map(\.settings) + [joining] {
            for (key, setting) in other where setting.at <= limit {
                guard let here = all[key] else {
                    all[key] = setting
                    continue
                }
                if Self.wins(setting, over: here) { all[key] = setting }
            }
        }
        state.content.settings = all
        var held: [String: SyncSetting] = [:]
        for (key, value) in local.settings {
            guard let setting = all[key], setting.value != value ?? "" else { continue }
            let before = state.seen.settings[key]
            if let own = value, !own.isEmpty, SyncSettings.isProtected(key), state.seen.held[key] == setting || before == nil || !setting.isChosen,
               before != nil || !SyncSettings.isStricter(key, setting.value, than: own) {
                held[key] = setting
            } else {
                local.settings[key] = .some(setting.value)
            }
        }
        state.seen.held = held
        settle(local.settings)
    }

    /// The last choice, or without one what was there first: an iPhone that
    /// joins takes over what the others have.
    private static func wins(_ one: SyncSetting, over other: SyncSetting) -> Bool {
        if one.isChosen != other.isChosen { return one.isChosen }
        if one.at != other.at { return one.isChosen ? one.at > other.at : one.at < other.at }
        // At the same moment, off or withdrawn.
        return one.value < other.value
    }
}

/// How the entries of one list are told apart and brought together.
struct SyncRule<Entry: Codable & Equatable> {
    var limit: Int
    var key: (Entry) -> [String]
    /// The entry as it may leave the phone, or nil.
    var clean: (Entry, Date) -> Entry?
    /// Learned by the keyboard: uses add up. Otherwise the last change wins.
    var isLearned = false
    /// Something that happened at `lastUsed`, such as a dictation: the newest
    /// stay, and clearing takes what is from before, wherever it was.
    var isDated = false
    var maxAge: TimeInterval?
    /// What clearing it is part of.
    var cleared: ClearedPart?
    /// The order here, where it isn't the user's.
    var isBefore: ((Entry, Entry) -> Bool)?
    var combine: (Entry, Entry) -> Entry = { here, _ in here }
    var count: (Entry) -> Int = { _ in 0 }
    var lastUsed: (Entry) -> Date = { _ in .distantPast }
    var halfLife: TimeInterval = 1
    /// Settles which of two changes at the same moment wins.
    var rank: (Entry) -> String = SyncRule.text

    /// Those with the least weight make room.
    var isRanked: Bool { isLearned || isDated }

    private static func text(_ entry: Entry) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(entry)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func hash(_ entry: Entry) -> String { SyncContent.hash(key(entry)) }

    func weight(_ entry: Entry, _ now: Date) -> Double {
        maxAge != nil || isDated ? lastUsed(entry).timeIntervalSinceReferenceDate : Fading.weight(count(entry), lastUsed: lastUsed(entry), now: now, halfLife: halfLife)
    }

    func changed(_ record: SyncRecord<Entry>?, from before: Entry?, to entry: Entry, stamp: Date) -> SyncRecord<Entry> {
        guard isLearned else {
            return record?.entry == entry ? record! : SyncRecord(at: stamp, entry: entry)
        }
        // Taken back, so what the others counted before doesn't hold either.
        if let before, count(entry) < count(before) { return SyncRecord(at: stamp, entry: entry) }
        guard let record else { return SyncRecord(at: nil, entry: entry) }
        if let there = record.entry { return SyncRecord(at: record.at, entry: combine(there, entry)) }
        // Learned again since it was deleted, or the deletion was undone.
        return SyncRecord(at: record.at.map { lastUsed(entry) > $0 } ?? true ? record.at : stamp, entry: entry)
    }

    func merge(_ one: SyncRecord<Entry>, _ other: SyncRecord<Entry>) -> SyncRecord<Entry> {
        let (first, second) = (one.at ?? .distantPast, other.at ?? .distantPast)
        guard isLearned else {
            if first != second { return first > second ? one : other }
            guard let here = one.entry, let there = other.entry else { return one.entry != nil ? one : other }
            return rank(here) >= rank(there) ? one : other
        }
        let last = max(first, second)
        func counts(_ record: SyncRecord<Entry>, _ at: Date) -> Entry? {
            record.entry.flatMap { at == last || lastUsed($0) > last ? $0 : nil }
        }
        let entries = [counts(one, first), counts(other, second)].compactMap { $0 }
        return SyncRecord(at: first >= second ? one.at : other.at, entry: entries.count == 2 ? combine(entries[0], entries[1]) : entries.first)
    }
}

private extension SyncRule {
    /// The same letters can be split two ways. All iPhones settle on one.
    static func combine(_ one: Entry, _ other: Entry, syllables: KeyPath<Entry, [String]>, _ combine: (Entry, Entry) -> Entry) -> Entry {
        one[keyPath: syllables].lexicographicallyPrecedes(other[keyPath: syllables]) ? combine(other, one) : combine(one, other)
    }
}

private extension PreferenceFilter.Verdict {
    var entry: Entry? {
        if case let .keep(entry) = self { return entry }
        return nil
    }
}

private extension SyncRule where Entry == String {
    static var hotwords: Self {
        .init(limit: PreferenceMerge.maxHotwords, key: { [$0.lowercased()] }, clean: { word, _ in PreferenceFilter.hotword(word, anything: true).entry }, rank: { $0 })
    }

    static var quickPhrases: Self {
        .init(limit: QuickPhrase.maxCount, key: { [$0] }, clean: { phrase, _ in PreferenceFilter.quickPhrase(phrase, anything: true).entry })
    }

    static var forgotten: Self {
        .init(limit: PhraseHistory.maxEntries, key: { [$0] }, clean: { phrase, _ in PhraseHistory.isPhrase(phrase) ? phrase : nil }, cleared: .learning)
    }
}

private extension SyncRule where Entry == Type4MeTransferPayload.Snippet {
    /// Triggers match ignoring case and spaces.
    static var snippets: Self {
        .init(limit: 5_000, key: { [$0.trigger.filter { !$0.isWhitespace }.lowercased()] },
              clean: { snippet, _ in snippet.trigger.contains { !$0.isWhitespace } ? snippet : nil })
    }
}

private extension SyncRule where Entry == ModeDefinition {
    static var modes: Self {
        .init(limit: 500, key: { [$0.id] }, clean: { mode, _ in
            let isBuiltIn = ModeLibrary.defaults.contains { $0.id == mode.id && $0.kind == mode.kind }
            let isOwn = mode.kind == .custom && !mode.id.isEmpty && ModeDefinition.Kind(rawValue: mode.id) == nil
            return isBuiltIn || isOwn ? mode : nil
        })
    }
}

private extension SyncRule where Entry == SyncService {
    static var services: Self {
        .init(limit: 200, key: { [$0.kind, $0.endpoint.provider] },
              clean: { service, _ in ["asr", "llm"].contains(service.kind) && !service.endpoint.provider.isEmpty ? service : nil })
    }
}

private extension SyncRule where Entry == HistoryEntry {
    static var dictations: Self {
        .init(limit: HistoryEntry.maxKept, key: { [$0.id.uuidString] }, clean: { entry, _ in entry }, isDated: true, cleared: .dictation,
              isBefore: { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }, lastUsed: \.date)
    }
}

private extension SyncRule where Entry == TypingLog.Entry {
    static var typings: Self {
        .init(limit: TypingLog.maxEntries, key: { [$0.id.uuidString] }, clean: { entry, _ in entry.pieces.text.isEmpty ? nil : entry }, isDated: true,
              maxAge: TypingLog.maxAge, cleared: .typing, isBefore: { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }, lastUsed: \.date)
    }
}

private extension SyncRule where Entry == BlockedWords.Entry {
    static var blocked: Self {
        .init(limit: BlockedWords.maxEntries, key: { [$0.phrase] }, clean: { PreferenceFilter.blocked($0, now: $1, anything: true).entry },
              rank: { String($0.blockedAt.timeIntervalSinceReferenceDate) })
    }
}

private extension SyncRule where Entry == PickHistory.Entry {
    static var picks: Self {
        .init(limit: PickHistory.maxEntries, key: { [$0.input, $0.phrase] }, clean: { PreferenceFilter.pick($0, now: $1, anything: true).entry }, isLearned: true, cleared: .learning,
              combine: { combine($0, $1, syllables: \.syllables, PreferenceMerge.combine) }, count: \.count, lastUsed: \.lastUsed, halfLife: PickHistory.halfLife)
    }
}

private extension SyncRule where Entry == CorrectionHistory.Entry {
    static var corrections: Self {
        .init(limit: CorrectionHistory.maxEntries, key: { [$0.isWord ? "word" : "pinyin", $0.input, $0.right] }, clean: { PreferenceFilter.correction($0, now: $1, anything: true).entry }, isLearned: true, cleared: .learning,
              combine: { combine($0, $1, syllables: \.syllables, PreferenceMerge.combine) }, count: \.count, lastUsed: \.lastUsed, halfLife: CorrectionHistory.halfLife)
    }
}

private extension SyncRule where Entry == PhraseHistory.Entry {
    static var phrases: Self {
        .init(limit: PhraseHistory.maxEntries,
              key: { [$0.phrase, $0.context.place.rawValue, $0.context.isTechnical ? "1" : "0", $0.context.returnKey.rawValue, $0.context.tail] },
              clean: { PreferenceFilter.phrase($0, now: $1, anything: true).entry }, isLearned: true, cleared: .learning,
              combine: PreferenceMerge.combine, count: \.count, lastUsed: \.lastUsed, halfLife: PhraseHistory.halfLife)
    }
}

private extension SyncRule where Entry == TypedTextHistory.Entry {
    static var sentences: Self {
        .init(limit: TypedTextHistory.maxEntries, key: { [$0.text] }, clean: { PreferenceFilter.sentence($0, now: $1, anything: true).entry }, isLearned: true,
              maxAge: TypedTextHistory.maxAge, cleared: .sentences, isBefore: { ($0.lastUsed, $0.text) < ($1.lastUsed, $1.text) },
              combine: { .init(text: $0.text, count: max($0.count, $1.count), lastUsed: max($0.lastUsed, $1.lastUsed)) }, count: \.count, lastUsed: \.lastUsed)
    }
}
