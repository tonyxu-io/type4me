import Foundation

/// The English word being typed, kept out of the text field until it ends, so
/// that a correction never replaces text that is already there.
struct WordComposition {
    typealias Candidate = PinyinComposition.Candidate

    private(set) var letters = ""
    /// What the finger may have meant instead, for each of them.
    private(set) var slips: [[KeySlip]] = []
    /// The words picked from the start of the same letters. They are in the
    /// text field already.
    private(set) var picked = ""
    private var correction: String?
    /// The first of several words in the correction, and its letters.
    private var first: (text: String, length: Int)?
    /// The word is right as typed, so the correction is only another reading.
    private var isRight = false
    private var isPairRefused = false
    /// What the user put in place of these letters before.
    private var known: (text: String, leads: Bool)?
    /// The word it is when slips are undone, and whether it is likelier than
    /// the letters as typed.
    private var landing: String?
    private var landingLeads = true
    /// The user took a correction of these letters back before.
    private var isRefused = false
    /// The text model has seen the word and let it stand.
    private var isKept = false
    /// The same letters with their apostrophe.
    private var contraction: Contractions.Reading?
    /// The same letters with the capital they always have.
    private var capital: String?
    /// Longer words that begin with these letters.
    private var completions: [String] = []
    /// The word right before, still as it was typed, that these letters may
    /// show to be a contraction.
    private(set) var joined: Joined?
    /// That word and this one, as the text model reads them.
    private var pair: String?

    /// its or were, as it stands in the field.
    struct Ambiguous: Hashable {
        let typed: String
        let contraction: String
    }

    struct Joined {
        let word: Ambiguous
        let before: String
        let verdict: Contractions.Verdict
    }

    /// Longer than any word, also with a few spaces missing.
    static let maxLetters = CorrectionHistory.wordLength.upperBound

    private static let firstID = Candidate.rawID - 3
    private static let contractionID = Candidate.rawID - 4
    private static let pairID = Candidate.rawID - 5
    private static let landingID = Candidate.rawID - 6
    private static let capitalID = Candidate.rawID - 7
    /// And below it, one for each.
    private static let completionID = Candidate.rawID - 8
    /// At the edge of a key: its middle costs more than 2 for every neighbour.
    private static let landingCost = 0.7

    var isEmpty: Bool { letters.isEmpty }

    /// What space takes comes first; the word as typed always stays, and first
    /// unless it was misspelled or the user has changed it before. The first
    /// word alone comes last, for when the rest was meant otherwise. Letters
    /// that are several words begin no longer one.
    var candidates: [Candidate] {
        let readings = readings
        guard first == nil else { return readings }
        return readings + completions.enumerated().map { Candidate(id: Self.completionID - $0.offset, text: $0.element) }
            .filter { completion in !readings.contains { $0.text == completion.text } }
    }

    /// What the letters may be as they are.
    private var readings: [Candidate] {
        guard !isEmpty else { return [] }
        let own = known.map { Candidate(id: Candidate.rawID - 2, text: $0.text) }
        let guess = correction.map { Candidate(id: Candidate.rawID - 1, text: $0) }
        let typed = Candidate(id: Candidate.rawID, text: letters)
        let part = first.map { Candidate(id: Self.firstID, text: $0.text) }
        let short = contraction.map { Candidate(id: Self.contractionID, text: $0.text) } ?? capital.map { Candidate(id: Self.capitalID, text: $0) }
        let beside = landing.map { Candidate(id: Self.landingID, text: $0) }
        let both = joinedText.map { Candidate(id: Self.pairID, text: $0) }
        let order = isRefused ? [typed, short, guess, beside, own, part]
            : known?.leads == true ? [own, typed, short]
            : contraction?.leads == true || capital != nil ? [short, typed, guess, own, part]
            : isRight || short != nil ? [typed, short, guess, own, part]
            : isKept ? [typed, beside, own] : [guess, landingLeads ? beside : nil, typed, beside, own, part]
        var texts = Set<String>()
        return (isPairRefused ? [typed, both] + order : [both] + order).compactMap { $0 }.filter { texts.insert($0.text).inserted }
    }

    /// it's raining, once raining shows what its was.
    private var joinedText: String? {
        guard let joined else { return nil }
        return joined.verdict == .contraction ? joined.word.contraction + " " + (capital ?? letters) : pair
    }

    /// The typed word if it may still turn out to be a contraction.
    var ambiguous: Ambiguous? {
        guard let contraction, !contraction.leads else { return nil }
        return Ambiguous(typed: letters, contraction: contraction.text)
    }

    static func isPair(_ candidate: Candidate) -> Bool { candidate.id == pairID }
    static func isCompletion(_ candidate: Candidate) -> Bool { candidate.id <= completionID }

    /// What `candidate` makes of these letters, without the word before.
    func own(_ candidate: Candidate) -> String {
        guard Self.isPair(candidate), let joined else { return candidate.text }
        return String(candidate.text.dropFirst(joined.word.contraction.count + 1))
    }

    mutating func append(_ letter: String, slips: [KeySlip] = []) {
        letters += letter
        self.slips.append(slips)
        forgetOffers()
    }

    mutating func deleteBackward() {
        _ = letters.popLast()
        _ = slips.popLast()
        forgetOffers()
        if isEmpty { picked = "" }
    }

