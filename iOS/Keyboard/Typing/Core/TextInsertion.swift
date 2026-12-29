import Foundation

/// Dictated, pasted or rewritten text or a quick phrase, plus what it took
/// the place of, so undo can put the original back.
struct TextInsertion: Equatable {
    let text: String
    var replaced: String?
    /// What was said, where cleaning it up changed the words. Undo brings
    /// this back first: the cleanup may be all that was wrong.
    var spoken: String?

    init(text: String, replaced: String? = nil, spoken: String? = nil) {
        self.text = text
        self.replaced = replaced
        self.spoken = spoken.flatMap { Self.hasSameWords($0, text) ? nil : $0 }
    }

    /// What undo leaves in place of `text`, and what a further undo takes
    /// out; nil when that was the last step.
    var undone: (text: String, next: TextInsertion?) {
        if let spoken { return (spoken, TextInsertion(text: spoken, replaced: replaced)) }
        return (replaced ?? "", nil)
    }

    /// Its end was corrected. nil when that wasn't all of it.
    func replacingEnd(_ old: String, with new: String) -> TextInsertion? {
        guard text.hasSuffix(old) else { return nil }
        return TextInsertion(text: text.dropLast(old.count) + new, replaced: replaced, spoken: spoken)
    }

    /// Not worth a step of its own: only marks, spaces or capitals differ.
    private static func hasSameWords(_ one: String, _ other: String) -> Bool {
        func words(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return words(one) == words(other)
    }
}
