import Foundation

/// Where each part of the preferences is kept on this phone.
@MainActor
struct PreferenceStore {
    enum Failure: Error { case unavailable }

    /// nil when the App Group can't be reached.
    var picks: URL?
    var corrections: URL?
    var phrases: URL?
    var sentences: URL?
    var blocked: URL?
    var hotwords: () -> [String]
    var addHotwords: ([String]) throws -> Void
    var quickPhrases: () -> [String]
    var setQuickPhrases: ([String]) -> Void
    var fuzzy: () -> FuzzyPairs?
    var setFuzzy: (FuzzyPairs) -> Void
    var now: () -> Date = Date.init

    /// Throws rather than leave out what can't be read right now.
    func load() throws -> Preferences {
        guard let picks, let corrections, let phrases, let sentences, let blocked else { throw Failure.unavailable }
        return Preferences(
            hotwords: hotwords(),
            quickPhrases: quickPhrases(),
            fuzzy: fuzzy() ?? [],
            picks: try PrivateFile<PickHistory.Entry>.read(picks),
            corrections: try PrivateFile<CorrectionHistory.Entry>.read(corrections),
            phrases: try PrivateFile<PhraseHistory.Entry>.read(phrases),
            sentences: try PrivateFile<TypedTextHistory.Entry>.read(sentences),
            blocked: try PrivateFile<BlockedWords.Entry>.read(blocked)
        )
    }

    func prepareExport() throws -> PreferenceMerge { .prepare(try load(), now: now()) }

    func preview(_ file: PreferenceFile) throws -> PreferenceMerge {
        PreferenceMerge(file, into: try load(), now: now())
    }

    /// Adds the chosen sections, provided that still does what `shown` says.
    /// Otherwise nothing changes, and what it would do now comes back.
    /// Safe to repeat after an error: what was saved isn't added twice.
    func apply(_ file: PreferenceFile, _ sections: Set<PreferenceSection>, shown: PreferenceMerge) throws -> PreferenceMerge? {
        guard let picks, let corrections, let phrases, let sentences, let blocked else { throw Failure.unavailable }
        let local = try load()
        let merge = PreferenceMerge(file, into: local, now: now())
        guard sections.allSatisfy({ merge.counts[$0] == shown.counts[$0] }) else { return merge }

        func changes(_ section: PreferenceSection) -> Bool { sections.contains(section) && merge.changes(in: [section]) > 0 }
        if changes(.picks) { try PrivateFile.write(merge.result.picks, to: picks) }
        if changes(.corrections) { try PrivateFile.write(merge.result.corrections, to: corrections) }
        if changes(.phrases) { try PrivateFile.write(merge.result.phrases, to: phrases) }
        if changes(.sentences) { try PrivateFile.write(merge.result.sentences, to: sentences) }
        if changes(.blocked) { try PrivateFile.write(merge.result.blocked, to: blocked) }
        if changes(.hotwords) { try addHotwords(Array(merge.result.hotwords.dropFirst(local.hotwords.count))) }
        if changes(.quickPhrases) { setQuickPhrases(merge.result.quickPhrases) }
        if changes(.fuzzyPinyin) { setFuzzy(merge.result.fuzzy) }
        return nil
    }
}
