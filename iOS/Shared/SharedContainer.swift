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
    static var pickHistoryFile: URL? { url?.appendingPathComponent("picks.json") }
    static var correctionsFile: URL? { url?.appendingPathComponent("corrections.json") }
    static var typedTextFile: URL? { url?.appendingPathComponent("typed.json") }

    /// The user's own list, so clearing what was learned leaves it.
    static var blockedWordsFile: URL? { url?.appendingPathComponent("blocked.json") }

    /// Everything the keyboard has learned from what was typed with it.
    static func clearTypingHistory() throws {
        for file in [phraseHistoryFile, pickHistoryFile, correctionsFile].compactMap({ $0 }) { try delete(file) }
        try clearTypedText()
    }

    static func clearTypedText() throws {
        if let typedTextFile { try delete(typedTextFile) }
    }

    private static func delete(_ file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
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
    }
}

/// Small settings both processes read. The app owns nearly all of them.
enum SharedSettings {
    private enum Key {
        static let selectedMode = "selectedMode"
        static let dictationCleanup = "dictationCleanup"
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
        static let keyboardRecording = "keyboardRecording"
        static let keyboardTyping = "keyboardTyping"
        static let keyboardFuzzyPairs = "keyboardFuzzyPairs"
        static let keyboardCorrectsKeys = "keyboardCorrectsKeys"
        static let keyboardRankingConsent = "keyboardRankingConsent"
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

    /// Until chosen, what the mode picker was left on tells.
    static var dictationCleanup: DictationCleanup {
        get {
            SharedContainer.defaults?.string(forKey: Key.dictationCleanup).map(DictationCleanup.init(stored:))
                ?? DictationCleanup(replacing: selectedMode)
        }
        set { SharedContainer.defaults?.set(newValue.stored, forKey: Key.dictationCleanup) }
    }

    /// The mode picker was on something a tap on the mic no longer does, and
    /// the user hasn't been told yet. Choosing how to clean up settles it too.
    static var awaitsSimplifiedNotice: Bool {
        guard let defaults = SharedContainer.defaults, !defaults.bool(forKey: Key.simplifiedKeyboardNotice),
              defaults.string(forKey: Key.dictationCleanup) == nil else { return false }
        return DictationCleanup.needsNotice(replacing: selectedMode)
    }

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
