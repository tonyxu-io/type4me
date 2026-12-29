import Foundation

/// Identifiers and storage shared by the app and the keyboard extension.
///
/// The keyboard can rely on this only with Full Access turned on; without it
/// the extension can't write here and may not be able to read either.
enum SharedContainer {
    /// `group.<bundle ID prefix>.ios`, written into each target's Info.plist
    /// from Signing.xcconfig so a self-built copy uses its own App Group.
    static let appGroupID = Bundle.main.object(forInfoDictionaryKey: "T4MAppGroup") as? String
        ?? "group.com.type4me.ios"
    /// From Signing.xcconfig too, so a development copy can sit next to the
    /// TestFlight one without both claiming `type4me://`.
    static let urlScheme = Bundle.main.object(forInfoDictionaryKey: "T4MURLScheme") as? String
        ?? "type4me"

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var ipcDirectory: URL? {
        guard let url else { return nil }
        let dir = url.appendingPathComponent("ipc", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var commandsDirectory: URL? {
        guard let ipc = ipcDirectory else { return nil }
        let dir = ipc.appendingPathComponent("commands", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var stateFile: URL? { ipcDirectory?.appendingPathComponent("state.json") }

    /// Written by the keyboard; the app deletes them, and adds to them from a
    /// preference file.
    static var phraseHistoryFile: URL? { url?.appendingPathComponent("phrases.json") }
    static var forgottenPhrasesFile: URL? { url?.appendingPathComponent("forgotten.json") }
    static var pickHistoryFile: URL? { url?.appendingPathComponent("picks.json") }
    static var correctionsFile: URL? { url?.appendingPathComponent("corrections.json") }
    static var typedTextFile: URL? { url?.appendingPathComponent("typed.json") }
    /// For the user to look up in the app, with how much there was by day of
    /// what has left it. Leaves the phone only sealed, for iCloud Sync.
    static var typingLogFile: URL? { url?.appendingPathComponent("typing-log.json") }
    /// Where development builds had those totals. Taken into the log.
    static var typingTotalsFile: URL? { url?.appendingPathComponent("typing-totals.json") }

    /// How the last inputs went, for the user to share when typing goes wrong.
    /// Never sent by itself.
    static var typingTracesFile: URL? { url?.appendingPathComponent("typing-traces.json") }

    /// The user's own list, so clearing what was learned leaves it.
    static var blockedWordsFile: URL? { url?.appendingPathComponent("blocked.json") }

    /// The App Group can't be reached, so nothing can be said to be deleted.
    struct Unavailable: Error {}

    /// Everything the keyboard has learned from what was typed with it.
    static func clearTypingHistory() throws {
        // First, so that the user's other iPhones hear of it in any case.
        SharedSettings.noteCleared(.learning)
        let files = [phraseHistoryFile, forgottenPhrasesFile, pickHistoryFile, correctionsFile].compactMap { $0 }
        try attemptAll([{ try clearTypedRecords() }, { try clearTypedText() }] + files.map { file in { try delete(file) } })
    }

    /// What the app shows of what was typed: the history on Home and the
    /// typing reports.
    static func clearTypedRecords(log: URL? = typingLogFile, earlierTotals: URL? = typingTotalsFile, traces: URL? = typingTracesFile) throws {
        try attemptAll([{ try clearTypingLog(log, earlierTotals: earlierTotals) }, { try clearTypingTraces(traces) }])
    }

    /// The text on Home and its totals. What was typed before it and isn't
    /// saved yet never will be, even when deleting what is saved fails.
    static func clearTypingLog(_ log: URL? = typingLogFile, earlierTotals: URL? = typingTotalsFile, endingBy ways: [(URL) throws -> Void] = FileLock.waysToEnd) throws {
        guard let log else { throw Unavailable() }
        if log == typingLogFile { SharedSettings.noteCleared(.typing) }
        try attemptAll([
            // First, so that what the keyboard hasn't saved yet can't follow.
            { try FileLock.endGeneration(of: log, by: ways) },
            { try deleteWaitingText(of: log) },
            {
                try FileLock.holding(log) {
                    try attemptAll([{ try delete(log) }, { if let earlierTotals { try delete(earlierTotals) } }])
                }
            },
        ])
    }

    /// Development builds put text that couldn't be saved in a folder of its
    /// own. Nothing reads that any more.
    static func deleteWaitingText(of log: URL) throws { try delete(log.appendingPathExtension("waiting")) }

    /// The sentences kept for the text model. As with the log, what isn't saved
    /// yet never will be.
    static func clearTypedText(_ file: URL? = typedTextFile, endingBy ways: [(URL) throws -> Void] = FileLock.waysToEnd) throws {
        guard let file else { throw Unavailable() }
        if file == typedTextFile { SharedSettings.noteCleared(.sentences) }
        try attemptAll([
            { try FileLock.endGeneration(of: file, by: ways) },
            // Even when the lock can't be had, and again with it, as the
            // keyboard may have been saving.
            { try delete(file) },
            { try FileLock.holding(file) { try delete(file) } },
        ])
    }

    /// What is still being typed or saved doesn't come back afterwards.
    static func clearTypingTraces(_ file: URL? = typingTracesFile) throws {
        guard let file else { throw Unavailable() }
        SharedSettings.typingTracesClearedAt = Date()
        // Also when the lock can't be had, as in `clearTypedText`.
        try attemptAll([{ try delete(file) }, { try FileLock.holding(file) { try delete(file) } }])
    }

    /// One that fails doesn't keep the others from running. Throws the first
    /// error.
    private static func attemptAll(_ steps: [() throws -> Void]) throws {
        var failure: Error?
        for step in steps {
            do { try step() } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }

    private static func delete(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
    }

    /// Kept, as making one is slow and every `L` reads it. It still sees what
    /// the other process writes.
    static let defaults = UserDefaults(suiteName: appGroupID)

    /// Links the keyboard opens to hand control to the app.
    enum Link {
        /// Start the voice session and show the "go back" screen.
        static let startSession = URL(string: "\(urlScheme)://session?start=1")!
        /// Open the app on its Settings tab.
        static let settings = URL(string: "\(urlScheme)://settings")!
        /// Open Settings › AI Assist.
        static let assist = URL(string: "\(urlScheme)://settings/assist")!
    }
}

/// What the user can clear, each apart.
enum ClearedPart: String, CaseIterable {
    /// What the keyboard learned.
    case learning
    /// The recent sentences for the text model.
    case sentences
    case dictation, typing

    var storageKey: String { rawValue + "ClearedAt" }
}

/// Small settings both processes read. The app owns nearly all of them.
enum SharedSettings {
    enum Key {
        static let selectedMode = "selectedMode"
        static let dictationCleanup = "dictationCleanup"
        /// Nobody chose it, so what another iPhone has goes first.
        static let dictationCleanupIsDefault = "dictationCleanupIsDefault"
        static let simplifiedKeyboardNotice = "simplifiedKeyboardNotice"
        static let translationTarget = "translationTarget"
        static let lastRewriteStyle = "lastRewriteStyle"
        static let keyboardAssistConsent = "keyboardAssistConsent"
        static let keyboardAssistIsSeparate = "keyboardAssistIsSeparate"
        static let llmConfigured = "llmConfigured"
        static let asrConfigured = "asrConfigured"
        static let keyboardLastSeen = "keyboardLastSeen"
        static let keyboardHostIsSelf = "keyboardHostIsSelf"
        static let keyboardDemo = "keyboardDemo"
        static let keyHaptics = "keyHaptics"
        static let keySounds = "keySounds"
        static let fullWidthPunctuation = "fullWidthPunctuation"
        static let intelliSenseContext = "intelliSenseContext"
        static let keyboardClipboard = "keyboardClipboard"
        static let keyboardSuggestions = "keyboardSuggestions"
        static let keyboardLearnsPicks = "keyboardLearnsPicks"
        static let keyboardRanksHere = "keyboardRanksHere"
        static let keyboardLearnsCorrections = "keyboardLearnsCorrections"
        static let keyboardRemembersText = "keyboardRemembersText"
        static let keyboardKeepsHistory = "keyboardKeepsHistory"
        static let keyboardKeepsTraces = "keyboardKeepsTraces"
        static let typingTracesClearedAt = "typingTracesClearedAt"
        static let appFrontSince = "appFrontSince"
        static let keyboardRecording = "keyboardRecording"
        static let keyboardTyping = "keyboardTyping"
        static let keyboardFuzzyPairs = "keyboardFuzzyPairs"
        static let keyboardCorrectsKeys = "keyboardCorrectsKeys"
        static let keyboardRankingConsent = "keyboardRankingConsent"
        static let keyboardNames = "keyboardNames"
        static let keyboardProofreading = "keyboardProofreading"
        static let keyboardProofreadingRecord = "keyboardProofreadingRecord"
        static let quickPhrases = "quickPhrases"
        static let quickPhraseAddress = "quickPhraseAddress"
    }

    /// Whether the keyboard has a typing layer beside the voice panel. nil
    /// until the user chooses, and when unreadable; what that means is up to
    /// `TypingMemory.typingEnabled`.
    static var keyboardTyping: Bool? {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardTyping) as? Bool }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardTyping) }
    }

    /// nil until the user chooses, and when unreadable.
    static var keyboardFuzzyPairs: FuzzyPairs? {
        get { (SharedContainer.defaults?.object(forKey: Key.keyboardFuzzyPairs) as? Int).map(FuzzyPairs.init) }
        set { SharedContainer.defaults?.set(newValue?.rawValue, forKey: Key.keyboardFuzzyPairs) }
    }

    /// nil until the user chooses, and when unreadable.
    static var keyboardCorrectsKeys: Bool? {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardCorrectsKeys) as? Bool }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardCorrectsKeys) }
    }

    /// Written by the user in the app, so in backups, unlike what the keyboard
    /// learns.
    static var quickPhrases: [String] {
        get { SharedContainer.defaults?.stringArray(forKey: Key.quickPhrases) ?? [] }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.quickPhrases) }
    }

    static var quickPhraseAddress: String {
        get { SharedContainer.defaults?.string(forKey: Key.quickPhraseAddress) ?? "" }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.quickPhraseAddress) }
    }

    /// The `TypingConsent` key the user's agreement holds for right now.
    static var keyboardRankingConsent: String? {
        get { SharedContainer.defaults?.string(forKey: Key.keyboardRankingConsent) }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardRankingConsent) }
    }

    static var keyboardProofreading: ProofreadingMode {
        get { SharedContainer.defaults?.string(forKey: Key.keyboardProofreading).flatMap(ProofreadingMode.init) ?? .manual }
        set { SharedContainer.defaults?.set(newValue.rawValue, forKey: Key.keyboardProofreading) }
    }

    /// How many fixes of each kind were kept or undone. No text, and only on
    /// this phone.
    static var keyboardProofreadingRecord: Data? {
        get { SharedContainer.defaults?.data(forKey: Key.keyboardProofreadingRecord) }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardProofreadingRecord) }
    }

    /// The user's hotwords in English, which the keyboard reads among pinyin.
    static var keyboardNames: [String] {
        get { SharedContainer.defaults?.stringArray(forKey: Key.keyboardNames) ?? [] }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardNames) }
    }

    /// The same for AI Assist: rewriting, translating, replies and commands.
    /// Smart Ranking's agreement covered those before they had their own, and
    /// does until the app has told them apart.
    static var keyboardAssistConsent: String? {
        get {
            guard let defaults = SharedContainer.defaults else { return nil }
            return defaults.bool(forKey: Key.keyboardAssistIsSeparate) ? defaults.string(forKey: Key.keyboardAssistConsent) : keyboardRankingConsent
        }
        set {
            SharedContainer.defaults?.set(newValue, forKey: Key.keyboardAssistConsent)
            SharedContainer.defaults?.set(true, forKey: Key.keyboardAssistIsSeparate)
        }
    }

    /// Experimental: dictate in the keyboard alone, recording through a
    /// hidden web view, without the app. Off by default.
    static var keyboardRecording: Bool {
        get { SharedContainer.defaults?.bool(forKey: Key.keyboardRecording) ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardRecording) }
    }

    /// The keyboard offers what was just copied. Off by default: until the
    /// user allows pasting from other apps, iOS asks on every read.
    static var keyboardClipboard: Bool {
        get { SharedContainer.defaults?.bool(forKey: Key.keyboardClipboard) ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardClipboard) }
    }

    /// Phrases on the bar before anything is typed. Off until asked for: it
    /// remembers what is typed.
    static var keyboardSuggestions: Bool {
        get { SharedContainer.defaults?.bool(forKey: Key.keyboardSuggestions) ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardSuggestions) }
    }

    /// What the user put in place of a word comes first for its letters. On
    /// unless turned off: it only offers words, on this phone.
    static var keyboardLearnsCorrections: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardLearnsCorrections) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardLearnsCorrections) }
    }

    /// Candidates picked before come first. On unless turned off: it only
    /// orders candidates, on this phone.
    static var keyboardLearnsPicks: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardLearnsPicks) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardLearnsPicks) }
    }

    /// A small language model orders candidates, on this phone. On unless
    /// turned off; then the text model is asked about short words too.
    static var keyboardRanksHere: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardRanksHere) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardRanksHere) }
    }

    /// What was typed lately goes along with Smart Ranking's questions. Part of
    /// what the user agrees to there, and kept only while that is on.
    static var keyboardRemembersText: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardRemembersText) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardRemembersText) }
    }

    /// What was typed shows in the app's history. Off until the user turns it
    /// on. No service gets it, and iCloud Sync only sealed.
    static var keyboardKeepsHistory: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardKeepsHistory) as? Bool ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardKeepsHistory) }
    }

    /// How the last inputs went is kept for a typing report. Off until the
    /// user turns it on. It stays on this phone until the user shares it.
    static var keyboardKeepsTraces: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardKeepsTraces) as? Bool ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardKeepsTraces) }
    }

    /// Both were on by default at first. Where something was kept that way,
    /// they stay on: turning history on by hand starts it anew.
    static func keepEarlierRecordsOn(
        in defaults: UserDefaults? = SharedContainer.defaults,
        log: URL? = SharedContainer.typingLogFile, traces: URL? = SharedContainer.typingTracesFile
    ) {
        for (key, file) in [(Key.keyboardKeepsHistory, log), (Key.keyboardKeepsTraces, traces)] {
            guard let defaults, let file, defaults.object(forKey: key) == nil, FileManager.default.fileExists(atPath: file.path) else { continue }
            defaults.set(true, forKey: key)
        }
    }

    /// A report has typed text too, so never without Keep in History.
    static var recordsTraces: Bool { keyboardKeepsHistory && keyboardKeepsTraces }

    /// Whether the report on an input begun then may be kept.
    @Sendable static func keepsTrace(from date: Date) -> Bool {
        recordsTraces && typingTracesClearedAt.map { $0 < date } ?? true
    }

    static var typingTracesClearedAt: Date? {
        get { SharedContainer.defaults?.object(forKey: Key.typingTracesClearedAt) as? Date }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.typingTracesClearedAt) }
    }

    /// Tells the user's other iPhones that what they have from before goes too.
    static func noteCleared(_ part: ClearedPart, at date: Date = Date()) {
        SharedContainer.defaults?.set(date, forKey: part.storageKey)
    }

    /// This app is what the user is typing in, so searches and fixes of the
    /// history don't become part of it. Written by the app.
    static var appIsInFront: Bool {
        get { isInFront(since: SharedContainer.defaults?.object(forKey: Key.appFrontSince) as? Date) }
        set { SharedContainer.defaults?.set(newValue ? Date() : nil, forKey: Key.appFrontSince) }
    }

    /// An app that crashed never says that it left, so not for long.
    static func isInFront(since: Date?, now: Date = Date()) -> Bool {
        since.map { (0..<3_600).contains(now.timeIntervalSince($0)) } ?? false
    }

    /// Intelli Sense reads the text around the cursor and sends it to the
    /// text model with the dictation. Off, it still adapts to the kind of
    /// field but sends only the dictation. Defaults to on.
    static var intelliSenseContext: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.intelliSenseContext) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.intelliSenseContext) }
    }

    /// Key presses on the keyboard buzz and click. iOS doesn't tell
    /// third-party keyboards about the system keyboard-feedback switches, so
    /// the app keeps its own; both default to on.
    static var keyHaptics: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keyHaptics) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyHaptics) }
    }

    static var keySounds: Bool {
        get { SharedContainer.defaults?.object(forKey: Key.keySounds) as? Bool ?? true }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keySounds) }
    }

    /// The punctuation key types full-width marks. Unset until the user
    /// switches it from the key's menu; until then it follows the language.
    static var fullWidthPunctuation: Bool? {
        get { SharedContainer.defaults?.object(forKey: Key.fullWidthPunctuation) as? Bool }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.fullWidthPunctuation) }
    }

    /// DEBUG simulator screenshots: the keyboard plays a scripted dictation
    /// locally instead of talking to the app.
    static var keyboardDemo: Bool {
        get { SharedContainer.defaults?.bool(forKey: Key.keyboardDemo) ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardDemo) }
    }

    /// Until chosen or converted, what the mode picker was left on tells.
    /// Choosing settles `awaitsSimplifiedNotice` too.
    static var dictationCleanup: DictationCleanup {
        get {
            SharedContainer.defaults?.string(forKey: Key.dictationCleanup).map(DictationCleanup.init(stored:))
                ?? DictationCleanup(replacing: selectedMode)
        }
        set {
            confirmSimplifiedNotice()
            SharedContainer.defaults?.removeObject(forKey: Key.dictationCleanupIsDefault)
            SharedContainer.defaults?.set(newValue.stored, forKey: Key.dictationCleanup)
        }
    }

    /// Settles once what the mode picker was left on means, so that a library
    /// changed later doesn't change dictation. Run by the app, which owns the
    /// library, before anything can be imported into it.
    static func convertSelectedModeIfNeeded() {
        guard let defaults = SharedContainer.defaults, defaults.string(forKey: Key.dictationCleanup) == nil else { return }
        let cleanup = dictationCleanup
        defaults.set(!awaitsSimplifiedNotice, forKey: Key.simplifiedKeyboardNotice)
        defaults.set(cleanup.stored, forKey: Key.dictationCleanup)
        if defaults.string(forKey: Key.selectedMode) == nil { defaults.set(true, forKey: Key.dictationCleanupIsDefault) }
    }

    /// The mode picker was on something a tap on the mic no longer does, and
    /// the user hasn't been told yet. Once converted, a stored false says so.
    static var awaitsSimplifiedNotice: Bool {
        guard let defaults = SharedContainer.defaults else { return false }
        let settled = defaults.object(forKey: Key.simplifiedKeyboardNotice) as? Bool
        guard defaults.string(forKey: Key.dictationCleanup) == nil else { return settled == false }
        return settled != true && DictationCleanup.needsNotice(replacing: selectedMode)
    }

    /// Whether dictating and correcting may send the text around the cursor.
    /// Not before the user was told: it may not have been sent until now.
    static var sendsTextAroundCursor: Bool { intelliSenseContext && !awaitsSimplifiedNotice }

    static func confirmSimplifiedNotice() {
        SharedContainer.defaults?.set(true, forKey: Key.simplifiedKeyboardNotice)
    }

    /// What Translate translates into. Until chosen, as in the Translate mode.
    static var translationTarget: TranslationLanguage {
        get {
            SharedContainer.defaults?.string(forKey: Key.translationTarget).flatMap(TranslationLanguage.init(rawValue:))
                ?? DictationMode.translation.definition?.translationTarget ?? .english
        }
        set { SharedContainer.defaults?.set(newValue.rawValue, forKey: Key.translationTarget) }
    }

    /// How Rewrite was last asked for, a `RewriteStyle` raw value.
    static var lastRewriteStyle: String? {
        get { SharedContainer.defaults?.string(forKey: Key.lastRewriteStyle) }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.lastRewriteStyle) }
    }

    /// What the mode picker was left on. Only read, for `dictationCleanup`, and
    /// kept so that an earlier version still finds it.
    static var selectedMode: DictationMode {
        get {
            // A mode taken off the keyboard or deleted falls back to the
            // first one the keyboard still shows.
            if let raw = SharedContainer.defaults?.string(forKey: Key.selectedMode),
               let mode = DictationMode(rawValue: raw), DictationMode.menuOrder.contains(mode) {
                return mode
            }
            return DictationMode.keyboardOrder.first ?? .quick
        }
        set { SharedContainer.defaults?.set(newValue.rawValue, forKey: Key.selectedMode) }
    }

    static var llmConfigured: Bool {
        get { SharedContainer.defaults?.bool(forKey: Key.llmConfigured) ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.llmConfigured) }
    }

    static var asrConfigured: Bool {
        get { SharedContainer.defaults?.bool(forKey: Key.asrConfigured) ?? false }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.asrConfigured) }
    }

    /// Written by the keyboard each time it appears with Full Access, so the
    /// setup guide can tell that both steps are done.
    static var keyboardLastSeen: Date? {
        get { SharedContainer.defaults?.object(forKey: Key.keyboardLastSeen) as? Date }
        set { SharedContainer.defaults?.set(newValue, forKey: Key.keyboardLastSeen) }
    }
}