    /// Picks only the first word and goes on with the rest. Returns the
    /// letters it was typed as, or nil when `candidate` is for all of them.
    mutating func pickFirst(_ candidate: Candidate) -> String? {
        guard candidate.id == Self.firstID, let first, first.text == candidate.text else { return nil }
        let typed = String(letters.prefix(first.length))
        picked += (picked.isEmpty ? "" : " ") + first.text
        letters.removeFirst(first.length)
        slips.removeFirst(first.length)
        forgetOffers()
        return typed
    }

    /// The letters with one of them read as the key beside it, where the
    /// finger was close to that. Likeliest first.
    var landings: [String] {
        let all = Array(letters)
        return all.indices.flatMap { place in
            slips[place].filter { $0.cost <= Self.landingCost }.map { slip in
                var changed = all
                changed[place] = all[place].isUppercase ? Character(slip.letter.uppercased()) : slip.letter
                return (text: String(changed), cost: slip.cost)
            }
        }.sorted { $0.cost < $1.cost }.map(\.text)
    }

    mutating func land(on text: String?, leads: Bool = true) { (landing, landingLeads) = (text, leads) }

    /// What the letters go in as by themselves, or nil while there is something
    /// to choose. A capital is nothing to choose, except for i, which may be
    /// the start of any word. Neither is what they may have been, but probably
    /// weren't, or how the word may go on.
    var settled: String? {
        let readings = readings
        if readings.count == 1 { return letters }
        guard readings.count == 2, correction == nil, known == nil, contraction == nil, joined == nil else { return nil }
        if capital != nil { return letters.count > 1 ? readings[0].text : nil }
        return landing != nil && !landingLeads ? letters : nil
    }

    var hasCompletions: Bool { !completions.isEmpty }

    /// The text model has nothing better, so the landing point alone doesn't
    /// decide either.
    mutating func keep() { isKept = true }

    mutating func offer(_ text: String, isWord: Bool = false, except blocked: Set<String> = []) {
        var text = text
        if let joined, joined.verdict == .unclear {
            let words = text.split(separator: " ", maxSplits: 1).map(String.init)
            guard words.count == 2 else { return }
            text = words[1]
            if words[0].lowercased() == joined.word.contraction.lowercased() {
                pair = joined.word.contraction + " " + text
                return
            }
            guard words[0] == joined.word.typed else { return }
        }
        guard !blocked.contains(text) else { return }
        // Dictionaries have the letter i, but nobody writes it alone.
        isRight = isWord && letters != "i"
        correction = text == letters ? nil : text
        isKept = correction == nil
        first = correction.flatMap { EnglishCorrection.firstWord(of: $0, typed: letters) }.flatMap { blocked.contains($0.text) ? nil : $0 }
        if text == known?.text { known = nil }
    }

    /// They have to be made again: the user's words changed.
    mutating func forgetOffers() {
        (correction, first, known, landing, contraction, joined, pair) = (nil, nil, nil, nil, nil, nil, nil)
        (isRight, isKept, isRefused, isPairRefused) = (false, false, false, false)
        (capital, completions) = (nil, [])
    }

    /// The user took corrections of these letters, or of them together with
    /// the word before, back.
    mutating func refuse(word: Bool, pair: Bool) { (isRefused, isPairRefused) = (word, pair) }

    /// its raining, for as long as the first of them may still be changed.
    var joinedLetters: String? { joined.map { $0.word.typed + " " + letters } }

    /// The user's own word for these letters. Where it leads there is nothing
    /// left to ask.
    mutating func recall(_ word: (text: String, leads: Bool)?) { known = word }

    mutating func contract(_ reading: Contractions.Reading?) { contraction = reading }

    mutating func capitalize(as text: String?) { capital = text }

    mutating func complete(with words: [String]) { completions = words }

    /// `before` is what stands before `word`.
    mutating func join(_ word: Ambiguous, after before: String) {
        joined = Joined(word: word, before: before, verdict: Contractions.verdict(on: word.typed, after: before, next: letters))
    }

    /// What is asked about: with the word before, where only both together
    /// tell.
    var question: String {
        joined.flatMap { $0.verdict == .unclear ? $0.word.typed + " " + letters : nil } ?? letters
    }

    /// Asks for every word that isn't settled here, however short: si is a
    /// slip as well.
    func request(before: String) -> RankingRequest? {
        guard known?.leads != true, contraction?.leads != true, joined?.verdict != .contraction, capital == nil || joined?.verdict == .unclear else { return nil }
        if let joined, joined.verdict == .unclear {
            var request = RankingRequest(before: joined.before, word: question)
            request.previous = joined.word
            return request
        }
        // The field may not show what was just picked yet.
        let isShown = !picked.isEmpty && before.hasSuffix(picked + " ")
        return RankingRequest(before: isShown ? String(before.dropLast(picked.count + 1)) : before, picked: picked, word: letters)
    }

    /// Not in the middle of a word, an address or a number.
    static func canBegin(after before: String) -> Bool {
        guard let last = before.last else { return true }
        return last.isWhitespace || "([{\"“‘".contains(last) || "，。！？、；：（《「『".contains(last) || PhraseHistory.isChinese(String(last))
    }

    /// Whether a mark ends the word, so that it takes the best guess as space
    /// does. The others may go on with it: don't, x-ray, me@.
    static func isEnded(by mark: String) -> Bool { ".,!?;:)\"…，。！？；：）”".contains(mark) }
}
