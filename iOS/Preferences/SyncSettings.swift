import Foundation
import Type4MeTransferCore

/// The settings that sync, as text: all but what is about this iPhone alone,
/// such as what iOS allows. Agreements to send something to a service are among
/// them, without to which service.
struct SyncSettings {
    static let timeoutKey = "sessionTimeoutMinutes"
    static let consentKey = "aiSharingConsent"
    static let assistConsentKey = "aiAssistConsent"

    /// A setting that isn't in the defaults.
    struct Outside {
        /// Empty for none. Throws while that can't be told.
        var read: () throws -> String
        var write: (String) throws -> Void
    }

    /// What the keyboard reads too.
    var shared: UserDefaults
    var app: UserDefaults
    /// Whether a mode of the user's own is on this iPhone.
    var hasCleanup: (DictationCleanup) -> Bool
    var context = ContextSync.shared
    /// The providers in use, and the context file's address as JSON.
    var activeASR, activeLLM, contextSource: Outside

    // MARK: - Joining

    private enum ID {
        static let dictation = "consent.dictation", ranking = "consent.ranking", assist = "consent.assist", context = "consent.context"
    }

    /// These decide what is kept, read or sent, or what the keyboard is. When
    /// an iPhone joins, they stay as its user has them, unless the others are
    /// stricter. Changed after that, they change everywhere.
    static func isProtected(_ key: String) -> Bool {
        [
            ID.dictation, ID.ranking, ID.assist, ID.context,
            SharedSettings.Key.dictationCleanup, SharedSettings.Key.keyboardTyping, SharedSettings.Key.intelliSenseContext,
            SharedSettings.Key.keyboardRemembersText, SharedSettings.Key.keyboardKeepsHistory, SharedSettings.Key.keyboardKeepsTraces,
            SharedSettings.Key.keyboardClipboard, SharedSettings.Key.keyboardRecording, SharedSettings.Key.keyboardSuggestions, SharedSettings.Key.keyboardProofreading,
        ].contains(key)
    }

    static func isStricter(_ key: String, _ value: String, than own: String) -> Bool {
        switch key {
        case SharedSettings.Key.keyboardTyping: return false
        case SharedSettings.Key.dictationCleanup: return value == "raw" && own != "raw"
        case SharedSettings.Key.keyboardProofreading: return value == "manual" && own != "manual"
        default: return value == "0" && own != "0"
        }
    }

    // MARK: - Each one

    private struct Item {
        var key: String
        /// nil when the user hasn't set it.
        var read: () throws -> String?
        /// Leaves alone what this version doesn't know.
        var write: (String) throws -> Void
    }

    /// In the order they are saved in: a new context file starts without an
    /// agreement.
    private var items: [Item] {
        let switches = [
            SharedSettings.Key.keyboardTyping, SharedSettings.Key.keyboardCorrectsKeys, SharedSettings.Key.keyHaptics,
            SharedSettings.Key.keySounds, SharedSettings.Key.fullWidthPunctuation, SharedSettings.Key.intelliSenseContext,
            SharedSettings.Key.keyboardClipboard, SharedSettings.Key.keyboardSuggestions, SharedSettings.Key.keyboardLearnsPicks,
            SharedSettings.Key.keyboardRanksHere, SharedSettings.Key.keyboardLearnsCorrections, SharedSettings.Key.keyboardRemembersText,
            SharedSettings.Key.keyboardKeepsHistory, SharedSettings.Key.keyboardKeepsTraces, SharedSettings.Key.keyboardRecording,
        ].map { toggle($0, in: shared) } + [toggle(CornerQuotePreference.storageKey, in: app)]
        return switches + [
            number(SharedSettings.Key.keyboardFuzzyPairs, in: shared),
            number(Self.timeoutKey, in: app),
            text(SharedSettings.Key.translationTarget, in: shared) { TranslationLanguage(rawValue: $0) != nil },
            text(SharedSettings.Key.keyboardProofreading, in: shared) { ProofreadingMode(rawValue: $0) != nil },
            text(SharedSettings.Key.lastRewriteStyle, in: shared) { !$0.isEmpty },
            text(CJKSpacingMode.storageKey, in: app) { CJKSpacingMode(rawValue: $0) != nil },
            text(TextOutputSettings.trailingPunctuationKey, in: app) { TrailingPunctuationMode(rawValue: $0) != nil },
            cleanup,
            Item(key: SharedSettings.Key.quickPhraseAddress, read: { shared.string(forKey: SharedSettings.Key.quickPhraseAddress) ?? "" },
                 write: { shared.set($0, forKey: SharedSettings.Key.quickPhraseAddress) }),
            Item(key: AppLanguage.storageKey, read: { shared.string(forKey: AppLanguage.storageKey) ?? "" }, write: { value in
                if value.isEmpty { shared.removeObject(forKey: AppLanguage.storageKey) } else if AppLanguage(rawValue: value) != nil { shared.set(value, forKey: AppLanguage.storageKey) }
            }),
            Item(key: "active.asr", read: activeASR.read, write: activeASR.write),
            Item(key: "active.llm", read: activeLLM.read, write: activeLLM.write),
            Item(key: "contextSource", read: contextSource.read, write: contextSource.write),
        ] + consents
    }

