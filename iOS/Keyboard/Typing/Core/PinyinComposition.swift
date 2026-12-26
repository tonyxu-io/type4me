import Foundation

/// The letters being turned into Chinese and what has been fixed so far.
/// Nothing here reaches the text field until a method returns text.
final class PinyinComposition {
    struct Candidate: Identifiable, Equatable {
        /// The engine's index, `rawID` for the letters themselves, or below
        /// that one of `others`.
        let id: Int
        let text: String

        static let rawID = -1
    }

    private struct Choice {
        let text: String
        /// The slips in the letters it stands for.
        let fixes: [KeyFix]
    }

    /// The whole composition read otherwise than the engine has it now.
    private struct Reading {
        var text: String
        /// How many letters it covers.
        let end: Int
        var fixes: [KeyFix] = []
        var cost = 0.0
        /// The part of `cost` that is for slips and syllables cut short.
        var doubt = 0.0

        var isBesideKeys: Bool {
            !fixes.isEmpty && fixes.allSatisfy { if case .hit = $0.kind { true } else { false } }
        }
    }

    /// One of the ways to read everything typed, for a model to put in order.
    private struct Contender {
        let candidate: Candidate
        /// Spelled in full as typed: no similar sound, no slip. Or a slip in
        /// a whole sentence, about as likely as the letters themselves. The
        /// model hears of these first, and may still prefer another.
        let isLikely: Bool
        /// Not among `candidates` so far.
        let isNew: Bool
    }

    private let decoder: PinyinDecoding
    /// nil when slips to nearby keys aren't corrected.
    private let pinyin: PinyinSyllables?
    /// As typed: a–z and the apostrophe that separates syllables.
    private(set) var letters = ""
    /// For each letter, what else the finger may have meant.
    private var slips: [[KeySlip]] = []
    /// The slips corrected in what the engine holds now, besides those in
    /// `choices`.
    private var fixes: [KeyFix] = []
    /// The letters as the engine holds them now.
    private var spelling = KeySpelling([])
    private var paths = PinyinSyllables.Paths()
    /// What all of the letters may stand for, with and without slips undone,
    /// for a sentence model to tell apart. Likeliest first.
    private var rivals: [Reading] = []
    private var others: [Reading] = []
    /// The letters with an English name among them, and whether it goes first.
    private var mixed: (reading: Reading, words: [String], leads: Bool)?
    private var offersRaw = false
    /// The letters as typed aren't full syllables, so something had to be guessed.
    private var readsLoosely = false
    /// The letters are full syllables, but enough of them that a corrected
    /// sentence among `others` could be what was meant.
    private var slipsCompete = false
    private var contenders: [Contender] = []
    /// The engine can't undo a choice, so stepping back replays the others.
    /// Kept as text, one character per syllable: positions in the engine's
    /// list shift with every letter.
    private var choices: [Choice] = []
    /// What `choose` returned while letters stayed behind. It belongs to the
    /// same input, but is in the text field already.
    private var given = ""
    private(set) var candidates: [Candidate] = []
    /// What the user picked for these letters before goes first.
    var picks: PickHistory?
    /// And before those, what the user put in place of what they gave.
    var corrections: CorrectionHistory?
    /// Never among `candidates`, except as the letters themselves.
    var blocked: BlockedWords?
    /// As of the last key.
    private var hidden: Set<String> = []
    /// What the last `choose` that returned text made of which letters. nil
    /// for the letters themselves.
    private(set) var lastPick: Pick?
    /// The user's own at the front of `candidates`, and whether each is a
    /// correction of theirs rather than a pick.
    private var own: [(text: String, isCorrection: Bool)] = []
    /// What the model made of the letters so far. It holds while more come,
    /// until the model has seen those too.
    private struct Verdict {
        let letters: String
        let text: String
        /// What the engine made of the same letters.
        let local: String
        /// From the model on this phone, which may think again.
        let isLocal: Bool
    }
    private var verdict: Verdict?
    private let fuzzy: FuzzyPairs
    /// The candidate that the verdict put first.
    private var carried: Int?
    /// The first candidate before the user's own and the verdict.
    private var localFirst = ""
    /// Fewer letters than this may stand for anything.
    private static let minCorrected = 3
    private var total = 0
    /// How far into the engine's list `candidates` reaches.
    private var fetched = 0
    private static let pageSize = 40

    /// Readings tried for each key, which bounds the time it takes.
    private static let maxReadings = 24
    private static let maxShown = 3
    /// Texts for the sentence model to judge, over all readings. Of 1,000
    /// slips the right one is among the likeliest 3 for 809, 5 for 841, 8 for
    /// 863 and 30 for 871, and each more takes the model a few milliseconds.
    private static let maxRivals = 8
    /// How much likelier a slip has to be than letters that work as shorthand.
    /// Of 4,000 shorthand spellings of common words, 121 lost first place
    /// without it and 4 do with it; of 1,055 slips put right, 75 no longer
    /// come first.
    private static let shorthandLead = 6.0
    /// For a syllable given by its first letters, or a letter left over.
    private static let shorthandCost = 5.0
    private static let leeway = 3.0
    /// How much likelier a slip has to be than a sentence spelled in full.
    /// Little is enough: the engine already finds a sentence that makes sense
    /// far likelier than a slip. Of 20,000 correct words and sentences of this
    /// length, a handful lose first place.
    private static let sentenceLead = 0.5
    /// Shorter ones are too often words of their own: danai.
    private static let sentenceSyllables = 3

