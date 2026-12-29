import CoreGraphics
import Foundation

/// A letter the finger may have meant instead, and how unlikely that is.
/// Costs are negative logs of probability, as the engine's are.
struct KeySlip: Equatable {
    let letter: Character
    let cost: Double
}

/// One slip undone, at a place in the letters as typed.
struct KeyFix: Equatable {
    enum Kind: Equatable {
        /// Another key was meant.
        case hit(UInt8)
        /// This letter was left out before the one at the place.
        case missed(UInt8)
        /// One too many: hit twice, or brushed along with its neighbour.
        case extra
        /// The other way round with the next one.
        case swapped
    }
    let position: Int
    let kind: Kind
}

/// Typed letters as they are read once slips are undone.
struct KeySpelling {
    private(set) var letters: [UInt8] = []
    /// Which typed letter each belongs to, then how many were typed. Lets
    /// places in what is read be told in the letters as typed.
    private(set) var origins: [Int] = []

    init(_ typed: [UInt8], fixes: [KeyFix] = []) {
        letters.reserveCapacity(typed.count + 1)
        var place = 0
        while place < typed.count {
            // The first letter is never lost to what comes before it.
            let origin = letters.isEmpty ? 0 : place
            var letter: UInt8? = typed[place]
            var swaps = false
            for fix in fixes where fix.position == place {
                switch fix.kind {
                case .hit(let other): letter = other
                case .missed(let other): add(other, origin)
                case .extra: letter = nil
                case .swapped: swaps = place + 1 < typed.count
                }
            }
            if swaps {
                add(typed[place + 1], origin)
                add(typed[place], place + 1)
                place += 2
                continue
            }
            if let letter { add(letter, origin) }
            place += 1
        }
        for case .missed(let letter) in fixes.filter({ $0.position == typed.count }).map(\.kind) { add(letter, typed.count) }
        origins.append(typed.count)
    }

    private mutating func add(_ letter: UInt8, _ origin: Int) {
        letters.append(letter)
        origins.append(origin)
    }

    var text: String { String(decoding: letters, as: UTF8.self) }
}

extension KeyLayout {
    /// How far touches scatter around the middle of a key, in key widths.
    private static let scatter = 0.42
    /// Reaches the keys around, not the second one along a row.
    private static let reach = 1.75

    /// The letters around `key`, judged by where in it the finger was.
    /// `bias` is where this user's fingers land on average.
    func slips(from key: Key, at point: CGPoint, bias: TouchBias = TouchBias()) -> [KeySlip] {
        guard let typed = keys.first(where: { $0.key == key }), Self.letter(key) != nil else { return [] }
        let pitch = Double(typed.face.width + Self.gap)
        let offset = bias.offset
        let point = CGPoint(x: point.x - offset.x * pitch, y: point.y - offset.y * pitch)
        func distance(_ a: CGRect, _ x: CGFloat, _ y: CGFloat) -> Double {
            let dx = Double(a.midX - x), dy = Double(a.midY - y)
            return (dx * dx + dy * dy).squareRoot() / pitch
        }
        let own = distance(typed.face, point.x, point.y)
        return keys.compactMap { other in
            guard let letter = Self.letter(other.key), other.key != key,
                  distance(other.face, typed.face.midX, typed.face.midY) < Self.reach else { return nil }
            let away = distance(other.face, point.x, point.y)
            return KeySlip(letter: letter, cost: max(0, (away * away - own * own) / (2 * Self.scatter * Self.scatter)))
        }
    }

    /// The letters around each one that was hit in the middle, for when
    /// nothing says where the finger was.
    static let centredSlips: [UInt8: [KeySlip]] = {
        let layout = KeyLayout(width: 393, rows: .letters, bottom: .lockedRecording)
        return Dictionary(uniqueKeysWithValues: layout.keys.compactMap { placed in
            letter(placed.key)?.asciiValue.map { ($0, layout.slips(from: placed.key, at: CGPoint(x: placed.face.midX, y: placed.face.midY))) }
        })
    }()

    /// How far from the middle of its key a letter was hit, in key widths.
    func offset(from key: Key, at point: CGPoint) -> CGPoint? {
        guard let typed = keys.first(where: { $0.key == key }), Self.letter(key) != nil else { return nil }
        let pitch = typed.face.width + Self.gap
        return CGPoint(x: (point.x - typed.face.midX) / pitch, y: (point.y - typed.face.midY) / pitch)
    }

    private static func letter(_ key: Key) -> Character? {
        guard case .character(let text) = key, let letter = text.first, letter.isASCII, letter.isLetter else { return nil }
        return letter
    }
}

