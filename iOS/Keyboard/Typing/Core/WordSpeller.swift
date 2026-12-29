import Foundation

/// Finds the English word that was meant by letters that are none, without a
/// text model: `isWord` tells what is a word, `CommonWords` which are likely.
struct WordSpeller {
    let isWord: (String) -> Bool

    /// Below this it is likelier than a name, a brand or a word the dictionary
    /// doesn't have. The longer the word, the less else is like it.
    private static func sure(_ length: Int) -> Double { length < 4 ? 8.5 : length < 6 ? 11 : 16.5 }
    /// How far beyond it a word is still worth a place in the bar.
    private static let leeway = 3.0
    private static let rare = 4.5, inflected = 2.0
    /// Another vowel, as in definately, or no space between two words.
    private static let misspelled = 6.0, joined = 6.0
    /// The wrong letter doubled, as in dissapear.
    private static let doubledElsewhere = 7.0
    /// A word hardly ever starts with a letter too many.
    private static let firstDropped = 2.5
    /// The system's dictionary takes a moment for each.
    private static let maxChecks = 24
    /// Which are worth one: what looks like English, and the few ways to
    /// misspell a word before the many to mistype it. Not what they cost.
    private static let oddityWeight = 1.5, spellingFirst = 2.0

    /// `allowed` gives a word as it is to be written, or nil if it may not be
    /// offered.
    func correction(of typed: String, slips: [[KeySlip]], allowed: (String) -> String?) -> (text: String, isLikely: Bool)? {
        let lower = typed.lowercased()
        func fitted(_ text: String) -> String { typed.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text }
        if let right = Misspellings.right(for: lower), let shown = allowed(right) { return (fitted(shown), true) }
        guard typed.count > 2, typed.utf8.allSatisfy({ $0 | 32 >= 97 && $0 | 32 <= 122 }), !CommonWords.isKnown(lower), !isWord(typed) else { return nil }
        let letters = Array(lower.utf8)
        // Places are in the letters as they were typed.
        let slips = slips.count == letters.count ? slips : letters.map { _ in [] }
        let sure = Self.sure(letters.count), most = sure + Self.leeway
        var best: (text: String, cost: Double)?
        func consider(_ word: [UInt8], _ cost: Double, check: Bool) {
            guard cost < best?.cost ?? most else { return }
            let text = String(decoding: word, as: UTF8.self)
            guard !check || isWord(text), let shown = allowed(text) else { return }
            best = (shown, cost)
        }
        for (word, cost) in CommonWords.costs where abs(word.count - letters.count) <= 2 {
            let limit = (best?.cost ?? most) - cost
            if limit > KeyFix.hitCost, let slipped = Self.slipCost(letters, slips, word, limit: limit) { consider(word, slipped + cost, check: false) }
        }
        // Both have to be very common: most names can be split somewhere.
        for place in letters.indices.dropFirst() {
            let (one, other) = (lower.prefix(place), lower.dropFirst(place))
            if CommonWords.isMostCommon(one), CommonWords.isMostCommon(other) { consider(Array("\(one) \(other)".utf8), Self.joined, check: false) }
        }
        var checks = 0
        let near = Self.oneSlipAway(letters, slips).map { word, slip in
            let cost = slip.cost + (CommonWords.isInflected(word) ? Self.inflected : Self.rare)
            return (word: word, cost: cost, order: cost + Self.oddityWeight * CommonWords.oddity(word) - (slip.isSpelling ? Self.spellingFirst : 0))
        }
        // The same letters have to give the same word every time.
        for (word, cost, _) in near.sorted(by: { $0.order != $1.order ? $0.order < $1.order : $0.word.lexicographicallyPrecedes($1.word) }) {
            guard checks < Self.maxChecks else { break }
            guard cost < best?.cost ?? most else { continue }
            checks += 1
            consider(word, cost, check: true)
        }
        guard let best else { return nil }
        // Tony, typed without its capital, is no slip for tone.
        let isName = isWord(lower.prefix(1).uppercased() + lower.dropFirst())
        return (fitted(best.text), !isName && best.cost < sure)
    }

