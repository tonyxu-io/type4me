import Foundation

/// The user's own corrections, and what may become one.
struct CorrectionLearner {
    let history: CorrectionHistory
    /// Whether what is typed in this field may be kept.
    var mayLearn: () -> Bool = { true }
    var isSensitive: (String) -> Bool = { _ in false }
    /// A word of its own, such as "form", is not simply a way to miss "from".
    var isWord: (String) -> Bool

    /// The word for `typed`, and whether space may take it. Changed only once
    /// it may have been a change of mind, or another slip.
    func word(for typed: String) -> (text: String, leads: Bool)? {
        history.word(for: typed).map { ($0.text, $0.count > 1) }
    }
}

/// Follows the words the keys put into the field and notices when one is
/// deleted or selected and another, typed much the same way, takes its place.
/// Works only from the text before the cursor, and gives up whenever that
/// isn't what it should be.
@MainActor
final class CorrectionTracker {
    /// What the letters were behind some text that goes in.
    enum Source {
        case pinyin(Pick)
        case word(String)
    }

    private struct Word {
        var input: String
        var syllables: [String]
        var text: String
        /// What stands before it, to find it again. Empty at the start.
        var anchor: String

        var isPinyin: Bool { !syllables.isEmpty }
    }

    private struct Edit {
        var word: Word
        /// Changed before it was ended by a space or mark.
        var isUnfinished = false
        /// The characters from `left` up to `end` are gone.
        var left: Int
        var end: Int
        var text = ""
        var syllables: [String] = []

        var shown: String { word.text.prefix(left) + text }
        var result: String { shown + word.text.dropFirst(end) }
    }

    private static let maxWords = 12
    private static let anchorLength = 4

    private let learner: CorrectionLearner
    private var words: [Word] = []
    private var edit: Edit?
    /// The English word being typed, letter by letter.
    private var run: Word?
    /// Learned once the next key shows that it was right.
    private var pending: [(phrase: String?, learn: () -> Void)] = []

    init(_ learner: CorrectionLearner) { self.learner = learner }

    /// The user doesn't want it learned after all.
    func forget(_ phrase: String) { pending.removeAll { $0.phrase == phrase } }

    // MARK: - What happens in the field

    func inserted(_ text: String, from source: Source? = nil, after before: String, replacing selected: String = "") {
        confirm()
        guard learner.mayLearn() else { return reset() }
        if !selected.isEmpty {
            leave(before)
            edit = find(selected, after: before)
        } else if let edit, !Self.isAtEnd(edit.shown, of: edit.word, before) {
            leave(before)
        }
        guard edit != nil else { return add(text, source, before) }
        if edit?.word.isPinyin == true { continuePinyin(text, source, before) } else { continueWord(text, source, before) }
    }

    /// Before the character, or what is selected, goes.
    func deleted(after before: String, selected: String = "") {
        pending = []
        guard learner.mayLearn() else { return reset() }
        guard selected.isEmpty else {
            leave(before)
            edit = find(selected, after: before)
            return
        }
        if var edit, Self.isAtEnd(edit.shown, of: edit.word, before) {
            if !edit.text.isEmpty {
                edit.text.removeLast()
                _ = edit.syllables.popLast()
            } else if edit.left > 0 {
                edit.left -= 1
            } else {
                self.edit = nil
                return
            }
            self.edit = edit
            return
        }
        leave(before)
        if var run, Self.isAtEnd(run.text, of: run, before) {
            guard run.text.count >= CorrectionHistory.wordLength.lowerBound else {
                self.run?.text.removeLast()
                if self.run?.text.isEmpty == true { self.run = nil }
                return
            }
            if run.input.isEmpty { run.input = run.text }
            edit = Edit(word: run, isUnfinished: true, left: run.text.count - 1, end: run.text.count)
            self.run = nil
            return
        }
        run = nil
        edit = find(endingAt: before)
    }

