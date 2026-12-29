/// What a correction changed, piece by piece, for the preview. Chinese is
/// compared by character, words in letters as a whole.
struct TextChanges: Equatable {
    enum Kind { case same, removed, added }

    struct Piece: Equatable {
        let kind: Kind
        var text: String
    }

    let pieces: [Piece]

    init(from old: String, to new: String) {
        let old = Self.tokens(old), new = Self.tokens(new)
        var removed = Set<Int>(), added = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var pieces: [Piece] = []
        func add(_ kind: Kind, _ text: String) {
            if pieces.last?.kind == kind { pieces[pieces.count - 1].text += text } else { pieces.append(Piece(kind: kind, text: text)) }
        }
        var i = 0, j = 0
        while i < old.count || j < new.count {
            // What went comes before what took its place.
            if i < old.count, removed.contains(i) {
                add(.removed, old[i])
                i += 1
            } else if j < new.count, added.contains(j) {
                add(.added, new[j])
                j += 1
            } else {
                add(.same, new[j])
                i += 1
                j += 1
            }
        }
        self.pieces = pieces
    }

    /// Places that differ. A replacement is one, not two.
    var count: Int {
        pieces.indices.filter { pieces[$0].kind != .same && ($0 == 0 || pieces[$0 - 1].kind == .same) }.count
    }

    private static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var inWord = false
        for character in text {
            let isWord = isWordPart(character)
            if isWord, inWord { tokens[tokens.count - 1].append(character) } else { tokens.append(String(character)) }
            inWord = isWord
        }
        return tokens
    }

    /// Letters of scripts that put spaces between words, and digits.
    private static func isWordPart(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first, first.value < 0x0E00 || (0x1E00...0x1FFF).contains(first.value) || first == "’" else { return false }
        return character.isLetter || character.isNumber || character == "'" || character == "’"
    }
}
