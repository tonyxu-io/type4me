import Foundation

/// Follows what the keys put into the field, and keeps it once the user moves
/// on. Until then deleting takes it back.
@MainActor
final class TypedTextRecorder {
    private static let maxPending = 1_000

    /// For the text model.
    private let history: TypedTextHistory?
    /// Whether what is typed in this field may be kept for it.
    private let mayKeep: () -> Bool
    /// For the user, in the app.
    private let log: TypingLog?
    private let mayLog: () -> Bool
    /// Whether the user is typing in the app itself, which isn't logged.
    private let isInOwnApp: () -> Bool
    private let isSensitive: (String) -> Bool
    private var pending: [TypedPiece] = []
    /// What all of `pending` may go into: the generation of each before
    /// `pending` began, or nil where it may not.
    private var goes: (toHistory: Data?, toLog: Data?)

    init(history: TypedTextHistory?, mayKeep: @escaping () -> Bool, log: TypingLog? = nil, mayLog: @escaping () -> Bool = { false }, isInOwnApp: @escaping () -> Bool = { false }, isSensitive: @escaping (String) -> Bool) {
        self.history = history
        self.mayKeep = mayKeep
        self.log = log
        self.mayLog = mayLog
        self.isInOwnApp = isInOwnApp
        self.isSensitive = isSensitive
    }

    /// Right before each `inserted`. The app may clear either at any time, also
    /// between the two, and what is in the field by then counts as cleared.
    func willInsert(after before: String) {
        if !follows(before) { finish() }
        guard pending.isEmpty else { return }
        goes.toHistory = mayKeep() ? history?.startGeneration() : nil
        goes.toLog = mayLog() && !isInOwnApp() ? log?.startGeneration() : nil
    }

    /// Asks again what may be kept, as the new text may make the field private.
    func inserted(_ text: String, from source: CorrectionTracker.Source? = nil) {
        if !mayKeep() { goes.toHistory = nil }
        if !mayLog() || isInOwnApp() { goes.toLog = nil }
        guard goes.toHistory != nil || goes.toLog != nil else {
            pending = []
            return
        }
        pending.add(TypedPiece(text, from: source))
        if pending.text.count >= Self.maxPending { finish() }
    }

    func deleted() { pending.removeLastCharacter() }

    /// Asks once more, as the user may have turned it off or the field become
    /// private since the last key. Not about the app: opening it is what ends
    /// text typed elsewhere.
    func finish() {
        guard !pending.isEmpty else { return }
        let pieces = pending
        pending = []
        guard !isSensitive(pieces.text) else { return }
        if let generation = goes.toHistory, mayKeep() { history?.record(pieces.text, since: generation) }
        if let generation = goes.toLog, mayLog() { log?.record(pieces, since: generation) }
    }

    /// The cursor is where the last key left it. The field may show only the
    /// end of what it holds.
    private func follows(_ before: String) -> Bool {
        let text = pending.text
        return text.isEmpty || before.hasSuffix(text) || (!before.isEmpty && text.hasSuffix(before))
    }
}

extension TypedPiece {
    init(_ text: String, from source: CorrectionTracker.Source?) {
        self.init(text: text)
        switch source {
        case .pinyin(let pick)? where pick.syllables.count == text.count: syllables = pick.syllables
        case .word(let letters)? where !text.hasPrefix(letters): typed = letters
        default: break
        }
    }
}