    private var cleanup: Item {
        let key = SharedSettings.Key.dictationCleanup, isDefault = SharedSettings.Key.dictationCleanupIsDefault
        return Item(key: key, read: { shared.bool(forKey: isDefault) ? nil : shared.string(forKey: key) }, write: {
            // Not through its setter, which would settle a notice the user
            // hasn't seen here.
            guard hasCleanup(DictationCleanup(stored: $0)) else { return }
            shared.set($0, forKey: key)
            shared.removeObject(forKey: isDefault)
        })
    }

    private var consents: [Item] {
        func version(_ value: String) -> Int?? {
            guard value != "0" else { return .some(nil) }
            return Int(value).flatMap { TypingConsent.isKnown($0) ? .some($0) : nil }
        }
        func typing(_ id: String, _ key: String) -> Item {
            Item(key: id, read: { app.stringArray(forKey: key).map { String(TypingConsent.version(in: Set($0)) ?? 0) } }, write: {
                guard let version = version($0) else { return }
                app.set(TypingConsent.agreed(Set(app.stringArray(forKey: key) ?? []), to: version).sorted(), forKey: key)
            })
        }
        return [
            Item(key: ID.dictation, read: {
                app.stringArray(forKey: Self.consentKey).map { DictationConsent.contents(of: Set($0)) }.map { $0.isEmpty ? "0" : $0 }
            }, write: { value in
                let typing = Set(app.stringArray(forKey: Self.consentKey) ?? []).filter { TypingConsent.isOn([$0]) }
                app.set(typing.union(value == "0" ? [] : DictationConsent.keys(of: value)).sorted(), forKey: Self.consentKey)
            }),
            typing(ID.ranking, Self.consentKey),
            typing(ID.assist, Self.assistConsentKey),
            Item(key: ID.context, read: {
                guard context.snapshot != nil else { return nil }
                return String(context.consent.flatMap { TypingConsent.version(in: [$0]) } ?? 0)
            }, write: {
                guard let version = version($0), context.snapshot != nil else { return }
                context.consent = TypingConsent.agreed([], to: version).first
            }),
        ]
    }

    private func toggle(_ key: String, in defaults: UserDefaults) -> Item {
        Item(key: key, read: { (defaults.object(forKey: key) as? Bool).map { $0 ? "1" : "0" } }, write: {
            if let on = ["1": true, "0": false][$0] { defaults.set(on, forKey: key) }
        })
    }

    private func number(_ key: String, in defaults: UserDefaults) -> Item {
        Item(key: key, read: { (defaults.object(forKey: key) as? Int).map(String.init) }, write: {
            if let number = Int($0), number >= 0 { defaults.set(number, forKey: key) }
        })
    }

    private func text(_ key: String, in defaults: UserDefaults, isKnown: @escaping (String) -> Bool) -> Item {
        Item(key: key, read: { defaults.string(forKey: key) }, write: { if isKnown($0) { defaults.set($0, forKey: key) } })
    }

    // MARK: - All of them

    /// nil for those the user hasn't set.
    func load() throws -> [String: String?] {
        try Dictionary(uniqueKeysWithValues: items.map { ($0.key, try $0.read()) })
    }

    func save(_ old: [String: String?], _ new: [String: String?]) throws {
        for item in items {
            guard let value = new[item.key] ?? nil, value != old[item.key] ?? nil else { continue }
            try item.write(value)
        }
    }

    /// Kept only while Smart Ranking may use them.
    var keepsSentences: Bool {
        shared.object(forKey: SharedSettings.Key.keyboardRemembersText) as? Bool ?? true && TypingConsent.isOn(Set(app.stringArray(forKey: Self.consentKey) ?? []))
    }

    var keepsHistory: Bool { shared.object(forKey: SharedSettings.Key.keyboardKeepsHistory) as? Bool ?? false }
    var keepsTraces: Bool { keepsHistory && shared.object(forKey: SharedSettings.Key.keyboardKeepsTraces) as? Bool ?? false }
}

extension SyncStore {
    /// Where the lists are. Each is read or written whole, and reading throws
    /// while that isn't possible.
    struct Source {
        typealias Snippet = Type4MeTransferPayload.Snippet

        var files: PreferenceStore
        var forgotten: URL?
        var log: URL?
        var settings: SyncSettings
        var vocabulary: () throws -> (hotwords: [String], snippets: [Snippet])
        var setVocabulary: ([String], [Snippet]) throws -> Void
        var modes: () -> [ModeDefinition]? = { ModeLibrary.synced }
        var setModes: ([ModeDefinition]) -> Void = { ModeLibrary.replaceSynced($0) }
        var services: () throws -> [SyncService]
        var setServices: ([SyncService]) throws -> Void
        var dictations: () throws -> [HistoryEntry]
        var setDictations: ([HistoryEntry]) throws -> Void
        /// Lists that aren't in a file above and began anew.
        var restarted: () -> Set<PartialKeyPath<SyncLocal>> = { [] }
        var settleRestarted: (Set<PartialKeyPath<SyncLocal>>) -> Void = { _ in }
        /// Typing reports don't sync, but go when what they are about does.
        var clearTraces: () throws -> Void