    /// What often comes after `before`, when that ends in Chinese. Not while
    /// composing: the decoder forgets its search for this.
    func associations(after before: String) -> [String] {
        let end = before.reversed().prefix(2).prefix { PhraseHistory.isChinese(String($0)) }
        return end.isEmpty || !isEmpty ? [] : decoder.associations(after: String(end.reversed()))
    }

    init(decoder: PinyinDecoding, options: TypingOptions = TypingOptions()) {
        self.decoder = decoder
        fuzzy = options.fuzzy
        decoder.setFuzzy(options.fuzzy)
        pinyin = options.correctsKeys ? PinyinSyllables(decoder.spellings, fuzzy: options.fuzzy) {
            decoder.searchSentence($0) ? decoder.sentenceCost : 20
        } : nil
        decoder.reset()
    }

    var isEmpty: Bool { letters.isEmpty }

    /// False when the letter can't be added.
    @discardableResult
    func append(_ letter: Character, slips: [KeySlip] = []) -> Bool {
        guard letters.count < decoder.maxLetters else { return false }
        if letter == "'", letters.isEmpty || letters.last == "'" { return false }
        letters.append(letter)
        self.slips.append(slips)
        decode()
        return true
    }

    /// Gives back the last choice first, then the last letter.
    func deleteBackward() {
        if !choices.isEmpty {
            choices.removeLast()
        } else if !letters.isEmpty {
            letters.removeLast()
            slips.removeLast()
            if letters.isEmpty { given = "" }
        }
        decode()
    }

    /// Returns text once everything is fixed. Letters the engine could not
    /// read stay behind as the next composition.
    func choose(_ candidate: Candidate) -> String? {
        lastPick = nil
        guard candidate.id != Candidate.rawID else { return takeRaw() }
        let typed = syllables
        let isDeliberate = !choices.isEmpty || candidate != candidates.first
        if candidate.id < Candidate.rawID {
            let other = others[Candidate.rawID - 1 - candidate.id]
            let text = chosenText + other.text
            let isGuess = candidate.id == carried && !isDeliberate && !PickHistory.hasSyllables(text)
            finish(at: other.end, with: text, typed, isDeliberate)
            lastPick?.isGuess = isGuess
            return text
        }
        guard candidate.id < total else { return nil }
        total = decoder.choose(candidate.id)
        let starts = starts
        // Slips further on are still to be chosen.
        let end = decoder.chosenCount < starts.count ? starts[decoder.chosenCount] : letters.count
        choices.append(Choice(text: candidate.text, fixes: fixes.filter { $0.position < end }))
        fixes.removeAll { $0.position < end }
        others = []
        rivals = []
        mixed = nil
        guard starts.count < 2 || decoder.chosenCount >= starts.count - 1 else {
            refresh()
            return nil
        }
        let text = decoder.candidate(at: 0) ?? candidate.text
        finish(at: starts.last ?? letters.count, with: text, typed, isDeliberate)
        return text
    }

    /// Goes on with the letters after `end`.
    private func finish(at end: Int, with text: String, _ syllables: [String], _ isDeliberate: Bool) {
        lastPick = Pick(input: letters.prefix(end).filter { $0 != "'" }, syllables: syllables, phrase: text, isDeliberate: isDeliberate)
        letters = String(letters.dropFirst(end).drop { $0 == "'" })
        given = letters.isEmpty ? "" : given + text
        slips.removeFirst(slips.count - letters.count)
        choices = []
        verdict = nil
        decode()
    }

    /// Ends the composition as typed. Characters already chosen stay.
    func takeRaw() -> String {
        let text = chosenText + unchosenLetters
        clear()
        return text
    }

    func clear() {
        letters = ""
        slips = []
        choices = []
        given = ""
        verdict = nil
        decode()
    }

    /// Works everything out anew after the user's words changed.
    func reload() { decode() }

    /// Fetches the next page of candidates; false when there are no more.
    @discardableResult
    func loadMore() -> Bool {
        guard fetched < total else { return false }
        let known = Set(candidates.map(\.text))
        let end = min(total, fetched + Self.pageSize)
        for index in fetched..<end {
            guard let text = decoder.candidate(at: index), !known.contains(text), !hidden.contains(text) else { continue }
            candidates.append(Candidate(id: index, text: text))
        }
        fetched = end
        return true
    }