/// Where a user's fingers land on average, away from the middle of the keys.
/// A thumb often comes down below or beside the key it is meant for. It never
/// changes which key was hit, only which others are likely to have been meant.
/// The average is all that is kept: neither letters nor single touches.
struct TouchBias: Equatable {
    private(set) var x = 0.0, y = 0.0
    private(set) var count = 0

    /// A few touches say little, and old ones are forgotten.
    private static let prior = 20.0, memory = 200
    /// A touch past the edge counts for the next key, which hides most of the
    /// offset; roughly how much more there is. Sideways, where every key has a
    /// neighbour, little of a wide scatter shows at all.
    private static let hidden = (x: 2.56, y: 1.6)
    private static let most = 0.3

    init() {}

    /// As kept by `values`; anything else starts anew.
    init(values: [Double]) {
        guard values.count == 3, values.allSatisfy(\.isFinite), abs(values[0]) <= 1, abs(values[1]) <= 1, values[2] >= 1 else { return }
        (x, y, count) = (values[0], values[1], Int(min(values[2], Double(Self.memory))))
    }

    var values: [Double] { [x, y, Double(count)] }

    mutating func add(_ offset: CGPoint) {
        count = min(count + 1, Self.memory)
        x += (min(1, max(-1, Double(offset.x))) - x) / Double(count)
        y += (min(1, max(-1, Double(offset.y))) - y) / Double(count)
    }

    var offset: CGPoint {
        let trust = Double(count) / (Double(count) + Self.prior)
        func whole(_ mean: Double, _ hidden: Double) -> Double { min(Self.most, max(-Self.most, mean * trust * hidden)) }
        return CGPoint(x: whole(x, Self.hidden.x), y: whole(y, Self.hidden.y))
    }
}

/// Every full syllable, to tell which letters could be pinyin at all.
struct PinyinSyllables {
    private var full: Set<UInt32> = []
    /// Every beginning of one, itself included.
    private var beginnings: Set<UInt32> = []
    /// The letters that can follow each.
    private var next: [UInt32: [UInt8]] = [:]
    private static let longest = 6

    /// How unlikely each full one is by itself.
    private var rarities: [UInt32: Double] = [:]

    /// `rarity` says so for a spelling.
    init(_ spellings: [String], fuzzy: FuzzyPairs, rarity: (String) -> Double) {
        var all = Set(spellings)
        // Similar spellings needn't be syllables: tin for ting.
        for pair in FuzzyPairs.initials where fuzzy.contains(pair) {
            let (one, other) = pair.sounds
            for spelling in all {
                if spelling.hasPrefix(one) {
                    all.insert(other + spelling.dropFirst(one.count))
                } else if spelling.hasPrefix(other) {
                    all.insert(one + spelling.dropFirst(other.count))
                }
            }
        }
        for pair in FuzzyPairs.finals where fuzzy.contains(pair) {
            let (one, other) = pair.sounds
            for spelling in all {
                if spelling.hasSuffix(one) {
                    all.insert(spelling.dropLast(one.count) + other)
                } else if spelling.hasSuffix(other) {
                    all.insert(spelling.dropLast(other.count) + one)
                }
            }
        }
        for spelling in all {
            var code: UInt32 = 0
            for letter in spelling.utf8.prefix(Self.longest) {
                code = Self.adding(letter, to: code)
                beginnings.insert(code)
            }
            full.insert(code)
            rarities[code] = rarity(spelling)
        }
        for code in beginnings.sorted() { next[code >> 5, default: []].append(UInt8(code & 31) + 96) }
    }

    private static func adding(_ letter: UInt8, to code: UInt32) -> UInt32 { code << 5 | UInt32(letter & 31) }

    func isFull(_ letters: some Sequence<UInt8>) -> Bool { full.contains(letters.reduce(0) { Self.adding($1, to: $0) }) }

    /// Which positions full syllables from the start can reach, and from
    /// which ones they can reach the end. The last may be unfinished.
    func splits(_ letters: [UInt8]) -> (from: [Bool], to: [Bool]) {
        let count = letters.count
        var from = [Bool](repeating: false, count: count + 1), to = from
        from[0] = true
        to[count] = true
        for start in 0..<count where from[start] {
            if letters[start] == Self.separator { from[start + 1] = true }
            eachSyllable(letters, at: start) { end, isFull in if isFull { from[end] = true } }
        }
        for start in stride(from: count - 1, through: 0, by: -1) {
            if letters[start] == Self.separator { to[start] = to[start + 1] }
            eachSyllable(letters, at: start) { end, isFull in if isFull ? to[end] : end == count { to[start] = true } }
        }
        return (from, to)
    }