    /// What it costs to have meant `word`, up to two slips. nil if it takes
    /// anything else, or more than `limit`.
    private static func slipCost(_ typed: [UInt8], _ slips: [[KeySlip]], _ word: [UInt8], limit: Double) -> Double? {
        func cost(_ place: Int, _ next: Int, _ left: Int, _ limit: Double) -> Double? {
            var place = place, next = next
            while place < typed.count, next < word.count, typed[place] == word[next] { place += 1; next += 1 }
            if place == typed.count, next == word.count { return 0 }
            guard left > 0, limit > 0 else { return nil }
            var best: Double?
            func consider(_ own: Double, _ place: Int, _ next: Int) {
                let limit = min(limit, best ?? limit) - own
                if limit > 0, let rest = cost(place, next, left - 1, limit) { best = min(best ?? .infinity, own + rest) }
            }
            if place < typed.count, next < word.count {
                if let slip = slips[place].first(where: { $0.letter.asciiValue == word[next] }) { consider(KeyFix.hitCost + slip.cost, place + 1, next + 1) }
                if isVowel(typed[place]), isVowel(word[next]) { consider(misspelled, place + 1, next + 1) }
            }
            if place + 1 < typed.count, next + 1 < word.count, typed[place] == word[next + 1], typed[place + 1] == word[next] {
                consider(KeyFix.swappedCost, place + 2, next + 2)
            }
            if next < word.count { consider(KeyFix.missedCost(word, next), place, next + 1) }
            if place < typed.count { consider(KeyFix.extraCost(typed, slips, place) + (place == 0 ? firstDropped : 0), place + 1, next) }
            return best
        }
        return cost(0, 0, 2, limit)
    }

    private static func isVowel(_ letter: UInt8) -> Bool { "aeiou".utf8.contains(letter) }

    private static func oneSlipAway(_ typed: [UInt8], _ slips: [[KeySlip]]) -> [[UInt8]: (cost: Double, isSpelling: Bool)] {
        var found: [[UInt8]: (cost: Double, isSpelling: Bool)] = [:]
        func add(_ cost: Double, isSpelling: Bool = false, _ change: (inout [UInt8]) -> Void) {
            var word = typed
            change(&word)
            found[word] = (min(found[word]?.cost ?? .infinity, cost), isSpelling || found[word]?.isSpelling == true)
        }
        for place in typed.indices {
            for slip in slips[place] {
                if let letter = slip.letter.asciiValue { add(KeyFix.hitCost + slip.cost) { $0[place] = letter } }
            }
            if isVowel(typed[place]) {
                for vowel in "aeiou".utf8 where vowel != typed[place] { add(misspelled, isSpelling: true) { $0[place] = vowel } }
            }
            if place + 1 < typed.count, typed[place] == typed[place + 1] {
                for other in typed.indices where other != place && other != place + 1 {
                    add(doubledElsewhere, isSpelling: true) { word in
                        word.insert(word[other], at: other)
                        word.remove(at: other < place ? place + 1 : place)
                    }
                }
            }
            if place + 1 < typed.count, typed[place] != typed[place + 1] { add(KeyFix.swappedCost) { $0.swapAt(place, place + 1) } }
            add(KeyFix.extraCost(typed, slips, place) + (place == 0 ? firstDropped : 0)) { $0.remove(at: place) }
        }
        for place in 0...typed.count {
            for letter in UInt8(ascii: "a")...UInt8(ascii: "z") {
                var word = typed
                word.insert(letter, at: place)
                let cost = KeyFix.missedCost(word, place)
                found[word] = (min(found[word]?.cost ?? .infinity, cost), found[word]?.isSpelling == true)
            }
        }
        return found
    }
}
