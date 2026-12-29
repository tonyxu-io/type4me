import Foundation

/// What a text put right in the history says about how it was typed or heard.
enum TypingFix {
    /// One word that should have been another.
    struct Lesson: Codable, Equatable {
        /// Letters of each character; empty for an English word.
        var syllables: [String]
        var input: String
        var right: String

        func teach(_ history: CorrectionHistory) {
            if syllables.isEmpty { history.record(word: input, right: right) } else { history.record(pinyin: syllables, right: right) }
        }

        func takeBack(from history: CorrectionHistory) {
            let entry = CorrectionHistory.Entry(input: input, syllables: syllables, right: right, count: 1, lastUsed: .distantPast)
            _ = history.undo(entry, before: nil)
        }
    }

    /// A word that speech recognition got wrong.
    struct Misheard: Equatable {
        var wrong: String
        var right: String
        /// Surely a name or term, so worth telling the speech service.
        var isTerm: Bool
    }

    // MARK: - Typed

    /// Only words typed the same way or misspelled. Another word altogether is
    /// a change of mind, and says nothing about the letters.
    static func lessons(from pieces: [TypedPiece], to fixed: String, isWord: (String) -> Bool, reading: (String) -> [String]? = reading) -> [Lesson] {
        let original = pieces.text
        let (old, new) = (tokens(original), tokens(fixed))
        // What each token became. Several for several can't be told apart
        // unless there are as many.
        var became = old.map { Optional($0.text) }
        for change in changes(old.map(\.text), new.map(\.text)) {
            if change.old.count == change.new.count {
                for (one, other) in zip(change.old, change.new) { became[one] = new[other].text }
            } else {
                for index in change.old { became[index] = nil }
                // 会 became 汇！: punctuation added beside a word doesn't hide it.
                let (words, others) = (change.old.filter { old[$0].isWord }, change.new.filter { new[$0].isWord })
                if words.count == others.count {
                    for (one, other) in zip(words, others) { became[one] = new[other].text }
                }
            }
        }

        var lessons: [Lesson] = []
        func add(_ lesson: Lesson) { if !lessons.contains(lesson) { lessons.append(lesson) } }
        var start = 0
        for piece in pieces {
            let end = start + piece.text.count
            defer { start = end }
            let inside = old.indices.filter { old[$0].start >= start && old[$0].start < end }
            if piece.syllables.isEmpty {
                for index in inside where became[index] != old[index].text {
                    guard let right = became[index] else { continue }
                    // The word the letters became comes first in its piece.
                    let isWhole = old[index].start == start && start + old[index].text.count <= end
                    let typed = isWhole ? piece.typed : nil
                    if let lesson = word(typed ?? old[index].text, right, stood: old[index].text, isWord) { add(lesson) }
                }
            } else if inside.count == piece.syllables.count {
                for lesson in pinyin(piece.syllables, Array(piece.text).map(String.init), inside.map { became[$0] }, reading) { add(lesson) }
            }
        }
        return lessons
    }

    private static func word(_ typed: String, _ right: String, stood: String, _ isWord: (String) -> Bool) -> Lesson? {
        guard let (input, right) = CorrectionHistory.normalized(typed, right) else { return nil }
        let other = right.lowercased()
        // Walk, walked: another form rather than a mistake.
        if input != other, input.hasPrefix(other) || other.hasPrefix(input), isWord(input) { return nil }
        // Close to the letters, or to the word they were made into.
        guard [input, stood.lowercased()].contains(where: {
            CorrectionHistory.distance($0, other) <= (max($0.count, other.count) < 5 ? 1 : 2)
        }) else { return nil }
        return Lesson(syllables: [], input: input, right: right)
    }

    private static func pinyin(_ syllables: [String], _ old: [String], _ became: [String?], _ reading: (String) -> [String]?) -> [Lesson] {
        let new = became.compactMap { $0 }
        guard new.count == old.count, new.allSatisfy({ $0.count == 1 }), new != old, PhraseHistory.isChinese(new.joined()),
              let read = reading(new.joined()), read.count == new.count
        else { return [] }
        let changed = old.indices.filter { old[$0] != new[$0] }
        guard changed.allSatisfy({ soundsAlike(syllables[$0], read[$0]) }) else { return [] }

        func lesson(_ range: Range<Int>) -> Lesson? {
            let part = Array(syllables[range])
            guard part.joined().count > 1, range.count <= CorrectionHistory.maxLength else { return nil }
            return Lesson(syllables: part, input: part.joined(), right: new[range].joined())
        }
        // The word as it was typed, and the part that was wrong where that is
        // a word too. Of a sentence, which isn't typed twice, only the parts.
        var parts: [Range<Int>] = []
        for index in changed {
            if let last = parts.last, index - last.upperBound < 2 {
                parts[parts.count - 1] = last.lowerBound..<index + 1
            } else {
                parts.append(index..<index + 1)
            }
        }
        if old.count > CorrectionHistory.maxLength {
            parts = parts.map { part in
                guard part.count == 1 else { return part }
                return part.lowerBound > 0 ? part.lowerBound - 1..<part.upperBound : part.lowerBound..<part.upperBound + 1
            }
        }
        return ([lesson(0..<old.count)] + parts.filter { $0.count > 1 && $0.count < old.count }.map(lesson)).compactMap { $0 }
    }

    /// The same syllable, begun, or with one slip or similar sound: s for shi.
    private static func soundsAlike(_ typed: String, _ read: String) -> Bool {
        if typed.isEmpty || read.isEmpty { return false }
        if typed.hasPrefix(read) || read.hasPrefix(typed) { return true }
        return max(typed.count, read.count) >= 3 && CorrectionHistory.distance(typed, read) <= 1
    }