    private static let separator = UInt8(ascii: "'")

    private func eachSyllable(_ letters: [UInt8], at start: Int, _ body: (_ end: Int, _ isFull: Bool) -> Void) {
        var code: UInt32 = 0
        for end in start..<min(letters.count, start + Self.longest) where letters[start] != Self.separator {
            code = Self.adding(letters[end], to: code)
            guard beginnings.contains(code) else { return }
            body(end + 1, full.contains(code))
        }
    }

    /// True when the letters are all full syllables; the last may be unfinished.
    func canRead(_ letters: [UInt8]) -> Bool { splits(letters).to[0] }

    /// Where else the first syllable could end so that all the letters can
    /// still be read: after xi in xian.
    func otherSplits(_ letters: [UInt8], besides length: Int) -> [Int] {
        let to = splits(letters).to
        var places: [Int] = []
        eachSyllable(letters, at: 0) { end, isFull in
            if isFull, end != length, end < letters.count, to[end], letters[end] != Self.separator { places.append(end) }
        }
        return places
    }

    // MARK: - Slips

    /// A way to read the first so many letters.
    struct Path {
        fileprivate(set) var letters: [UInt8] = []
        fileprivate(set) var fixes: [KeyFix] = []
        /// What the slips cost, and how rare the syllables are, which is all
        /// that is known before the engine reads them.
        fileprivate(set) var cost = 0.0
    }

    /// What was found for the letters so far, kept for the next one.
    struct Paths {
        fileprivate var typed: [UInt8] = []
        fileprivate var slips: [[KeySlip]] = []
        fileprivate var ends: [[Path]] = [[Path()]]
        /// Ways that end on the second of two swapped letters, by the place of
        /// the first, which starts the next syllable.
        fileprivate var halves: [[Path]] = []
        /// Ways that end in the middle of a syllable.
        fileprivate var unfinished: [[Path]] = []
        fileprivate var mayDropFirst = true
    }

    private struct Arc {
        var code: UInt32 = 0
        var letters: [UInt8] = []
        var fixes: [KeyFix] = []
        var cost = 0.0
        /// Typed letters that are still in it.
        var kept = 0
    }

    /// Slips in one syllable, and in all.
    private static let maxInSyllable = 2, maxInAll = 5
    /// Ways kept for each number of letters.
    private static let breadth = 24
    /// How much the syllables alone count against slips.
    private static let rarity = 0.5
    private static let maxArcCost = 16.0

    /// The likeliest ways to turn the letters into syllables by undoing slips,
    /// the letters as they are left out. Any number of slips can be in a
    /// sentence, so each syllable is mended by itself and the best ways are
    /// carried on. The last syllable may be unfinished.
    func readings(_ typed: [UInt8], slips: [[KeySlip]], mayDropFirst: Bool, limit: Int, paths: inout Paths) -> [Path] {
        var known = zip(zip(paths.typed, paths.slips), zip(typed, slips)).prefix { $0.0 == $1.0 && $0.1 == $1.1 }.count
        if mayDropFirst != paths.mayDropFirst { known = 0 }
        paths.typed = typed
        paths.slips = slips
        paths.mayDropFirst = mayDropFirst
        paths.ends.removeSubrange((known + 1)...)
        paths.halves.removeSubrange(min(max(0, known - 1), paths.halves.count)...)
        paths.unfinished.removeSubrange(known...)
        for end in known..<typed.count { extendWays(to: end + 1, &paths) }
        let last = paths.ends[typed.count] + (paths.unfinished.last ?? [])
        return Self.best(last.filter { !$0.fixes.isEmpty }, limit)
    }

    private enum Stop: Hashable { case syllable(UInt32), unfinished(UInt32), half(UInt32) }

