import Foundation

/// Follows a suggested sentence that went into the field while the user
/// changes it, and keeps what became of it. Works on its own copy: the app's
/// send button empties the field before anyone can read it. Gives up when the
/// cursor or the text isn't where it should be.
@MainActor
final class SuggestionEdits {
    private struct Draft {
        let original: String
        /// What stands before it, to find it again. Empty at the start.
        let anchor: String
        var text: [Character]

        /// How much of the text is before the cursor.
        func place(_ before: String) -> Int? {
            stride(from: text.count, through: 0, by: -1).first {
                let start = String(text.prefix($0))
                return anchor.isEmpty ? before == start : before.hasSuffix(anchor + start)
            }
        }
    }

    private static let anchorLength = 8

    private let learner: CorrectionLearner
    private var draft: Draft?

    init(_ learner: CorrectionLearner) { self.learner = learner }

    /// `text` was suggested and went in after `before`.
    func began(_ text: String, after before: String) {
        guard learner.mayLearn(), CorrectionHistory.isSentence(PhraseHistory.withoutEnd(text)) else { return drop() }
        draft = Draft(original: text, anchor: String(before.suffix(Self.anchorLength)), text: Array(text))
    }

    func inserted(_ text: String, after before: String, replacing selected: String = "") {
        guard let place = place(before, selected) else { return drop() }
        let isAtEnd = place + selected.count == draft?.text.count
        let isMark = PhraseHistory.withoutEnd(text).isEmpty
        if PhraseHistory.isProse(text) || isMark && !isAtEnd {
            draft?.text.replaceSubrange(place..<place + selected.count, with: text)
        } else if !isAtEnd || text.contains(where: { $0.isLetter || $0.isNumber }) {
            return drop()
        } else {
            // A mark, a space or an emoji: the sentence ends here.
            draft?.text.removeLast(selected.count)
            finish()
        }
    }

    /// Before the character, or what is selected, goes.
    func deleted(after before: String, selected: String = "") {
        guard let place = place(before, selected) else { return drop() }
        if !selected.isEmpty {
            draft?.text.removeSubrange(place..<place + selected.count)
        } else if place > 0 {
            draft?.text.remove(at: place - 1)
        } else {
            drop()
        }
    }

    /// The text was sent, or the user went on to something else.
    func finish() {
        guard let draft else { return }
        self.draft = nil
        let old = PhraseHistory.withoutEnd(draft.original), new = PhraseHistory.withoutEnd(String(draft.text))
        if new == old { return learner.history.kept(old, for: old, isWord: true) }
        guard Self.isEdit(old, new), !learner.isSensitive(old), !learner.isSensitive(new) else { return }
        learner.history.record(sentence: old, right: new)
    }

    func drop() { draft = nil }

    private func place(_ before: String, _ selected: String) -> Int? {
        guard let draft, learner.mayLearn(), let place = draft.place(before),
              draft.text.dropFirst(place).starts(with: selected) else { return nil }
        return place
    }

    /// The same sentence said another way: not one that merely went on or was
    /// cut short, and not a different one.
    private static func isEdit(_ old: String, _ new: String) -> Bool {
        !new.hasPrefix(old) && !old.hasPrefix(new) && CorrectionHistory.distance(old, new) * 2 <= old.count
    }
}

extension CorrectionLearner {
    /// `texts` the way the user would put them. Changed once, the user's
    /// version goes before the other; changed again, it takes its place.
    @MainActor
    func edited(_ texts: [String], before: String, except blocked: Set<String>) -> [String] {
        func versions(of text: String, seen: Set<String>) -> [String] {
            let sentence = PhraseHistory.withoutEnd(text)
            guard let own = history.sentence(for: sentence), !blocked.contains(own.text), !seen.contains(own.text) else { return [text] }
            // Just said.
            guard !before.contains(own.text) else { return [] }
            let better = versions(of: own.text + text.dropFirst(sentence.count), seen: seen.union([sentence]))
            return own.count > 1 ? better : better + [text]
        }
        var kept: [String] = []
        for text in texts.flatMap({ versions(of: $0, seen: []) }) where !kept.contains(text) { kept.append(text) }
        return Array(kept.prefix(PhraseSuggester.maxShown))
    }
}
