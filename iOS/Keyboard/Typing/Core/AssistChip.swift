import Foundation

/// What fits the text best right now, as the one icon at the end of the bar.
/// It is there only where it can work.
enum AssistChip: Hashable {
    case correct, translate, rewrite, reply, quickPhrases, undo, redo
}

/// What that goes by, besides the text before the cursor.
struct AssistContext: Equatable {
    /// The user agreed to it, there is a text model, and this isn't a field
    /// for a name, an address or a secret.
    var mayRewrite = false
    var mayReply = false
    /// Off, only what the user selected may be used.
    var readsField = true
    var selection = ""
    /// Something was copied that hasn't been dealt with, and until when a
    /// reply to it is offered. What it is hasn't been read.
    var copyExpires: Date?
    var hasPhrases = false
    /// The last insertion can be taken back, or put back after that.
    var canUndo = false
    var canRedo = false

    func hasNewCopy(at now: Date) -> Bool { copyExpires.map { now < $0 } ?? false }

    /// A selection was made to be worked on, mostly to put it right; the panel
    /// has the other ways to rewrite it. Otherwise taking back what just
    /// went in is only useful now; the rest is in the assistant's panel too.
    func chip(kind: TypingField.Kind, before: String, isEmpty: Bool, isTyping: Bool, at now: Date) -> AssistChip? {
        let mayRewrite = mayRewrite && kind == .text
        if mayRewrite, RewriteSource.canRewrite(selection: selection) { return .correct }
        // The voice layer has a key for it.
        if isTyping, canUndo { return .undo }
        if isTyping, canRedo { return .redo }
        if mayRewrite, selection.isEmpty, readsField, RewriteSource.isWorthRewriting(before) { return .rewrite }
        if mayReply, kind == .text, hasNewCopy(at: now) { return .reply }
        // Sends nothing, so an address can be put in an address field.
        return isEmpty && hasPhrases ? .quickPhrases : nil
    }
}

extension RewriteSource {
    /// Four Chinese characters or three words, and no more than can be
    /// rewritten at once.
    static func isWorthRewriting(_ before: String) -> Bool {
        let text = before.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= maxLength else { return false }
        let characters = text.unicodeScalars.filter(\.properties.isIdeographic).count
        let words = text.split { !($0.isASCII && $0.isLetter) && $0 != "'" && $0 != "’" }.count
        return characters >= 4 || words >= 3
    }

    /// The user chose it, so any length will do.
    static func canRewrite(selection: String) -> Bool {
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.count <= maxLength
    }
}
