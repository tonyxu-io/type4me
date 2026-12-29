import Foundation

/// One mode the user keeps in the app. Built-in modes carry their prompt in
/// code (`ModePrompts`); custom ones carry the user's own prompt.
struct ModeDefinition: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// Polishes with what the keyboard can see of the field: the text
        /// around the cursor and the kind of field. Its prompt is built in
        /// code from the shared Mac core, so it has none to edit.
        case intelliSense
        case quick
        case formalWriting
        /// The Mac's Translation mode. The raw value predates choosing a
        /// target language; it stays so stored libraries and history match.
        case translation = "translateEnglish"
        case agentMode
        case custom
    }

    /// Stable ID, persisted in history and sent over IPC. Built-in modes use
    /// their kind's raw value.
    var id: String
    var kind: Kind
    /// The user's own name. nil renders the built-in name in the current
    /// language; custom modes always have one.
    var name: String?
    /// Custom modes only. `{text}` is replaced with the transcript; without it
    /// the prompt is sent as the system message and the transcript as the user one.
    var prompt: String = ""
    var onKeyboard: Bool
    /// Translation only: a Mac `TranslationLanguage` code. nil means English.
    var targetLanguage: String?
    /// The mode's own punctuation, a Mac `ModePunctuationMode` raw value.
    /// nil follows Settings › Text Output.
    var punctuation: String?
    /// Recognized text shorter than this many characters skips the text
    /// model. nil or 0 always runs it.
    var shortTextExemption: Int?

    var translationTarget: TranslationLanguage {
        targetLanguage.flatMap(TranslationLanguage.init(rawValue:)) ?? .english
    }

    var isBuiltIn: Bool { kind != .custom }

    /// Something the user wrote to clean up dictation with: a mode of their
    /// own, or a built-in one with an edited prompt.
    var isOwnCleanup: Bool {
        switch kind {
        case .custom: return true
        case .formalWriting, .agentMode: return !prompt.isEmpty
        case .intelliSense, .quick, .translation: return false
        }
    }

    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return Self.builtInName(kind, target: translationTarget)
    }

    /// Translation shows its target, short enough for a keyboard chip.
    static func builtInName(_ kind: Kind, target: TranslationLanguage) -> String {
        guard kind == .translation else { return builtInName(kind) }
        return builtInName(kind) + " · " + target.shortTag
    }

    static func builtInName(_ kind: Kind) -> String {
        switch kind {
        case .intelliSense: return L("智能感知", "Intelli Sense")
        case .quick: return L("快速", "Quick")
        case .formalWriting: return L("语音润色", "Voice Polish")
        case .translation: return L("翻译", "Translate")
        case .agentMode: return L("代办", "Handle It")
        case .custom: return L("自定义模式", "Custom Mode")
        }
    }

    static func builtIn(_ kind: Kind) -> ModeDefinition {
        ModeDefinition(id: kind.rawValue, kind: kind, name: nil, onKeyboard: true)
    }
}

/// The user's modes in display order, shared with the keyboard through the
/// App Group. The app edits it; the keyboard only reads it.
enum ModeLibrary {
    private static let key = "modes.v1"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: (data: Data, modes: [ModeDefinition])?

    /// The Mac modes that make sense on a phone keyboard. Mac Action and Ask
    /// Anything need the Mac; Prompt Optimizer stays there too. Intelli Sense
    /// leads; Voice Polish stays in the library, off the keyboard.
    static let defaults: [ModeDefinition] = [
        .builtIn(.intelliSense), .builtIn(.quick), .builtIn(.translation), .builtIn(.agentMode),
        offKeyboard(.builtIn(.formalWriting)),
    ]

    private static func offKeyboard(_ mode: ModeDefinition) -> ModeDefinition {
        var mode = mode
        mode.onKeyboard = false
        return mode
    }

    private static let intelliSenseMigrationKey = "modes.intelliSenseAdded"