    private func extendWays(to end: Int, _ paths: inout Paths) {
        var done: [Path] = [], unfinished: [Path] = [], half: [Path] = []
        func carry(on before: [Path], from arc: Arc, at start: Int, mayDrop: Bool) {
            guard !before.isEmpty, !paths.typed[start..<end].contains(Self.separator) else { return }
            var arcs: [Stop: Arc] = [:]
            extend(arc, start, max(start, arc.kept > 0 ? start + 2 : start), end, paths, mayDrop) { stop, arc in
                if arc.cost < arcs[stop]?.cost ?? .infinity { arcs[stop] = arc }
            }
            for (stop, arc) in arcs {
                func add(_ rare: Double, to found: inout [Path]) {
                    for path in before where path.fixes.count + arc.fixes.count <= Self.maxInAll {
                        found.append(Path(
                            letters: path.letters + arc.letters, fixes: path.fixes + arc.fixes,
                            cost: path.cost + arc.cost + rare * Self.rarity
                        ))
                    }
                }
                switch stop {
                case .syllable(let code): add(rarities[code] ?? Self.initialRarity, to: &done)
                case .unfinished: add(Self.unfinishedRarity, to: &unfinished)
                case .half(let code): add(rarities[code] ?? Self.initialRarity, to: &half)
                }
            }
        }
        if paths.typed[end - 1] == Self.separator {
            done = paths.ends[end - 1].map { path in
                var path = path
                path.letters.append(Self.separator)
                return path
            }
        } else {
            for start in max(0, end - Self.longest - 1)..<end {
                carry(on: paths.ends[start], from: Arc(), at: start, mayDrop: start > 0 || paths.mayDropFirst)
                // On from two swapped letters, the first of which starts this one.
                guard start + 2 <= end, start < paths.halves.count else { continue }
                let code = Self.adding(paths.typed[start], to: 0)
                if next[code] != nil { carry(on: paths.halves[start], from: Arc(code: code, letters: [paths.typed[start]], kept: 1), at: start, mayDrop: false) }
            }
        }
        // By the place of the first letter, which only a second one gives.
        if end >= 2 { paths.halves.append(Self.best(half, Self.breadth)) }
        paths.ends.append(Self.best(done, Self.breadth))
        paths.unfinished.append(Self.best(unfinished, Self.breadth))
    }

    private static let unfinishedRarity = 6.0, initialRarity = 6.0

    /// The likeliest `limit`. In a short word letters can be put in almost
    /// anywhere, which must not crowd out the most common slip, a key hit
    /// beside the right one: a few more of those are always kept.
    private static func best(_ paths: [Path], _ limit: Int) -> [Path] {
        var seen: Set<[UInt8]> = []
        var beside = 0
        var result: [Path] = []
        let sorted = paths.sorted {
            $0.cost != $1.cost ? $0.cost < $1.cost : $0.letters.lexicographicallyPrecedes($1.letters)
        }
        for path in sorted where seen.insert(path.letters).inserted {
            let isBeside = path.fixes.allSatisfy(\.isHit)
            if result.count < limit || isBeside { result.append(path) }
            if isBeside { beside += 1 }
            if result.count >= limit, beside >= limit / 3 { break }
        }
        return result
    }

    /// Every syllable that the typed letters up to `end` can stand for.
    private func extend(_ arc: Arc, _ start: Int, _ place: Int, _ end: Int, _ paths: Paths, _ mayDropFirst: Bool, _ found: (Stop, Arc) -> Void) {
        guard arc.cost <= Self.maxArcCost else { return }
        let typed = paths.typed
        if place == end, arc.kept > 0 {
            if full.contains(arc.code) {
                found(.syllable(arc.code), arc)
            } else if arc.fixes.isEmpty || arc.fixes.count == 1 && arc.fixes[0].isHit {
                found(.unfinished(arc.code), arc)
            }
            if arc.fixes.isEmpty, Self.isInitial(arc.letters) {
                var arc = arc
                arc.cost += KeyFix.initialCost
                found(.syllable(arc.code), arc)
            }
        }
        func go(_ letter: UInt8, to place: Int, _ fix: KeyFix?, _ cost: Double, kept: Int = 1) {
            let code = Self.adding(letter, to: arc.code)
            guard beginnings.contains(code) else { return }
            var arc = arc
            arc.code = code
            arc.letters.append(letter)
            if let fix { arc.fixes.append(fix) }
            arc.cost += cost
            arc.kept += kept
            extend(arc, start, place, end, paths, mayDropFirst, found)
        }
        if place < end { go(typed[place], to: place + 1, nil, 0) }
        guard arc.fixes.count < Self.maxInSyllable else { return }
        if place < end {
            for slip in paths.slips[place] {
                guard let letter = slip.letter.asciiValue else { continue }
                go(letter, to: place + 1, KeyFix(position: place, kind: .hit(letter)), KeyFix.hitCost + slip.cost)
            }
        }
        if place + 1 < end, typed[place] != typed[place + 1] {
            let swap = KeyFix(position: place, kind: .swapped)
            let code = Self.adding(typed[place + 1], to: arc.code)
            if beginnings.contains(code) {
                var arc = arc
                arc.code = code
                arc.letters.append(typed[place + 1])
                arc.fixes.append(swap)
                arc.cost += KeyFix.swappedCost
                if place + 2 == end, arc.kept > 0, full.contains(code) { found(.half(code), arc) }
                let both = Self.adding(typed[place], to: code)
                if beginnings.contains(both) {
                    arc.code = both
                    arc.letters.append(typed[place])
                    arc.kept += 2
                    extend(arc, start, place + 2, end, paths, mayDropFirst, found)
                }
            }
        }
        if place < end, place > start || mayDropFirst {
            var arc = arc
            arc.fixes.append(KeyFix(position: place, kind: .extra))
            arc.cost += KeyFix.extraCost(typed, paths.slips, place)
            extend(arc, start, place + 1, end, paths, mayDropFirst, found)
        }
        // One at a time: hardly anyone leaves out two in a row.
        if case .missed? = arc.fixes.last?.kind { return }
        if place < end || arc.kept > 0 {
            for letter in next[arc.code] ?? [] {
                go(letter, to: place, KeyFix(position: place, kind: .missed(letter)), KeyFix.missedCost, kept: 0)
            }
        }
    }

