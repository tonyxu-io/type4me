import Foundation

/// What an English correction must pass before it is offered. The model
/// decides what was meant; this only keeps out replies that these letters
/// can't have been typed for, such as an answer, a synonym or the rest of a
/// sentence.
enum EnglishCorrection {
    /// The same where the model may have repeated what was `picked` before.
    static func checked(_ text: String, after picked: String, typed: String) -> String? {
        checked(text, typed: typed) ?? (!picked.isEmpty && text.hasPrefix(picked) ? checked(String(text.dropFirst(picked.count)), typed: typed) : nil)
    }

    /// The first word of a correction and how many of the typed letters it
    /// takes. nil when there is only one word.
    static func firstWord(of text: String, typed: String) -> (text: String, length: Int)? {
        let words = text.split(separator: " ").map(String.init)
        let letters = plain(typed)
        guard words.count > 1, letters.count == typed.count, letters.count > 1 else { return nil }
        let first = plain(words[0]), rest = words.dropFirst().flatMap(plain)
        let before = costs(letters[...], first), after = Array(costs(letters.reversed()[...], rest.reversed()).reversed())
        func cost(at index: Int) -> (Int, Int) {
            (before[index] + after[index], abs(index - first.count))
        }
        let length = (1..<letters.count).min { cost(at: $0) < cost(at: $1) }
        return length.map { (words[0], $0) }
    }