    /// Libraries saved before the iPhone had Intelli Sense: put it first on
    /// the keyboard in Voice Polish's place, once. Run by the app, which
    /// owns the library; a later rearrangement by the user is left alone.
    static func addIntelliSenseIfNeeded() {
        guard let store = SharedContainer.defaults,
              !store.bool(forKey: intelliSenseMigrationKey) else { return }
        store.set(true, forKey: intelliSenseMigrationKey)
        guard store.data(forKey: key) != nil else { return }
        all = withIntelliSenseFirst(all)
    }

    static func withIntelliSenseFirst(_ modes: [ModeDefinition]) -> [ModeDefinition] {
        var modes = modes
        var intelliSense = modes.first { $0.kind == .intelliSense } ?? .builtIn(.intelliSense)
        modes.removeAll { $0.kind == .intelliSense }
        intelliSense.onKeyboard = true
        modes.insert(intelliSense, at: 0)
        if let polish = modes.firstIndex(where: { $0.kind == .formalWriting && $0.onKeyboard }) {
            modes[polish].onKeyboard = false
        }
        return modes
    }

    static var all: [ModeDefinition] {
        get {
            guard let data = SharedContainer.defaults?.data(forKey: key) else { return defaults }
            lock.lock()
            defer { lock.unlock() }
            if let cache, cache.data == data { return cache.modes }
            guard let decoded = try? JSONDecoder().decode([StoredMode].self, from: data) else { return defaults }
            let modes = repaired(decoded.compactMap(\.mode))
            cache = (data, modes)
            return modes
        }
        set {
            guard let data = try? JSONEncoder().encode(repaired(newValue)) else { return }
            if isDamaged { SharedContainer.defaults?.set(true, forKey: restartKey) }
            SharedContainer.defaults?.set(data, forKey: key)
        }
    }

    // MARK: - iCloud Sync

    private static let restartKey = "modes.restarted"

    private static var isDamaged: Bool {
        SharedContainer.defaults?.data(forKey: key).map { (try? JSONDecoder().decode([StoredMode].self, from: $0)) == nil } ?? false
    }

    /// The library was damaged and began anew, so what isn't in it wasn't
    /// deleted.
    static var hasRestarted: Bool { SharedContainer.defaults?.bool(forKey: restartKey) ?? false }
    static func forgetRestart() { SharedContainer.defaults?.removeObject(forKey: restartKey) }

    /// The user's own modes and the built-in ones they changed. The order
    /// doesn't sync. nil while there is no library yet, or it is damaged.
    static var synced: [ModeDefinition]? {
        guard SharedContainer.defaults?.data(forKey: key) != nil, !isDamaged else { return nil }
        return all.filter { !defaults.contains($0) }
    }

    static func replaceSynced(_ modes: [ModeDefinition]) { all = merged(modes, into: all) }

    /// In the order of `current`, new ones last. Built-in ones that aren't in
    /// `modes` are as they came.
    static func merged(_ modes: [ModeDefinition], into current: [ModeDefinition]) -> [ModeDefinition] {
        let known = current.compactMap { mode in modes.first { $0.id == mode.id } ?? defaults.first { $0.id == mode.id } }
        return known + modes.filter { mode in !current.contains { $0.id == mode.id } }
    }

    /// Shown on the keyboard, in library order.
    static var keyboardModes: [ModeDefinition] {
        all.filter(\.onKeyboard)
    }

    static func definition(for id: String) -> ModeDefinition? {
        all.first { $0.id == id }
    }

    /// Built-in modes can't be deleted, so put back any that went missing,
    /// drop duplicate IDs, and keep at least one mode on the keyboard.
    private static func repaired(_ modes: [ModeDefinition]) -> [ModeDefinition] {
        var seen = Set<String>()
        var result = modes.filter { seen.insert($0.id).inserted }
        for builtIn in defaults where !seen.contains(builtIn.id) {
            var restored = builtIn
            restored.onKeyboard = false
            result.append(restored)
        }
        if !result.contains(where: \.onKeyboard), let index = result.firstIndex(where: { $0.kind == .quick }) {
            result[index].onKeyboard = true
        }
        return result
    }
}