    private static func isInitial(_ letters: [UInt8]) -> Bool {
        letters.count == 1 && !"aeiouv".utf8.contains(letters[0]) || letters.count == 2 && letters[1] == UInt8(ascii: "h") && "zcs".utf8.contains(letters[0])
    }
}

extension KeyFix {
    fileprivate var isHit: Bool { if case .hit = kind { true } else { false } }

    // Negative logs of how often each happens to a letter, as far as anyone
    // can say; the engine's sentence decides between them.
    static let hitCost = 4.0, swappedCost = 5.0, doubledCost = 4.0, missedCost = 5.0, initialCost = 5.0

    /// In a short word a letter can be put in almost anywhere, and a key hit
    /// beside the right one is likelier. A sentence leaves less room for that.
    static let longInput = 10, missedInLongCost = 3.5

    /// One of two the same is easier to leave out.
    static func missedCost(_ word: [UInt8], _ place: Int) -> Double {
        [place - 1, place + 1].contains { word.indices.contains($0) && word[$0] == word[place] } ? doubledCost : missedCost
    }

    func cost(typed: String, _ slips: [[KeySlip]]) -> Double {
        switch kind {
        case .hit(let letter): Self.hitCost + (slips[position].first { $0.letter.asciiValue == letter }?.cost ?? 0)
        case .missed: typed.utf8.count >= Self.longInput ? Self.missedInLongCost : Self.missedCost
        case .swapped: Self.swappedCost
        case .extra: Self.extraCost(Array(typed.utf8), slips, position)
        }
    }

    /// Hit twice, or together with the key beside it. Any other letter is
    /// hardly ever there by mistake.
    static func extraCost(_ typed: [UInt8], _ slips: [[KeySlip]], _ place: Int) -> Double {
        let around = [place - 1, place + 1].filter(typed.indices.contains)
        if around.contains(where: { typed[$0] == typed[place] }) { return 5 }
        let beside = slips[place].filter { slip in around.contains { typed[$0] == slip.letter.asciiValue } }.map(\.cost).min()
        return beside.map { 5 + min($0, 2) } ?? 9
    }
}

extension FuzzyPairs {
    /// The one letter that turns a syllable into a similar sound, for each
    /// pair that counts: h put into zi, g taken off ting.
    func respellings(of syllable: String) -> [KeyFix] {
        let letters = Array(syllable.utf8)
        var fixes: [KeyFix] = []
        for pair in Self.initials where contains(pair) {
            let (one, other) = pair.sounds
            if pair == .nL {
                if letters.first == one.utf8.first { fixes.append(KeyFix(position: 0, kind: .hit(other.utf8.first!))) }
                if letters.first == other.utf8.first { fixes.append(KeyFix(position: 0, kind: .hit(one.utf8.first!))) }
            } else if syllable.hasPrefix(one) {
                fixes.append(KeyFix(position: 1, kind: .extra))
            } else if syllable.hasPrefix(other) {
                fixes.append(KeyFix(position: 1, kind: .missed(UInt8(ascii: "h"))))
            }
        }
        for pair in Self.finals where contains(pair) {
            let (one, other) = pair.sounds
            if syllable.hasSuffix(other) {
                fixes.append(KeyFix(position: letters.count - 1, kind: .extra))
            } else if syllable.hasSuffix(one) {
                fixes.append(KeyFix(position: letters.count, kind: .missed(UInt8(ascii: "g"))))
            }
        }
        return fixes
    }
}