    /// The keyboard itself takes `text` back to put something else there.
    /// That says nothing about the user's words.
    func takenOut(_ text: String, after before: String) {
        interrupt(confirming: false)
        words.removeAll { word in
            guard !word.anchor.isEmpty else { return before.isEmpty }
            let place = word.anchor + word.text
            return (before + text).contains(place) && !before.contains(place)
        }
    }

    /// The user moved on, with the cursor still where it was.
    func finish(_ before: String) {
        if let edit, Self.isAtEnd(edit.shown, of: edit.word, before), edit.end == edit.word.text.count {
            if !edit.word.isPinyin { settle() }
        } else {
            leave(before)
        }
        confirm()
        edit = nil
        run = nil
    }

    /// Text changed other than by a key.
    func interrupt(confirming: Bool = true) {
        if confirming { confirm() } else { pending = [] }
        edit = nil
        run = nil
    }

    /// Another field, or one where nothing is kept.
    func reset() {
        interrupt()
        words = []
    }

    // MARK: - Words going in

    private func add(_ text: String, _ source: Source?, _ before: String) {
        if case .pinyin(let pick)? = source {
            run = nil
            // One syllable for each character, or there is no telling which
            // letters are whose.
            guard pick.syllables.count == text.count else { return }
            return commit(Word(input: pick.input, syllables: pick.syllables, text: text, anchor: Self.anchor(before)))
        }
        if let run, !Self.isAtEnd(run.text, of: run, before) { self.run = nil }
        var typed: String?
        if case .word(let letters)? = source, text.dropLast().allSatisfy(Self.isLetter) { typed = letters }
        var all = before
        for character in text {
            if Self.isLetter(character) {
                if run != nil {
                    run?.text.append(character)
                } else if !(all.last.map { Self.isLetter($0) || $0.isNumber } ?? false) {
                    run = Word(input: typed ?? "", syllables: [], text: String(character), anchor: Self.anchor(all))
                }
            } else {
                endRun()
            }
            all.append(character)
        }
    }

    private func endRun() {
        guard var word = run else { return }
        run = nil
        if word.input.isEmpty { word.input = word.text }
        commit(word)
    }

    private func commit(_ word: Word) {
        words = (words + [word]).suffix(Self.maxWords)
        pending.append((nil, { [learner] in
            learner.history.kept(word.text, for: word.input, isWord: !word.isPinyin, isMisspelled: !word.isPinyin && !learner.isWord(word.text))
        }))
    }

    private func confirm() {
        for change in pending { change.learn() }
        pending = []
    }

    // MARK: - One word in place of another

    private func continuePinyin(_ text: String, _ source: Source?, _ before: String) {
        guard case .pinyin(let pick)? = source, var edit else {
            self.edit = nil
            return add(text, source, before)
        }
        edit.text += text
        edit.syllables += pick.syllables
        self.edit = edit
        let gone = Array(edit.word.syllables[edit.left..<edit.end])
        if Self.soundsAlike(gone, edit.syllables) {
            settle()
        } else if edit.syllables.joined().count > gone.joined().count + 1 {
            self.edit = nil
            add(text, source, before)
        }
    }

    private func continueWord(_ text: String, _ source: Source?, _ before: String) {
        let letters = text.prefix(while: Self.isLetter)
        edit?.text += letters
        guard letters.count < text.count else { return }
        // A space in the middle makes it two words.
        if edit?.end == edit?.word.text.count { settle() }
        edit = nil
        if letters.isEmpty { add(text, source, before) }
    }

    /// The cursor is elsewhere. A changed word counts if it can be seen.
    private func leave(_ before: String) {
        if let edit, !edit.word.isPinyin, let place = before.range(of: edit.word.anchor + edit.result),
           !(before[place.upperBound...].first.map(Self.isLetter) ?? false) {
            settle()
        }
        edit = nil
    }