    /// What the bar shows above the candidates: 我们 ming tian.
    var reading: String {
        if let mixed, mixed.leads, choices.isEmpty { return mixed.words.joined(separator: " ") }
        let parts = syllables.dropFirst(choices.isEmpty ? 0 : decoder.chosenCount) + [undecoded]
        return ([chosenText] + parts).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Ranking by a model

    /// Two syllables or more, none of them unfinished: possibly all of it.
    var isSpelledInFull: Bool {
        guard let known = pinyin else { return false }
        let chosen = decoder.chosenCount
        return decoder.syllableStarts.count - 1 - chosen >= 2 && isReadInFull(from: chosen, known)
    }

    /// Fewer letters that aren't pinyin say too little to be asked about soon.
    private static let minMixed = 6

    /// Whether the next short pause may be the end. Letters that can't be read
    /// as pinyin hold a slip, English or shorthand: where those end can't be
    /// told, and the engine has little to offer for them meanwhile.
    var isWorthAskingSoon: Bool {
        if isSpelledInFull { return true }
        guard let known = pinyin else { return false }
        let typed = Array(unchosenLetters.utf8)
        return typed.count >= Self.minMixed && !known.canRead(typed)
    }

    /// What to ask, or nil when there is nothing to choose between and too
    /// little typed to correct.
    func rankingRequest(before: String) -> RankingRequest? {
        guard !isEmpty else { return nil }
        contenders = findContenders()
        guard contenders.count > 1 || unchosenLetters.count >= Self.minCorrected else { return nil }
        // The field may not show what was just given back yet.
        let isShown = !given.isEmpty && before.hasSuffix(given)
        return RankingRequest(
            before: isShown ? String(before.dropLast(given.count)) : before,
            picked: given + chosenText,
            letters: unchosenLetters,
            syllables: (syllables.dropFirst(choices.isEmpty ? 0 : decoder.chosenCount) + [undecoded]).filter { !$0.isEmpty },
            candidates: contenders.map(\.candidate.text),
            isSpelledInFull: fixes.isEmpty && isSpelledInFull,
            fuzzy: fuzzy
        )
    }

    /// What the model says was meant comes first. Right behind it is what it
    /// couldn't know: the user's corrections, which are never sent, and picks
    /// it wasn't told about. Then the candidates in its order.
    func use(_ answer: RankingAnswer, isLocal: Bool = false) {
        // It was for fewer letters.
        candidates.removeAll { $0.id == carried }
        carried = nil
        rank(answer.order)
        let correction = answer.correction.flatMap { hidden.contains($0) ? nil : $0 }
        if let correction { offer(correction, at: 0) }
        let kept = own.filter { ($0.isCorrection || !answer.knewPicks) && $0.text != correction }
        let first = correction == nil ? 0 : 1
        verdict = choices.isEmpty && (kept.isEmpty || correction != nil) ? candidates.first.map { Verdict(letters: letters, text: $0.text, local: localFirst, isLocal: isLocal) } : nil
        for (place, item) in kept.enumerated() {
            guard let index = candidates.firstIndex(where: { $0.text == item.text }) else { continue }
            candidates.insert(candidates.remove(at: index), at: min(first + place, index))
        }
    }

    /// `order` lists positions in the last request's candidates.
    private func rank(_ order: [Int]) {
        guard order.count == contenders.count, order.allSatisfy(contenders.indices.contains) else { return }
        var ranked = order.map { contenders[$0] }
        contenders = []
        // One the bar didn't have is worth showing only ahead of one it had.
        while ranked.last?.isNew == true { ranked.removeLast() }
        let known = ranked.filter { !$0.isNew }.compactMap { contender in candidates.firstIndex(of: contender.candidate) }.sorted()
        guard let last = known.last else { return }
        let extra = ranked.count - known.count
        for (place, contender) in zip(known, ranked) { candidates[place] = contender.candidate }
        candidates.insert(contentsOf: ranked.suffix(extra).map(\.candidate), at: last + 1)
    }

    /// Offers `text` for all of the letters. The others stay in the same
    /// order. The engine may have it for the
    /// first of them only: 谢谢 of xiexei, which would leave ei behind.
    private func offer(_ text: String, at place: Int) {
        if let index = candidates.firstIndex(where: { $0.text == text }) {
            let known = candidates.remove(at: index)
            // Now it is there for another reason, and stays with the answer.
            if known.id == carried { carried = nil }
            if coversAll(known) { return candidates.insert(known, at: min(place, candidates.count)) }
        }
        others.append(Reading(text: text, end: letters.count))
        candidates.insert(Candidate(id: Candidate.rawID - others.count, text: text), at: min(place, candidates.count))
    }

    private func coversAll(_ candidate: Candidate) -> Bool {
        if candidate.id == Candidate.rawID { return true }
        if candidate.id < Candidate.rawID { return others[Candidate.rawID - 1 - candidate.id].end == letters.count }
        let starts = starts
        return starts.last == letters.count && candidate.text.utf16.count == starts.count - 1 - decoder.chosenCount
    }

    /// Keeps the verdict on the first letters in front of what the engine
    /// makes of the rest: 多久 stays 多久 when hao follows.
    private func carryVerdict() {
        guard let verdict, choices.isEmpty, letters.count > verdict.letters.count, letters.hasPrefix(verdict.letters),
              let text = continued(verdict), text != localFirst else { return }
        let known = others.count
        offer(text, at: 0)
        if others.count > known { carried = candidates[0].id }
    }

    /// The verdict and the letters since. nil where those change how the
    /// engine reads the old ones, or it can't read them all.
    private func continued(_ verdict: Verdict) -> String? {
        let end = verdict.letters.count
        // English isn't made of syllables, so nothing says where it ends.
        if verdict.text.contains(where: { $0.isASCII && $0.isLetter }) {
            let rest = unfinishedEnglish(verdict)
            let new = letters.dropFirst(end)
            if rest.hasPrefix(new) { return verdict.text }
            return readAlone((new.hasPrefix(rest) ? end + rest.count : end)..<letters.count).map { verdict.text + $0 }
        }
        let starts = starts
        guard starts.last == letters.count, let place = starts.firstIndex(of: end), place > 0,
              verdict.local.count == place, localFirst.count == starts.count - 1,
              localFirst.prefix(place - 1) == verdict.local.dropLast() else { return nil }
        // The last character may turn out to begin a word (是, 时间), unless
        // it ends one.
        let isSettled = verdict.text.count != place
            || place > 1 && readAlone(starts[place - 2]..<end) == String(verdict.text.suffix(2))
        return isSettled
            ? verdict.text + localFirst.dropFirst(place)
            : String(verdict.text.dropLast() + localFirst.dropFirst(place - 1))
    }

    /// The letters still to come of the word the verdict ends with: t when
    /// chatgp became ChatGPT.
    private func unfinishedEnglish(_ verdict: Verdict) -> String {
        let word = String(verdict.text.reversed().prefix { $0.isASCII && $0.isLetter }.reversed()).lowercased()
        let typed = (0...word.count).last { verdict.letters.lowercased().hasSuffix(word.prefix($0)) } ?? 0
        return typed > 0 ? String(word.dropFirst(typed)) : ""
    }

    /// What the engine makes of only these letters. nil unless it reads all.
    private func readAlone(_ range: Range<Int>) -> String? {
        defer { search() }
        let part = String(decoding: zip(spelling.letters, spelling.origins).filter { range.contains($1) }.map(\.0), as: UTF8.self)
        guard decoder.searchSentence(part), decoder.syllableStarts.last == part.count else { return nil }
        return decoder.candidate(at: 0)
    }

    private func findContenders() -> [Contender] {
        // The model is to judge all letters anew.
        let candidates = candidates.filter { $0.id != carried }
        let whole = candidates.first?.text.utf16.count ?? 0
        let shown = candidates.compactMap { candidate -> Contender? in
            guard candidate.id != Candidate.rawID, candidate.id < Candidate.rawID || candidate.text.utf16.count == whole else { return nil }
            let isTyped = candidate.id < 0
                ? slipsCompete || others[Candidate.rawID - 1 - candidate.id].fixes.isEmpty
                : fixes.isEmpty && decoder.isExact(candidate.id)
            return Contender(candidate: candidate, isLikely: isTyped && !readsLoosely, isNew: false)
        }
        guard let end = starts.last else { return shown }
        var known = Set(candidates.map(\.text))
        let new = decoder.sentences.compactMap { sentence -> Contender? in
            let text = String(decoding: sentence.text.utf16.dropFirst(decoder.chosenCount), as: UTF16.self)
            guard !hidden.contains(text), known.insert(text).inserted else { return nil }
            others.append(Reading(text: text, end: end, fixes: fixes))
            return Contender(
                candidate: Candidate(id: Candidate.rawID - others.count, text: text),
                isLikely: fixes.isEmpty && sentence.isExact && !readsLoosely, isNew: true
            )
        }
        let first = shown.prefix(RankingRequest.maxCandidates - new.count)
        // Behind those shown that are likely, or behind everything.
        let place = first.firstIndex { !$0.isLikely } ?? first.endIndex
        return first[..<place] + new.filter(\.isLikely) + first[place...] + new.filter { !$0.isLikely }
    }

    // MARK: - Ranking on this phone

    /// What a small model could decide here: which of these ways to read all
    /// the letters was meant. nil where that isn't for it to say.
    func localQuestion(before: String) -> LocalQuestion? {
        guard own.isEmpty, let first = candidates.first, first.id != Candidate.rawID, coversAll(first), !isDecidedByCloud else { return nil }
        let isShown = !given.isEmpty && before.hasSuffix(given)
        let before = (isShown ? before : before + given) + chosenText
        if rivals.count > 1 { return slipQuestion(before, first.text) }
        guard isSpelledInFull, fixes.isEmpty, !readsLoosely else { return nil }
        let others = findContenders().filter { $0.isLikely && $0.candidate.text != first.text && coversAll($0.candidate) }
        guard !others.isEmpty else { return nil }
        let isWord = isWord(first)
        // Nothing to go by but the dictionary, which knows words better.
        if isWord, before.last.map({ PhraseHistory.isChinese(String($0)) }) != true { return nil }
        return LocalQuestion(before: before, first: first.text, others: others.map(\.candidate.text), isWord: isWord)
    }

    /// Whole sentences with and without slips undone, each worth its slips and
    /// how likely the engine finds it.
    private func slipQuestion(_ before: String, _ first: String) -> LocalQuestion? {
        guard let held = rivals.first(where: { $0.text == first }) else { return nil }
        let others = rivals.filter { $0.text != first && !hidden.contains($0.text) }
        guard !others.isEmpty else { return nil }
        let costs = ([held] + others).map { LocalQuestion.Cost(slips: $0.doubt, engine: $0.cost - $0.doubt) }
        return LocalQuestion(before: before, first: first, others: others.map(\.text), isWord: false, costs: costs)
    }

    /// The text model has seen the first of these letters, and more of the
    /// field than the small one takes in.
    private var isDecidedByCloud: Bool {
        guard let verdict, choices.isEmpty else { return false }
        return !verdict.isLocal && letters.hasPrefix(verdict.letters)
    }

    /// One word of the dictionary, not several put together.
    private func isWord(_ candidate: Candidate) -> Bool {
        candidate.id > 0 || candidate.id == 0 && decoder.sentenceWords == 1
    }

    /// As many syllables make a sentence, which the text model reads better.
    static let longInput = 5

    /// What the letters are like, as far as it says who should judge them.
    var nature: InputNature {
        guard let known = pinyin else { return .mixed }
        if decoder.syllableStarts.count - 1 >= Self.longInput { return .long }
        if !fixes.isEmpty || readsLoosely || !known.canRead(Array(unchosenLetters.utf8)) { return .mixed }
        guard isSpelledInFull, own.isEmpty, let first = candidates.first else { return .plain }
        return isWord(first) ? .plain : .joined
    }

    // MARK: - Decoding

    private func decode() {
        fixes = []
        rivals = []
        others = []
        mixed = nil
        readsLoosely = false
        slipsCompete = false
        guard !letters.isEmpty else {
            decoder.reset()
            spelling = KeySpelling([])
            total = 0
            fetched = 0
            candidates = []
            return
        }
        search()
        offersRaw = !looksLikePinyin
        correctSlips()
        findEnglish()
        refresh()
    }

    /// Reads chatgptdeyijian as ChatGPT的意见. Only where the letters aren't
    /// pinyin but everything around the name is, so that no pinyin is taken
    /// for English.
    private func findEnglish() {
        guard let known = pinyin, choices.isEmpty else { return }
        let typed = Array(letters.utf8)
        guard typed.count >= EnglishNames.lengths.lowerBound, !known.canRead(typed) else { return }
        let (from, to) = known.splits(typed)
        var places: [(range: Range<Int>, name: String)] = []
        for start in typed.indices where from[start] {
            for length in EnglishNames.lengths where start + length <= typed.count && to[start + length] {
                let range = start..<start + length
                if let name = EnglishNames.name(for: String(decoding: typed[range], as: UTF8.self)) { places.append((range, name)) }
            }
        }
        guard !places.isEmpty else { return }
        let current = reading(known, fixes: fixes, slipCost: fixes.reduce(0) { $0 + $1.cost(typed: letters, slips) })
        defer { search() }
        for (range, name) in places {
            guard let before = readPart(typed[..<range.lowerBound]), let after = readPart(typed[range.upperBound...]) else { continue }
            let cost = before.cost + after.cost + EnglishNames.cost
            guard cost < mixed?.reading.cost ?? .infinity else { continue }
            let isComplete = current?.end == letters.count
            // Initials alone are a way to write.
            let leads = letters.contains(where: "aeiouv".contains) && (!isComplete || cost < current?.cost ?? .infinity)
            mixed = (
                Reading(text: before.text + name + after.text, end: letters.count, cost: cost),
                before.syllables + [String(decoding: typed[range], as: UTF8.self)] + after.syllables, leads
            )
        }
    }

    /// What the engine makes of only these letters. nil unless it reads all.
    private func readPart(_ part: ArraySlice<UInt8>) -> (text: String, syllables: [String], cost: Double)? {
        guard !part.isEmpty else { return ("", [], 0) }
        guard decoder.searchSentence(String(decoding: part, as: UTF8.self)), decoder.syllableStarts.last == part.count,
              let text = decoder.candidate(at: 0) else { return nil }
        let starts = decoder.syllableStarts, letters = Array(part)
        let syllables = zip(starts, starts.dropFirst()).map { String(decoding: letters[$0..<$1].filter { $0 != UInt8(ascii: "'") }, as: UTF8.self) }
        return (text, syllables, decoder.sentenceCost)
    }

    private func search() {
        repeat {
            if decoder.chosenCount > 0 { decoder.reset() }
            spelling = spelled(with: fixes)
            total = decoder.search(spelling.text)
        } while !replayChoices()
    }

    private func spelled(with fixes: [KeyFix]) -> KeySpelling {
        KeySpelling(Array(letters.utf8), fixes: choices.flatMap(\.fixes) + fixes)
    }

    /// Where each syllable starts, then where the decoded part ends, in the
    /// letters as typed.
    private var starts: [Int] {
        decoder.syllableStarts.map { spelling.origins.indices.contains($0) ? spelling.origins[$0] : letters.count }
    }

    /// Looks for readings in which slips are undone: keys beside the right
    /// one, letters swapped, left out or one too many.
    /// Letters that are full syllables as typed keep their place in front,
    /// unless they are a whole sentence and a slip makes a likelier one
    /// (doudakaike for 都打开了). So do ones that work as shorthand (baozj for
    /// 保证金) unless a slip is far likelier. Otherwise the likeliest reading
    /// takes it.
    private func correctSlips() {
        guard let known = pinyin, slips.contains(where: { !$0.isEmpty }) else { return }
        let chosen = decoder.chosenCount
        let starts = starts
        let first = chosen < starts.count ? starts[chosen] : 0
        let typed = Array(letters.utf8.dropFirst(first))
        // Initials alone are a way to write, not a slip.
        guard typed.contains(where: { "aeiouv".utf8.contains($0) }) else { return }
        let found = known.readings(typed, slips: Array(slips.dropFirst(first)), mayDropFirst: chosen == 0, limit: Self.maxReadings, paths: &paths)
            .map { path in path.fixes.map { KeyFix(position: $0.position + first, kind: $0.kind) } }
            .map { (fixes: $0, spelling: spelled(with: $0)) }
            .filter { $0.spelling.letters.count <= decoder.maxLetters }
        guard !found.isEmpty else { return }

        let asTyped = reading(known, slipCost: 0)
        let staysFirst = known.canRead(typed)
        readsLoosely = !staysFirst
        let isShorthand = !staysFirst && isReadAsShorthand(from: chosen, known)
        let isSentence = staysFirst && starts.count - 1 - chosen >= Self.sentenceSyllables && isReadInFull(from: chosen, known)
        let lead = isSentence ? Self.sentenceLead : isShorthand ? shorthandLead(from: chosen, known) : 0
        // Behind the letters as typed, a slightly less likely one is welcome.
        let limit = (asTyped?.cost ?? .infinity) + (staysFirst ? Self.leeway : 0)
        // In order, so that each search can go on from the one before.
        var texts = asTyped.map(alternatives) ?? []
        let all = found.sorted { $0.spelling.text < $1.spelling.text }.compactMap { item -> Reading? in
            guard decoder.searchSentence(item.spelling.text), decoder.chosenCount == chosen else { return nil }
            spelling = item.spelling
            let slipCost = item.fixes.reduce(0) { $0 + $1.cost(typed: letters, slips) }
            let reading = reading(known, fixes: item.fixes, slipCost: slipCost)
            if let reading { texts += alternatives(to: reading) }
            return reading
        }
        .filter { $0.end == letters.count }
        .sorted { $0.cost < $1.cost }
        var readings = all.filter { $0.cost < limit }
        slipsCompete = isSentence
        if !staysFirst || isSentence, let first = readings.first, first.cost + lead < asTyped?.cost ?? .infinity {
            fixes = readings.removeFirst().fixes
            let typed = [asTyped].compactMap { $0 }
            // A sentence spelled in full is the likeliest thing to go back to.
            readings = isSentence ? typed + readings : readings.prefix(Self.maxShown - 1) + typed
            readsLoosely = true
        }
        // Shorthand that keeps its place is the engine's to read.
        // A sentence that seems to go on may end in a slip instead.
        let isUnfinished = staysFirst && !isSentence && starts.count - 2 - chosen >= Self.sentenceSyllables
        if isSentence || isUnfinished || !staysFirst && (!isShorthand || !fixes.isEmpty || lead < Self.shorthandLead) {
            var known: Set<String> = []
            rivals = Array(texts.filter { $0.end == letters.count }.sorted { $0.cost < $1.cost }
                .filter { known.insert($0.text).inserted }.prefix(Self.maxRivals))
        }
        others = Array(readings.prefix(Self.maxShown))
        // Letters put in, left out or swapped must not crowd out keys hit
        // beside the right one, by far the most common slip.
        if fixes.isEmpty {
            let beside = readings.filter(\.isBesideKeys).prefix(Self.maxShown - 1)
            let rest = readings.filter { !$0.isBesideKeys }.prefix(Self.maxShown - beside.count)
            if others.filter(\.isBesideKeys).count < beside.count { others = (beside + rest).sorted { $0.cost < $1.cost } }
        }
        search()
    }

    /// The engine reads every letter, all of them as full syllables.
    private func isReadInFull(from chosen: Int, _ known: PinyinSyllables) -> Bool {
        let all = spelling.letters
        let starts = decoder.syllableStarts
        guard starts.last == all.count else { return false }
        return zip(starts, starts.dropFirst()).dropFirst(chosen).allSatisfy { start, end in
            known.isFull(all[start..<end].filter { $0 != UInt8(ascii: "'") })
        }
    }

    /// The engine reads every letter, each syllable in full or by its initial.
    private func isReadAsShorthand(from chosen: Int, _ known: PinyinSyllables) -> Bool {
        let all = spelling.letters
        let starts = decoder.syllableStarts
        guard starts.last == all.count else { return false }
        return zip(starts, starts.dropFirst()).dropFirst(chosen).allSatisfy { start, end in
            let syllable = all[start..<end].filter { $0 != UInt8(ascii: "'") }
            return syllable.count == 1 || ["zh", "ch", "sh"].contains(String(decoding: syllable, as: UTF8.self)) || known.isFull(syllable)
        }
    }

    /// Someone who writes a sentence out doesn't drop to initials in the middle
    /// of it. At the end one may be a syllable still being typed.
    private func shorthandLead(from chosen: Int, _ known: PinyinSyllables) -> Double {
        let starts = decoder.syllableStarts
        let isFull = zip(starts, starts.dropFirst()).dropFirst(chosen).map { start, end in
            end - start > 1 && known.isFull(spelling.letters[start..<end].filter { $0 != UInt8(ascii: "'") })
        }
        guard isFull.filter({ $0 }).count >= Self.sentenceSyllables else { return Self.shorthandLead }
        return isFull.dropLast().allSatisfy { $0 } ? Self.shorthandLead / 2 : 1
    }

    /// What the engine holds now, as far as it isn't chosen yet. nil when it
    /// takes a letter that was put in for a syllable of its own.
    private func reading(_ known: PinyinSyllables, fixes: [KeyFix] = [], slipCost: Double) -> Reading? {
        guard let sentence = decoder.candidate(at: 0) else { return nil }
        let letters = spelling.letters
        let starts = decoder.syllableStarts, places = self.starts
        guard zip(places, places.dropFirst()).allSatisfy(<) else { return nil }
        let end = starts.last ?? 0
        let shorthand = zip(starts, starts.dropFirst()).dropFirst(decoder.chosenCount)
            .filter { !known.isFull(letters[$0..<$1].filter { $0 != UInt8(ascii: "'") }) }.count
        let doubt = slipCost + Double(shorthand + letters.count - end) * Self.shorthandCost
        return Reading(
            text: String(decoding: sentence.utf16.dropFirst(decoder.chosenCount), as: UTF16.self),
            end: places.last ?? 0,
            fixes: fixes,
            cost: decoder.sentenceCost + doubt,
            doubt: doubt
        )
    }

    /// `reading`, which the engine holds now, and what else it finds likely
    /// for the same letters.
    private func alternatives(to reading: Reading) -> [Reading] {
        [reading] + decoder.sentences.dropFirst().filter(\.isExact).map { sentence in
            var other = reading
            other.text = String(decoding: sentence.text.utf16.dropFirst(decoder.chosenCount), as: UTF16.self)
            other.cost = sentence.cost + reading.doubt
            return other
        }
    }

    /// Drops a choice the letters no longer offer, and those after it. One
    /// that would now cover every syllable goes too: it is a candidate for
    /// the whole composition again, and fixing it would leave nothing to pick.
    /// Returns false when the letters then have to be read differently.
    private func replayChoices() -> Bool {
        for (position, choice) in choices.enumerated() {
            let syllablesLeft = decoder.syllableStarts.count - 1 - decoder.chosenCount
            guard choice.text.utf16.count < syllablesLeft,
                  let index = (0..<total).first(where: { decoder.candidate(at: $0) == choice.text }) else {
                let dropped = choices[position...]
                choices.removeSubrange(position...)
                return dropped.allSatisfy(\.fixes.isEmpty)
            }
            total = decoder.choose(index)
        }
        return true
    }

    private func refresh() {
        contenders = []
        candidates = []
        fetched = 0
        carried = nil
        hidden = blocked?.phrases ?? []
        if let verdict, hidden.contains(verdict.text) { self.verdict = nil }
        // The sentence includes what is already fixed; show only the rest.
        if total > 0, let sentence = decoder.candidate(at: 0) {
            let rest = String(decoding: sentence.utf16.dropFirst(decoder.chosenCount), as: UTF16.self)
            if !rest.isEmpty { candidates.append(Candidate(id: 0, text: rest)) }
            // A real word spelled as typed beats a guess at similar sounds.
            if total > 1, !decoder.isExact(0), decoder.isExact(1),
               let word = decoder.candidate(at: 1), word.utf16.count == rest.utf16.count {
                candidates.insert(Candidate(id: 1, text: word), at: 0)
            }
            fetched = 1
        }
        if candidates.isEmpty || offersRaw && choices.isEmpty {
            candidates.append(Candidate(id: Candidate.rawID, text: letters))
        }
        let whole = candidates.first?.text.utf16.count ?? 0
        var place = candidates.count
        loadMore()
        // Words that cover everything as typed come before corrections.
        if fixes.isEmpty, !offersRaw {
            place = candidates.firstIndex { $0.text.utf16.count < whole } ?? candidates.count
        }
        let new = others.enumerated().filter { other in !candidates.contains { $0.text == other.element.text } }
        candidates.insert(contentsOf: new.map { Candidate(id: Candidate.rawID - 1 - $0.offset, text: $0.element.text) }, at: place)
        localFirst = candidates.first?.text ?? ""
        if let mixed {
            offer(mixed.reading.text, at: mixed.leads ? 0 : 1)
            // Only the name was typed: the letters as they are come next.
            if mixed.leads, mixed.words.count == 1, let raw = candidates.firstIndex(where: { $0.id == Candidate.rawID }), raw > 1 {
                candidates.insert(candidates.remove(at: raw), at: 1)
            }
        }
        carryVerdict()
        leaveOutBlocked()
        putPicksFirst()
    }

    private func leaveOutBlocked() {
        guard !hidden.isEmpty else { return }
        let shown = candidates.filter { $0.id == Candidate.rawID || !hidden.contains($0.text) }
        guard shown.count < candidates.count else { return }
        let whole = candidates.first
        candidates = shown
        // Space must still take something for all the letters.
        if let whole, hidden.contains(whole.text), !shown.contains(where: coversAll) {
            let known = Set(shown.map(\.text)).union(hidden)
            let next = decoder.sentences.lazy
                .map { String(decoding: $0.text.utf16.dropFirst(self.decoder.chosenCount), as: UTF16.self) }
                .first { !$0.isEmpty && !known.contains($0) }
            if let next {
                others.append(Reading(text: next, end: starts.last ?? letters.count, fixes: fixes))
                candidates.insert(Candidate(id: Candidate.rawID - others.count, text: next), at: 0)
            }
        }
        if let carried, !candidates.contains(where: { $0.id == carried }) { self.carried = nil }
        if candidates.isEmpty { candidates = [Candidate(id: Candidate.rawID, text: letters)] }
    }

    /// Before the bar shows them, so nothing moves later.
    private func putPicksFirst() {
        own = []
        guard picks != nil || corrections != nil, choices.isEmpty, !letters.isEmpty else { return }
        let end = starts.last ?? 0
        // Also when only the shorthand is known: hlm holds no full syllable.
        let (input, spelled) = (letters.filter { $0 != "'" }, end == letters.count ? syllables : [])
        let corrected = corrections?.matches(input: input, syllables: spelled) ?? []
        let picked = picks?.matches(input: input, syllables: spelled) ?? []
        let matches = (corrected + picked.filter { pick in !corrected.contains { $0.phrase == pick.phrase } }).filter { !hidden.contains($0.phrase) }
        var place = 0
        for match in matches {
            if match.isCertain {
                offer(match.phrase, at: place)
            } else if let index = candidates.firstIndex(where: { $0.text == match.phrase }) {
                if candidates[index].id == carried { carried = nil }
                candidates.insert(candidates.remove(at: index), at: place)
            } else {
                continue
            }
            // Which of several single characters was meant is for the
            // sentence to say: 他, 她 or 它. So is what merely came first.
            if match.phrase.count > 1, match.isDeliberate, own.count == place { own.append((match.phrase, place < corrected.count)) }
            place += 1
        }
    }

    private var chosenText: String {
        guard !choices.isEmpty, let sentence = decoder.candidate(at: 0) else { return "" }
        return String(decoding: sentence.utf16.prefix(decoder.chosenCount), as: UTF16.self)
    }

    var unchosenLetters: String {
        guard !choices.isEmpty else { return letters }
        let starts = starts
        let chosen = decoder.chosenCount
        return chosen < starts.count ? String(letters.dropFirst(starts[chosen])) : ""
    }

    private var syllables: [String] {
        let all = Array(letters)
        let starts = starts.filter { $0 <= all.count }
        return zip(starts, starts.dropFirst()).map { String(all[$0..<$1].filter { $0 != "'" }) }
    }

    private var undecoded: String {
        String(letters.dropFirst(starts.last ?? 0).filter { $0 != "'" })
    }

    /// False for strings like "github", whose letters are then offered as
    /// they are. The last syllable may simply be unfinished.
    private var looksLikePinyin: Bool {
        guard letters.count >= 3, choices.isEmpty else { return true }
        return undecoded.isEmpty && syllables.dropLast().allSatisfy { $0.contains(where: "aeiouv".contains) }
    }
}
