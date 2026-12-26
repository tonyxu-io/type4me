import Foundation

/// What can be done with the text or a copied message, at the end of the bar.
/// Each is there only where it can work now.
enum AssistChip: Hashable {
    case translate, rewrite, reply, quickPhrases
}

/// What the chips go by, besides the text before the cursor.
struct AssistContext: Equatable {
    /// The user agreed to it, there is a text model, and this isn't a field
    /// for a name, an address or a secret.
    var mayRewrite = false
    var mayReply = false
    /// Off, only what the user selected may be used.
    var readsField = true
    var selection = ""
    /// Something was copied a moment ago and hasn't been dealt with. What it
    /// is hasn't been read.
    var hasNewCopy = false
    var hasPhrases = false

    /// From the left. The last one ends at the bar's edge, so that a chip
    /// stays where it is when another comes.
    func chips(kind: TypingField.Kind, before: String, isEmpty: Bool) -> [AssistChip] {
        var chips: [AssistChip] = []
        if kind == .text {
            if mayRewrite, selection.isEmpty ? readsField && RewriteSource.isWorthRewriting(before) : RewriteSource.canRewrite(selection: selection) {
                chips += [.translate, .rewrite]
            }
            if mayReply, hasNewCopy { chips.append(.reply) }
        }
        // Sends nothing, so an address can be put in an address field.
        if isEmpty, hasPhrases, !chips.contains(.reply) { chips.append(.quickPhrases) }
        return chips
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