        /// Those the keyboard writes too.
        @MainActor fileprivate var places: [(list: PartialKeyPath<SyncLocal>, url: URL?)] {
            [(\SyncLocal.picks, files.picks), (\SyncLocal.corrections, files.corrections), (\SyncLocal.phrases, files.phrases), (\SyncLocal.blocked, files.blocked),
             (\SyncLocal.sentences, files.sentences), (\SyncLocal.forgotten, forgotten), (\SyncLocal.typings, log)]
        }
    }

    init(_ source: Source) {
        let (files, settings) = (source.files, source.settings)
        load = {
            guard let picks = files.picks, let corrections = files.corrections, let phrases = files.phrases, let blocked = files.blocked,
                  let sentences = files.sentences, let forgotten = source.forgotten, let log = source.log
            else { throw PreferenceStore.Failure.unavailable }
            let vocabulary = try source.vocabulary()
            var local = SyncLocal(
                hotwords: vocabulary.hotwords,
                quickPhrases: settings.shared.stringArray(forKey: SharedSettings.Key.quickPhrases),
                snippets: vocabulary.snippets,
                modes: source.modes(),
                services: try source.services(),
                blocked: try PrivateFile<BlockedWords.Entry>.readIfThere(blocked),
                forgotten: try PrivateFile<String>.readIfThere(forgotten),
                picks: try PrivateFile<PickHistory.Entry>.readIfThere(picks),
                corrections: try PrivateFile<CorrectionHistory.Entry>.readIfThere(corrections),
                phrases: try PrivateFile<PhraseHistory.Entry>.readIfThere(phrases),
                sentences: try PrivateFile<TypedTextHistory.Entry>.readIfThere(sentences),
                dictations: try source.dictations(),
                typings: try TypingLog(file: log, now: files.now).synced(),
                settings: try settings.load(),
                restarted: source.restarted()
            )
            for part in ClearedPart.allCases { local.clearedAt[part.rawValue] = settings.shared.object(forKey: part.storageKey) as? Date }
            for (list, url) in source.places where url.map(RestartMark.isSet) ?? false { local.restarted.insert(list) }
            if !settings.keepsSentences { local.off.insert(\SyncLocal.sentences) }
            if !settings.keepsHistory { local.off.insert(\SyncLocal.typings) }
            return local
        }
        save = { old, new in
            func write<Entry: Codable & Equatable>(_ list: KeyPath<SyncLocal, [Entry]?>, to url: URL?) throws {
                guard let entries = new[keyPath: list], entries != old[keyPath: list] else { return }
                guard let url else { throw PreferenceStore.Failure.unavailable }
                try PrivateFile.write(entries, to: url)
            }
            func isCleared(_ part: ClearedPart) -> Bool { new.clearedAt[part.rawValue] != old.clearedAt[part.rawValue] }

            // First what goes away, so that stopping halfway leaves less.
            if isCleared(.typing) { try source.clearTraces() }
            if let log = source.log, let typings = new.typings, typings != old.typings || isCleared(.typing) {
                try TypingLog(file: log, now: files.now).replace(old.typings ?? [], with: typings, forgetsDays: isCleared(.typing))
            }
            if new.sentences != old.sentences, let sentences = files.sentences { try FileLock.holding(sentences) { try write(\.sentences, to: sentences) } }
            if let dictations = new.dictations, dictations != old.dictations { try source.setDictations(dictations) }
            try write(\.picks, to: files.picks)
            try write(\.corrections, to: files.corrections)
            try write(\.phrases, to: files.phrases)
            try write(\.forgotten, to: source.forgotten)
            try write(\.blocked, to: files.blocked)
            if new.hotwords != old.hotwords || new.snippets != old.snippets { try source.setVocabulary(new.hotwords ?? [], new.snippets ?? []) }
            if let phrases = new.quickPhrases, phrases != old.quickPhrases { settings.shared.set(phrases, forKey: SharedSettings.Key.quickPhrases) }
            if let modes = new.modes, modes != old.modes { source.setModes(modes) }
            // Before the settings, which say what is used of them.
            if let services = new.services, services != old.services { try source.setServices(services) }
            let keptTraces = settings.keepsTraces
            try settings.save(old.settings, new.settings)
            if keptTraces, !settings.keepsTraces { try source.clearTraces() }
            for part in ClearedPart.allCases where isCleared(part) { settings.shared.set(new.clearedAt[part.rawValue], forKey: part.storageKey) }
        }
        settle = { local in
            guard !local.restarted.isEmpty else { return }
            for (list, url) in source.places where local.restarted.contains(list) { url.map(RestartMark.remove) }
            source.settleRestarted(local.restarted)
        }
    }
}