/// One library entry as stored. Kinds this build doesn't know are dropped
/// instead of failing the whole library.
private struct StoredMode: Decodable {
    let mode: ModeDefinition?

    init(from decoder: Decoder) throws {
        mode = try? ModeDefinition(from: decoder)
    }
}

/// A mode as the keyboard, IPC and history refer to it: just its stable ID.
/// Encodes as the bare string, so history and IPC written before custom
/// modes existed still decode.
struct DictationMode: RawRepresentable, Hashable, Codable, Identifiable, Sendable {
    let rawValue: String

    init?(rawValue: String) {
        guard !rawValue.isEmpty else { return nil }
        self.rawValue = rawValue
    }

    init(_ definition: ModeDefinition) {
        rawValue = definition.id
    }

    private init(id: String) {
        rawValue = id
    }

    static let intelliSense = DictationMode(id: ModeDefinition.Kind.intelliSense.rawValue)
    static let quick = DictationMode(id: ModeDefinition.Kind.quick.rawValue)
    static let formalWriting = DictationMode(id: ModeDefinition.Kind.formalWriting.rawValue)
    static let translation = DictationMode(id: ModeDefinition.Kind.translation.rawValue)
    static let agentMode = DictationMode(id: ModeDefinition.Kind.agentMode.rawValue)

    var id: String { rawValue }

    var definition: ModeDefinition? { ModeLibrary.definition(for: rawValue) }

    var kind: ModeDefinition.Kind {
        definition?.kind ?? ModeDefinition.Kind(rawValue: rawValue) ?? .custom
    }

    var title: String {
        if let definition { return definition.displayName }
        if let kind = ModeDefinition.Kind(rawValue: rawValue), kind != .custom {
            return ModeDefinition.builtInName(kind)
        }
        return L("已删除的模式", "Deleted Mode")
    }

    /// An SF Symbol, for where the name doesn't fit. Same symbols as the Mac mode list.
    var symbol: String {
        switch kind {
        case .intelliSense: return "sparkles"
        case .quick: return "bolt"
        case .formalWriting: return "wand.and.stars"
        case .translation: return "character.book.closed"
        case .agentMode: return "paperplane"
        case .custom: return "slider.horizontal.3"
        }
    }

    var processingLabel: String {
        switch kind {
        case .intelliSense: return L("整理中", "Polishing")
        case .quick: return L("识别中", "Recognizing")
        case .formalWriting: return L("润色中", "Polishing")
        case .translation: return L("翻译中", "Translating")
        case .agentMode: return L("处理中", "Handling")
        case .custom: return L("处理中", "Processing")
        }
    }

    var usesLLM: Bool { kind != .quick }

    /// Those that were on the keyboard while it had a mode picker.
    static var keyboardOrder: [DictationMode] {
        ModeLibrary.keyboardModes.map(DictationMode.init)
    }

    /// What could be picked then. Voice Polish was off the dial from the
    /// start, not because the user took it off, so it is here either way.
    static var menuOrder: [DictationMode] {
        let shown = keyboardOrder
        let main = [quick, formalWriting, translation, intelliSense].filter { $0 == formalWriting || shown.contains($0) }
        return main + shown.filter { !main.contains($0) }
    }

    /// Every mode in the library, for filters and pickers in the app.
    static var allModes: [DictationMode] {
        ModeLibrary.all.map(DictationMode.init)
    }
}

extension TranslationLanguage {
    /// Compact label for keyboard chips: EN, JA, 简中 …
    var shortTag: String {
        switch self {
        case .simplifiedChinese: return L("简中", "ZH")
        case .traditionalChinese: return L("繁中", "ZH-TW")
        case .brazilianPortuguese: return "PT"
        default: return rawValue.uppercased()
        }
    }
}