    /// The text to offer, or nil.
    static func checked(_ text: String, typed: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "’", with: "'")
        if text.count > 2, text.hasPrefix("'"), text.hasSuffix("'") { text = String(text.dropFirst().dropLast()) }
        while let last = text.last, "。.！!？?，,".contains(last) { text.removeLast() }
        guard text.allSatisfy({ $0.isLetter || " '-.&".contains($0) }),
              text.unicodeScalars.allSatisfy({ $0.value < 0x250 }) else { return nil }
        let words = text.split(separator: " ").map(String.init)
        let letters = words.map(plain), typedLetters = plain(typed)
        guard !words.isEmpty, words.allSatisfy(hasMarksInside), fits(letters, typedLetters), !saysOpposite(letters, typedLetters) else { return nil }
        return cased(words, as: typed)
    }

    /// Node.js, R&B, x-ray, don't and goin', but no a.m, end.Start or the':
    /// a mark there may be the model's own punctuation.
    private static func hasMarksInside(_ word: String) -> Bool {
        let all = Array(word)
        func isLetter(_ index: Int) -> Bool { all.indices.contains(index) && all[index].isLetter }
        return all.indices.allSatisfy { index in
            switch all[index] {
            case ".": isLetter(index - 1) && isLetter(index + 1) && isLetter(index + 2) && !all[index + 1].isUppercase
            case "&", "-": isLetter(index - 1) && isLetter(index + 1)
            case "'": isLetter(index - 1) && (isLetter(index + 1) || index == all.count - 1 && "sn".contains(all[index - 1].lowercased()))
            default: true
            }
        }
    }

    /// Capitals that were typed are meant. The first one may be the
    /// keyboard's own, so it gives way to a name like iPhone.
    private static func cased(_ words: [String], as typed: String) -> String {
        let text = words.joined(separator: " ")
        guard typed.first?.isUppercase == true else { return text }
        if typed.count > 1, typed.allSatisfy({ $0.isUppercase || $0 == " " }) { return text.uppercased() }
        return words[0].dropFirst().contains(where: \.isUppercase) ? text : text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func plain(_ text: String) -> [UInt8] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil).utf8.filter { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
    }

    // MARK: - Slips, in quarters of a letter

    private static let swapped = 3, missing = 3, besides = 2, other = 4, extra = 4

    /// About a third of the letters may be wrong, and one in a short word.
    private static func allowed(_ letters: Int) -> Int { letters == 1 ? besides : max(other, letters * 7 / 5) }

    /// Whether the typed letters can be cut into one run for each word, every
    /// run close enough to its word, and all of them together too.
    private static func fits(_ words: [[UInt8]], _ typed: [UInt8]) -> Bool {
        // The cheapest way to have got as far as each letter.
        var reached = [0: 0]
        for word in words {
            guard !word.isEmpty else { return false }
            var next: [Int: Int] = [:]
            for (start, before) in reached {
                for (length, cost) in costs(typed[start...], word).enumerated().dropFirst() {
                    let run = typed[start..<start + length]
                    // One letter further off than its neighbour: kown, eth.
                    let cost = length > 2 && run.sorted() == word.sorted() ? min(cost, other) : cost
                    guard cost <= allowed(max(length, word.count)), !isUnfinished(run, word) else { continue }
                    next[start + length] = min(next[start + length] ?? .max, before + cost)
                }
            }
            reached = next
        }
        guard let cost = reached[typed.count] else { return false }
        return cost <= allowed(max(typed.count, words.reduce(0) { $0 + $1.count }))
    }

    /// The end of a word nobody finished is a guess.
    private static func isUnfinished(_ run: ArraySlice<UInt8>, _ word: [UInt8]) -> Bool {
        word.count > run.count + 1 && word.starts(with: run)
    }

    /// can't for can, or could for couldnt: a "not" that comes or goes, though
    /// the letters are as near or nearer to the sentence that keeps it.
    private static func saysOpposite(_ words: [[UInt8]], _ typed: [UInt8]) -> Bool {
        func cost(_ words: [[UInt8]]) -> Int { costs(typed[...], words.flatMap { $0 }).last! }
        let own = cost(words)
        return words.indices.contains { index in
            var other = words
            if let negative = negatives[words[index]] {
                other[index] = negative
                return cost(other) < own
            }
            guard let positive = negatives.first(where: { $0.value == words[index] })?.key else { return false }
            other[index] = positive
            return cost(other) <= own
        }
    }

    private static let negatives: [[UInt8]: [UInt8]] = {
        let regular = ["could", "would", "should", "do", "does", "did", "is", "are", "was", "were", "has", "have", "had", "might", "must", "need"]
        let pairs = regular.map { ($0, $0 + "nt") } + [("can", "cant"), ("will", "wont")]
        return Dictionary(uniqueKeysWithValues: pairs.map { (Array($0.0.utf8), Array($0.1.utf8)) })
    }()

    /// What it takes to turn the first 0, 1, 2… of `typed` into `word`. If they
    /// `mayStopEarly`, the end of it needn't be there, as in Chinese shorthand.
    static func costs(_ typed: ArraySlice<UInt8>, _ word: [UInt8], mayStopEarly: Bool = false) -> [Int] {
        let typed = Array(typed)
        var rows = [(0...word.count).map { $0 * missing }]
        for (i, a) in typed.enumerated() {
            var row = [(i + 1) * extra]
            for (j, b) in word.enumerated() {
                var best = min(rows[i][j] + (a == b ? 0 : areNeighbours(a, b) ? besides : other), rows[i][j + 1] + extra, row[j] + missing)
                if i > 0, j > 0, a == word[j - 1], typed[i - 1] == b, a != b { best = min(best, rows[i - 1][j - 1] + swapped) }
                row.append(best)
            }
            rows.append(row)
        }
        return rows.map { mayStopEarly ? $0.dropFirst().min() ?? 0 : $0[word.count] }
    }

    /// Where the letters are, in half keys.
    private static let places: [UInt8: (x: Int, y: Int)] = {
        var places: [UInt8: (x: Int, y: Int)] = [:]
        for (y, row) in [(0, "qwertyuiop"), (1, "asdfghjkl"), (3, "zxcvbnm")].enumerated() {
            for (x, letter) in row.1.utf8.enumerated() { places[letter] = (row.0 + 2 * x, y) }
        }
        return places
    }()

    static func areNeighbours(_ one: UInt8, _ other: UInt8) -> Bool {
        guard let one = places[one], let other = places[other] else { return false }
        return abs(one.x - other.x) <= 2 && abs(one.y - other.y) <= 1
    }
}