    private func settle() {
        guard let edit else { return }
        self.edit = nil
        let (old, right) = (edit.word, edit.result)
        guard !right.isEmpty else { return }
        var new = old
        new.text = right
        if right == old.text {
            replace(old, with: nil)
            commit(new)
        } else if old.isPinyin {
            learnPinyin(edit)
            // Corrected again, it is still these letters that were meant.
            replace(old, with: right.count == old.syllables.count ? new : nil)
        } else if right == old.input {
            // Our own correction was the mistake.
            replace(old, with: nil)
            commit(new)
        } else if isMisspelling(edit) {
            replace(old, with: new)
            learn(right, for: old.input) { $0.record(word: old.input, right: right) }
        } else {
            new.input = right
            replace(old, with: nil)
            commit(new)
        }
    }

    private func replace(_ old: Word, with new: Word?) {
        words.removeAll { $0.text == old.text && $0.anchor == old.anchor }
        if let new { words.append(new) }
    }

    private func learnPinyin(_ edit: Edit) {
        let (old, right) = (edit.word, edit.result)
        learn(right, for: old.text) { $0.record(pinyin: old.syllables, right: right) }
        // The part that was wrong, where that is a word too.
        let part = old.syllables[edit.left..<edit.end]
        if part.count > 1, part.count < old.syllables.count { learn(edit.text, for: old.text) { $0.record(pinyin: Array(part), right: edit.text) } }
    }

    private func learn(_ text: String, for wrong: String, _ record: @escaping (CorrectionHistory) -> Void) {
        guard !learner.isSensitive(text), !learner.isSensitive(wrong) else { return }
        pending.append((text, { [history = learner.history] in record(history) }))
    }

    private func isMisspelling(_ edit: Edit) -> Bool {
        let (wrong, right) = (edit.word.input.lowercased(), edit.result.lowercased())
        // Only taken from, it may be unfinished: te for teh.
        if edit.text.isEmpty, !learner.isWord(edit.result) { return false }
        if edit.isUnfinished, wrong.count != right.count { return false }
        // Walk, walked: another form rather than a mistake.
        if wrong != right, wrong.hasPrefix(right) || right.hasPrefix(wrong), learner.isWord(edit.word.input) { return false }
        return CorrectionHistory.distance(wrong, right) <= (max(wrong.count, right.count) < 5 ? 1 : 2)
    }

    /// The same letters, a longer or shorter spelling, or a slip in them.
    private static func soundsAlike(_ one: [String], _ other: [String]) -> Bool {
        let letters = (one.joined(), other.joined())
        if letters.0 == letters.1 || PickHistory.spellsAlike(one, other) { return true }
        guard one.count == other.count, letters.0.count >= 4 else { return false }
        return CorrectionHistory.distance(letters.0, letters.1) <= (letters.0.count < 8 ? 1 : 2)
    }

    // MARK: - Finding a word again

    private func find(endingAt before: String) -> Edit? {
        for word in words.reversed() {
            for end in stride(from: word.text.count, to: 0, by: -1) where Self.isAtEnd(String(word.text.prefix(end)), of: word, before) {
                return Edit(word: word, left: end - 1, end: end)
            }
        }
        return nil
    }

    private func find(_ selected: String, after before: String) -> Edit? {
        for word in words.reversed() {
            for left in 0..<word.text.count
            where word.text.dropFirst(left).hasPrefix(selected) && Self.isAtEnd(String(word.text.prefix(left)), of: word, before) {
                return Edit(word: word, left: left, end: left + selected.count)
            }
        }
        return nil
    }

    private static func isAtEnd(_ text: String, of word: Word, _ before: String) -> Bool {
        word.anchor.isEmpty ? before == text : before.hasSuffix(word.anchor + text)
    }

    private static func anchor(_ before: String) -> String { String(before.suffix(anchorLength)) }

    private static func isLetter(_ character: Character) -> Bool {
        character.isASCII && character.isLetter || character == "'" || character == "’"
    }
}