    /// The pinyin of each character, without tones and with v for ü.
    static func reading(_ text: String) -> [String]? {
        guard let latin = text.applyingTransform(.toLatin, reverse: false) else { return nil }
        let plain = String(latin.precomposedStringWithCanonicalMapping.map { "üǖǘǚǜ".contains($0) ? "v" : $0 })
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let syllables = plain.split { !$0.isLetter }.map(String.init)
        return syllables.count == text.count ? syllables : nil
    }

    // MARK: - Dictated

    private static let termLength = 2...24
    static let maxMisheard = 3

    /// Words that sound like what stands there now. `word` widens a changed
    /// character to the word it is part of.
    static func misheard(from heard: String, to fixed: String, isWord: (String) -> Bool, word: (String, Range<Int>) -> Range<Int> = word) -> [Misheard] {
        let (old, new) = (tokens(heard), tokens(fixed))
        var found: [Misheard] = []
        for change in joined(changes(old.map(\.text), new.map(\.text)), old) where !change.old.isEmpty && !change.new.isEmpty {
            func trimmed(_ range: Range<Int>, of tokens: [Token]) -> String {
                tokens[range].map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            }
            let wrong = trimmed(change.old, of: old)
            let part = trimmed(change.new, of: new)
            guard !wrong.isEmpty, !part.isEmpty, isLikeness(wrong, part) else { continue }
            let first = new[change.new.lowerBound], last = new[change.new.upperBound - 1]
            let characters = Array(fixed)
            let place = first.start..<last.start + last.text.count
            let right = part.count > 1 ? part : String(characters[word(fixed, place)])
            guard termLength.contains(right.count), right.contains(where: \.isLetter),
                  !right.contains(where: { $0.isNewline || "，。！？；,!?;".contains($0) }),
                  !isOnlyCapitalized(wrong, right), !found.contains(where: { $0.right == right })
            else { continue }
            // 在 for 再 is grammar, and there for their a common word.
            let isCommon = part.count == 1 || right.split(separator: " ").allSatisfy {
                !$0.dropFirst().contains(where: \.isUppercase) && $0.allSatisfy { $0.isASCII && $0.isLetter } && isWord($0.lowercased())
            }
            found.append(Misheard(wrong: wrong, right: right, isTerm: !isCommon))
        }
        return Array(found.prefix(maxMisheard))
    }

    private static func isOnlyCapitalized(_ one: String, _ other: String) -> Bool {
        one.lowercased() == other.lowercased() && !other.dropFirst().contains(where: \.isUppercase)
    }

    /// At least half of the sounds are the same.
    private static func isLikeness(_ one: String, _ other: String) -> Bool {
        func letters(_ text: String) -> String {
            (text.applyingTransform(.toLatin, reverse: false) ?? text)
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        let (a, b) = (letters(one), letters(other))
        guard !a.isEmpty, !b.isEmpty, max(a.count, b.count) <= 80 else { return false }
        return CorrectionHistory.distance(a, b) <= max(1, max(a.count, b.count) / 2)
    }

    static func word(in text: String, around place: Range<Int>) -> Range<Int> {
        var result = place
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let end = start + text.distance(from: range.lowerBound, to: range.upperBound)
            if start < place.upperBound, end > place.lowerBound { result = min(result.lowerBound, start)..<max(result.upperBound, end) }
        }
        return result
    }

    // MARK: - Comparing

    struct Token: Equatable {
        var text: String
        /// In characters from the beginning.
        var start: Int
        var isWord: Bool { text.contains(where: \.isLetter) }
    }

    /// English words whole, everything else by the character.
    static func tokens(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var isInWord = false
        for (index, character) in text.enumerated() {
            let isLetter = character.isASCII && character.isLetter || character == "'" || character == "’"
            if isLetter, isInWord { tokens[tokens.count - 1].text.append(character) } else { tokens.append(Token(text: String(character), start: index)) }
            isInWord = isLetter
        }
        return tokens
    }

    /// "cube control" heard for kubectl is one change, though the space between
    /// them can count as unchanged.
    private static func joined(_ changes: [(old: Range<Int>, new: Range<Int>)], _ old: [Token]) -> [(old: Range<Int>, new: Range<Int>)] {
        var result: [(old: Range<Int>, new: Range<Int>)] = []
        for change in changes {
            if let last = result.last, last.new.isEmpty || change.new.isEmpty,
               change.old.lowerBound - last.old.upperBound == 1, old[last.old.upperBound].text == " " {
                result[result.count - 1] = (last.old.lowerBound..<change.old.upperBound, last.new.lowerBound..<change.new.upperBound)
            } else {
                result.append(change)
            }
        }
        return result
    }

    /// The stretches that differ, first to last.
    static func changes(_ old: [String], _ new: [String]) -> [(old: Range<Int>, new: Range<Int>)] {
        var (removed, inserted) = (Set<Int>(), Set<Int>())
        for change in new.difference(from: old) {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }
        var changes: [(old: Range<Int>, new: Range<Int>)] = []
        var (i, j) = (0, 0)
        while i < old.count || j < new.count {
            let start = (i, j)
            while removed.contains(i) { i += 1 }
            while inserted.contains(j) { j += 1 }
            if start != (i, j) { changes.append((start.0..<i, start.1..<j)) } else { (i, j) = (i + 1, j + 1) }
        }
        return changes
    }
}
