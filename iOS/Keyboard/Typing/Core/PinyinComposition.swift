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

    /// One way to read all the letters still to be chosen, for the user to
    /// look through what it offers.
    struct ReadingGroup: Identifiable, Equatable {
        /// Its syllables as corrected: ni hao.
        let title: String
        fileprivate let fixes: [KeyFix]
        /// What tells it apart from the others.
        fileprivate(set) var label: ReadingLabel
        var id: String { title }

        /// The syllable to choose next.
        let syllable: String

        fileprivate init(title: String, fixes: [KeyFix]) {
            self.title = title
            self.fixes = fixes
            syllable = String(title.prefix { $0 != " " })
            label = ReadingLabel(syllable: syllable)
        }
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
        /// Those not chosen yet, with the slips undone: ni hao.
        var syllables = ""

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
    private var foundGroups: [ReadingGroup]?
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
        /// Rather than only an order.
        let isSentence: Bool
        /// The model gave an order, not only the one there was.
        let isOrdered: Bool
    }
    private var verdict: Verdict?
    /// The candidate with the user's corrections of words in it, which the
    /// text model isn't told.
    private var corrected: Int?
    private let fuzzy: FuzzyPairs
    private let names: EnglishNames
    /// The candidate that the verdict put first.
    private var carried: Int?
    /// The first candidate before the user's own and the verdict.
    private var localFirst = ""
    /// Fewer letters than this may stand for anything.
    private static let minCorrected = 3
    private var total = 0
    /// The engine's list as it is shown: rare characters behind all others.
    private var order: [Int] = []
    /// How far into `order` `candidates` reaches.
    private var fetched = 0
    private static let pageSize = 40

    /// Readings tried for each key, which bounds the time it takes.
    private static let maxReadings = 24
    private static let maxShown = 3
    private static let maxGroups = 8
    /// So many syllables to begin with come first. The other places go to the
    /// likeliest, however they begin.
    private static let maxDistinct = 5
    /// Readings that begin with the same syllable: da nao and da bai.
    private static let maxAlike = 2
    /// A similar sound the user asked for, or other places to split the
    /// syllables, is no slip at all.
    private static let similarCost = 1.0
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
    /// Slips that make a reading this much less likely than the best one are
    /// not worth a place.
    private static let maxDoubt = 6.0
    /// How much likelier a slip has to be than a sentence spelled in full.
    /// Little is enough: the engine already finds a sentence that makes sense
    /// far likelier than a slip. Of 20,000 correct words and sentences of this
    /// length, a handful lose first place.
    private static let sentenceLead = 0.5
    /// How far a touch may be from another key and still count for it against
    /// syllables spelled in full. In the middle of a key it is about 3.
    private static let maxLean = 1.5
    /// How much likelier any other fix has to make them.
    private static let spelledLead = 3.0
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
        names = options.names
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
        // A letter left out at the end of the chosen part stands at the place
        // where the rest begins: the g of ming in mintian.
        let place = decoder.chosenCount < starts.count ? decoder.syllableStarts[decoder.chosenCount] : spelling.letters.count
        var added = spelling.origins.prefix(place).filter { $0 == end }.count
        var chosen: [KeyFix] = [], left: [KeyFix] = []
        for fix in fixes {
            if fix.position < end {
                chosen.append(fix)
            } else if fix.position == end, added > 0, case .missed = fix.kind {
                added -= 1
                chosen.append(fix)
            } else {
                left.append(fix)
            }
        }
        choices.append(Choice(text: candidate.text, fixes: chosen))
        fixes = left
        others = []
        rivals = []
        foundGroups = nil
        mixed = nil
        guard starts.count < 2 || decoder.chosenCount >= starts.count - 1 else {
            refresh()
            return nil
        }
        let text = decoder.candidate(at: 0) ?? candidate.text
        finish(at: starts.last ?? letters.count, with: text, typed, isDeliberate)
        return text
    }

    /// `candidate` is one of those listed for `group`.
    func choose(_ candidate: Candidate, in group: ReadingGroup) -> String? {
        fixes = group.fixes
        search()
        // Whatever stood first there, this was looked for.
        candidates = []
        return choose(candidate)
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
        guard fetched < order.count else { return false }
        let end = min(order.count, fetched + Self.pageSize)
        candidates += engineCandidates(order[fetched..<end], besides: candidates)
        fetched = end
        return true
    }

    /// Every candidate at once, or only what one way to read the letters
    /// offers. The bar's own stay as they are.
    func allCandidates(in group: ReadingGroup? = nil) -> [Candidate] {
        guard let group else { return candidates + engineCandidates(order.dropFirst(fetched), besides: candidates) }
        return keepingState { offers(of: group.fixes) }
    }

    /// Reads the letters otherwise for a moment.
    private func keepingState<Result>(_ work: () -> Result) -> Result {
        let held = (fixes, choices)
        defer {
            (fixes, choices) = held
            search()
        }
        return work()
    }

    /// What the letters offer with other slips undone. Nothing where the
    /// choices made so far wouldn't hold.
    private func offers(of fixes: [KeyFix], limit: Int = .max) -> [Candidate] {
        let held = choices
        self.fixes = fixes
        search()
        guard choices.count == held.count else {
            choices = held
            return []
        }
        let order = commonFirst()
        let first = leading(order).filter { !hidden.contains($0.text) }
        let rest = order.dropFirst()
        return first + engineCandidates(limit < rest.count ? rest.prefix(limit) : rest, besides: first)
    }

    private func engineCandidates(_ places: ArraySlice<Int>, besides shown: [Candidate]) -> [Candidate] {
        var known = Set(shown.map(\.text)).union(hidden)
        return places.compactMap { index in
            guard let text = decoder.candidate(at: index), known.insert(text).inserted else { return nil }
            return Candidate(id: index, text: text)
        }
    }

    /// The engine counts how often characters are used in traditional text
    /// too, which puts 妳 among the first for ni. The sentence, which
    /// is always the engine's first, keeps its place.
    private func commonFirst() -> [Int] {
        var common: [Int] = [], rare: [Int] = []
        for index in 0..<total {
            if index > 0, let text = decoder.candidate(at: index), HanCharacters.isRare(text) {
                rare.append(index)
            } else {
                common.append(index)
            }
        }
        return common + rare
    }

    /// The sentence, and ahead of it a word that suits the letters better.
    private func leading(_ order: [Int]) -> [Candidate] {
        // The sentence includes what is already fixed; show only the rest.
        guard total > 0, let sentence = decoder.candidate(at: 0) else { return [] }
        let rest = String(decoding: sentence.utf16.dropFirst(decoder.chosenCount), as: UTF16.self)
        var first = rest.isEmpty ? [] : [Candidate(id: 0, text: rest)]
        // A real word spelled as typed beats a guess at similar sounds.
        if order.count > 1, !decoder.isExact(0), decoder.isExact(order[1]),
           let word = decoder.candidate(at: order[1]), word.utf16.count == rest.utf16.count {
            first.insert(Candidate(id: order[1], text: word), at: 0)
        }
        return first
    }

    /// What the bar shows above the candidates: 我们 ming tian.
    var reading: String {
        if let mixed, mixed.leads, choices.isEmpty { return mixed.words.joined(separator: " ") }
        let parts = syllables.dropFirst(choices.isEmpty ? 0 : decoder.chosenCount) + [undecoded]
        return ([chosenText] + parts).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The same, with the letters as the engine reads them now: after 大 of
    /// danai read as da nao, 大 nao. A name isn't cut into syllables, whatever
    /// slips the engine undid without it.
    var correctedReading: String { fixes.isEmpty || mixed?.leads == true && choices.isEmpty ? reading : reading(in: ReadingGroup(title: title, fixes: fixes)) }

    /// The same, with the letters read as in `group`.
    func reading(in group: ReadingGroup) -> String {
        [chosenText, group.title].filter { !$0.isEmpty }.joined(separator: " ")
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

    /// One or two initials and nothing else: h, hj, zhg.
    private var isBareInitials: Bool {
        let left = unchosenSyllables
        return left.count <= 2 && starts.last == letters.count && EverydayInitials.areInitials(left)
    }

    private var unchosenSyllables: [String] { Array(syllables.dropFirst(choices.isEmpty ? 0 : decoder.chosenCount)) }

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
        // Two initials can be read in dozens of ways. Any answer would be a
        // guess, and come after the bar was read.
        guard !isEmpty, !isBareInitials else { return nil }
        contenders = findContenders().filter { $0.candidate.id != corrected }
        guard contenders.count > 1 || unchosenLetters.count >= Self.minCorrected else { return nil }
        // The field may not show what was just given back yet.
        let isShown = !given.isEmpty && before.hasSuffix(given)
        return RankingRequest(
            before: isShown ? String(before.dropLast(given.count)) : before,
            picked: given + chosenText,
            letters: unchosenLetters,
            syllables: (unchosenSyllables + [undecoded]).filter { !$0.isEmpty },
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
        let isRanked = rank(answer.order)
        let correction = answer.correction.flatMap { hidden.contains($0) ? nil : $0 }
        if let correction { offer(correction, at: 0) }
        let kept = own.filter { ($0.isCorrection || !answer.knewPicks) && $0.text != correction }
        let first = correction == nil ? 0 : 1
        if correction == nil, !isRanked {
            // It said nothing. What the phone made of these letters stands.
            if verdict?.letters != letters { verdict = nil }
        } else {
            verdict = choices.isEmpty && (kept.isEmpty || correction != nil) ? candidates.first.map {
                Verdict(letters: letters, text: $0.text, local: localFirst, isLocal: isLocal, isSentence: correction != nil, isOrdered: answer.isOrdered)
            } : nil
        }
        for (place, item) in kept.enumerated() {
            guard let index = candidates.firstIndex(where: { $0.text == item.text }) else { continue }
            candidates.insert(candidates.remove(at: index), at: min(first + place, index))
        }
    }

    /// `order` lists positions in the last request's candidates. False if it
    /// is no order of them.
    private func rank(_ order: [Int]) -> Bool {
        guard !order.isEmpty, order.count == contenders.count, order.allSatisfy(contenders.indices.contains) else { return false }
        var ranked = order.map { contenders[$0] }
        contenders = []
        // One the bar didn't have is worth showing only ahead of one it had.
        while ranked.last?.isNew == true { ranked.removeLast() }
        let known = ranked.filter { !$0.isNew }.compactMap { contender in candidates.firstIndex(of: contender.candidate) }.sorted()
        guard let last = known.last else { return false }
        let extra = ranked.count - known.count
        for (place, contender) in zip(known, ranked) { candidates[place] = contender.candidate }
        candidates.insert(contentsOf: ranked.suffix(extra).map(\.candidate), at: last + 1)
        return true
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
        // What this phone thought of the first letters gives way to a name that
        // only shows with the later ones: 为什么哦, then 为什么 OpenAI.
        if verdict?.isLocal == true, mixed?.leads == true { return }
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

    /// Before a name every syllable is finished.
    private func readsAsTyped(_ range: Range<Int>, _ known: PinyinSyllables) -> Bool {
        let part = Array(Array(letters.utf8)[range])
        return part.isEmpty || (range.upperBound < letters.utf8.count ? known.splits(part).from[part.count] : known.canRead(part))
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
        if rivals.count > 1 {
            // So many letters don't spell a word of the dictionary by chance,
            // and the small model knows few idioms.
            if isWord(first), first.text.count >= Self.longWord { return nil }
            return slipQuestion(before, first.text)
        }
        if isBareInitials { return initialsQuestion(before, first.text) }
        guard isSpelledInFull, fixes.isEmpty, !readsLoosely else { return nil }
        let others = findContenders().filter { $0.isLikely && $0.candidate.text != first.text && coversAll($0.candidate) }
        guard !others.isEmpty else { return nil }
        let isWord = isWord(first)
        // Nothing to go by but the dictionary, which knows words better.
        if isWord, before.last.map({ PhraseHistory.isChinese(String($0)) }) != true { return nil }
        return LocalQuestion(before: before, first: first.text, others: others.map(\.candidate.text), isWord: isWord)
    }

    /// Which word was meant by its initials: 环境 after 保护, 回家 after 我想.
    /// Without a word before them nothing speaks against the usual one.
    private func initialsQuestion(_ before: String, _ first: String) -> LocalQuestion? {
        guard before.last.map({ PhraseHistory.isChinese(String($0)) }) == true else { return nil }
        let others = candidates.dropFirst().filter { $0.id > Candidate.rawID && coversAll($0) }.prefix(RankingRequest.maxCandidates - 1)
        guard !others.isEmpty else { return nil }
        // Not `isWord`: they all are, and initials say far less than full
        // pinyin for the one in front.
        return LocalQuestion(before: before, first: first, others: others.map(\.text), isWord: false)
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
    /// field than the small one takes in. Its sentence stands for the letters
    /// after it too, an order only for these very ones.
    private var isDecidedByCloud: Bool {
        guard let verdict, choices.isEmpty else { return false }
        guard !verdict.isLocal else { return false }
        return verdict.isSentence ? letters.hasPrefix(verdict.letters) : verdict.isOrdered && letters == verdict.letters
    }

    /// One word of the dictionary, not several put together.
    private func isWord(_ candidate: Candidate) -> Bool {
        candidate.id > 0 || candidate.id == 0 && decoder.sentenceWords == 1
    }

    /// Words as long as most idioms.
    private static let longWord = 4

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
        foundGroups = nil
        mixed = nil
        readsLoosely = false
        slipsCompete = false
        guard !letters.isEmpty else {
            decoder.reset()
            spelling = KeySpelling([])
            total = 0
            order = []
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

    /// Reads chatgptdeyijian as ChatGPT的意见, and with slips undone around the
    /// name and in it. Where the letters are pinyin as they stand, the name
    /// has to be far likelier: 为什么 OpenAI, not 哦盆栽. Common words are only
    /// looked for where they aren't, and with no slip beside them: zenmefixde.
    private func findEnglish() {
        guard let known = pinyin, choices.isEmpty, letters.utf8.count >= names.lengths.lowerBound else { return }
        let typed = Array(letters.utf8)
        let isPinyin = known.canRead(typed)
        let places = names.matches(in: typed, slips: slips).filter { place in
            !isPinyin || !place.isWord && place.slipCost == 0 && place.range.count >= EnglishNames.minAmongPinyin
        }
        guard !places.isEmpty else { return }
        let current = reading(known, fixes: fixes, slipCost: fixes.reduce(0) { $0 + $1.cost(typed: letters, slips) })
        let isComplete = current?.end == letters.count
        defer { search() }
        var parts: [Range<Int>: Part?] = [:]
        func part(_ range: Range<Int>, beside name: EnglishNames.Match) -> Part? {
            // Short names turn up by chance too easily among slips.
            guard !name.isWord && name.range.count >= EnglishNames.minAmongSlips || readsAsTyped(range, known) else { return nil }
            if let part = parts[range] { return part }
            let part = readPart(range, known)
            parts[range] = .some(part)
            return part
        }
        for place in places {
            guard let before = part(0..<place.range.lowerBound, beside: place),
                  before.cost + place.cost + place.slipCost < mixed?.reading.cost ?? .infinity,
                  let after = part(place.range.upperBound..<typed.count, beside: place) else { continue }
            let cost = before.cost + after.cost + place.cost + place.slipCost
            guard cost < mixed?.reading.cost ?? .infinity else { continue }
            let limit = isComplete ? current?.cost ?? .infinity : .infinity
            // Initials alone are a way to write.
            let leads = letters.contains(where: "aeiouv".contains) && cost + (isPinyin ? EnglishNames.pinyinLead : 0) < limit
            guard leads || !isPinyin && place.slipCost == 0 && (!place.isWord || cost < limit + EnglishNames.wordLeeway) else { continue }
            mixed = (
                Reading(text: before.text + place.name + after.text, end: letters.count, cost: cost),
                before.syllables + [place.name.lowercased()] + after.syllables, leads
            )
        }
    }

    private typealias Part = (text: String, syllables: [String], cost: Double)
    /// Ways to undo slips that are tried for the letters beside a name.
    private static let maxPartReadings = 8

    /// What the letters beside a name say: as typed where they are pinyin, the
    /// last syllable perhaps begun only, otherwise with slips undone. nil when
    /// nothing reads them all.
    private func readPart(_ range: Range<Int>, _ known: PinyinSyllables) -> Part? {
        let part = Array(letters.utf8)[range]
        guard !part.isEmpty else { return ("", [], 0) }
        let typed = Array(part)
        let to = range.upperBound < letters.utf8.count
        if readsAsTyped(range, known) { return readPart(typed) }
        var paths = PinyinSyllables.Paths()
        let around = Array(slips[range])
        let text = String(decoding: typed, as: UTF8.self)
        return known.readings(typed, slips: around, mayDropFirst: range.lowerBound == 0, limit: Self.maxPartReadings, paths: &paths)
            .prefix(Self.maxPartReadings)
            .compactMap { path -> Part? in
                guard !to || known.splits(path.letters).from[path.letters.count], var part = readPart(path.letters) else { return nil }
                part.cost += path.fixes.reduce(0) { $0 + $1.cost(typed: text, around) }
                return part
            }
            .min { $0.cost < $1.cost }
    }

    /// What the engine makes of only these letters. nil unless it reads all.
    private func readPart(_ letters: [UInt8]) -> Part? {
        guard decoder.searchSentence(String(decoding: letters, as: UTF8.self)), decoder.syllableStarts.last == letters.count,
              let text = decoder.candidate(at: 0) else { return nil }
        let starts = decoder.syllableStarts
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
        let goesOn = staysFirst && !isSentence && starts.count - 2 - chosen >= Self.sentenceSyllables
        // The last syllable may only be begun.
        let unfinished = isReadInFull(from: chosen, known) ? letters.count : starts.dropLast().last ?? letters.count
        // Syllables typed in full mean what they say: xia chong isn't xiao
        // chong. Against them speaks a finger that came down close to another
        // key, or a sentence that is far likelier.
        func mayCompete(_ reading: Reading) -> Bool {
            !staysFirst || reading.cost + Self.spelledLead < asTyped?.cost ?? .infinity || reading.fixes.allSatisfy { fix in
                fix.position >= unfinished || slips[fix.position].contains { slip in
                    if case .hit(let letter) = fix.kind { slip.letter.asciiValue == letter && slip.cost <= Self.maxLean } else { false }
                }
            }
        }
        // In order, so that each search can go on from the one before.
        var texts = asTyped.map(alternatives) ?? []
        let all = found.sorted { $0.spelling.text < $1.spelling.text }.compactMap { item -> Reading? in
            guard decoder.searchSentence(item.spelling.text), decoder.chosenCount == chosen else { return nil }
            spelling = item.spelling
            let slipCost = item.fixes.reduce(0) { $0 + $1.cost(typed: letters, slips) }
            let reading = reading(known, fixes: item.fixes, slipCost: slipCost)
            if let reading, mayCompete(reading) { texts += alternatives(to: reading) }
            return reading
        }
        .filter { $0.end == letters.count }
        .sorted { $0.cost < $1.cost }
        let best = min(all.first?.cost ?? .infinity, asTyped?.cost ?? .infinity)
        var readings = all.filter { $0.cost < limit && $0.cost <= best + Self.maxDoubt }
        slipsCompete = isSentence
        if !staysFirst || isSentence, let index = readings.firstIndex(where: mayCompete), readings[index].cost + lead < asTyped?.cost ?? .infinity {
            fixes = readings.remove(at: index).fixes
            let typed = [asTyped].compactMap { $0 }
            // A sentence spelled in full is the likeliest thing to go back to.
            readings = isSentence ? typed + readings : readings.prefix(Self.maxShown - 1) + typed
            readsLoosely = true
        }
        // Shorthand that keeps its place is the engine's to read.
        // A sentence that seems to go on may end in a slip instead.
        let isUnfinished = goesOn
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

    // MARK: - Other ways to read the letters

    /// The ways to read what isn't chosen yet, the one in use first. None if
    /// there is only that. Looked for when first asked, as only the list of
    /// all candidates shows them.
    var readingGroups: [ReadingGroup] {
        if let foundGroups { return foundGroups }
        let found = findGroups()
        foundGroups = found
        return found
    }

    /// Those of `candidates` that only another of the `readingGroups` offers.
    /// The list of all candidates has them there.
    var offeredElsewhere: Set<Int> {
        let titles = Set(readingGroups.dropFirst().map(\.title))
        guard !titles.isEmpty else { return [] }
        let known = Set((0..<total).compactMap { decoder.candidate(at: $0) })
        return Set(candidates.filter { candidate in
            guard candidate.id < Candidate.rawID else { return false }
            return titles.contains(others[Candidate.rawID - 1 - candidate.id].syllables) && !known.contains(candidate.text)
        }.map(\.id))
    }

    /// Unlike `correctSlips`, this doesn't judge whether there was a slip:
    /// the user looks for something else, whatever was typed and however well
    /// the keys were hit.
    private func findGroups() -> [ReadingGroup] {
        guard let known = pinyin, !letters.isEmpty, mixed?.leads != true else { return [] }
        let chosen = decoder.chosenCount
        let starts = starts
        guard chosen + 1 < starts.count else { return [] }
        let first = starts[chosen], next = starts[chosen + 1]
        // Initials alone are a way to write, and anything fits them.
        guard letters.utf8.dropFirst(first).contains(where: { "aeiouv".utf8.contains($0) }) else { return [] }
        let title = title
        return keepingState {
            let held = fixes
            let current = ReadingGroup(title: title, fixes: held)
            let nearby = zip(letters.utf8, slips).map { $1.isEmpty ? KeyLayout.centredSlips[$0] ?? [] : $1 }
            let found = variants(known, first..<next, chosen, nearby)
            let readings = found.sorted { $0.spelling.text < $1.spelling.text }.compactMap { item -> Reading? in
                guard decoder.searchSentence(item.spelling.text), decoder.chosenCount == chosen else {
                    // The next one needs the choices again.
                    if chosen > 0 {
                        fixes = held
                        search()
                    }
                    return nil
                }
                spelling = item.spelling
                return reading(known, fixes: item.fixes, slipCost: item.cost)
            }
            .filter { $0.end == letters.count && !$0.syllables.isEmpty }
            // A lone initial is no syllable to choose, unless it was typed.
            .filter { $0.fixes.isEmpty || known.isFull(Array($0.syllables.prefix { $0 != " " }.utf8)) }
            .sorted { $0.cost < $1.cost }
            var groups = [current] + pick(readings, besides: current)
            for (index, label) in ReadingLabel.labels(for: groups.map(\.title)).enumerated() { groups[index].label = label }
            return groups.count > 1 ? groups : []
        }
    }

    /// First what was typed, if something else is in use, and what the bar
    /// offers. Then the likeliest, each beginning with another syllable, and
    /// the likeliest that are left.
    private func pick(_ readings: [Reading], besides current: ReadingGroup) -> [ReadingGroup] {
        var titles: Set<String> = [current.title]
        var alike = [current.syllable: 1]
        var picked: [ReadingGroup] = []
        func add(_ reading: Reading, limit: Int) {
            guard picked.count < Self.maxGroups - 1, !titles.contains(reading.syllables) else { return }
            let syllable = String(reading.syllables.prefix { $0 != " " })
            guard alike[syllable, default: 0] < limit else { return }
            titles.insert(reading.syllables)
            guard !offers(of: reading.fixes, limit: Self.pageSize).isEmpty else { return }
            alike[syllable, default: 0] += 1
            picked.append(ReadingGroup(title: reading.syllables, fixes: reading.fixes))
        }
        if let typed = readings.first(where: { $0.fixes.isEmpty }) { add(typed, limit: .max) }
        let offered = Set(others.map(\.syllables))
        readings.filter { offered.contains($0.syllables) }.forEach { add($0, limit: .max) }
        for reading in readings where alike.count < Self.maxDistinct { add(reading, limit: 1) }
        readings.forEach { add($0, limit: Self.maxAlike) }
        return picked
    }

    /// Every way worth trying to read the letters from `next.lowerBound` on:
    /// as typed, with slips undone anywhere, and with only the syllable to
    /// choose next read otherwise, which in a long sentence is lost among all
    /// the others.
    private func variants(_ known: PinyinSyllables, _ next: Range<Int>, _ chosen: Int, _ nearby: [[KeySlip]]) -> [(fixes: [KeyFix], spelling: KeySpelling, cost: Double)] {
        let all = Array(letters.utf8), first = next.lowerBound
        let typed = Array(all[first...]), slips = Array(nearby[first...])
        let later = fixes.filter { $0.position >= next.upperBound }
        func cost(_ fixes: [KeyFix]) -> Double { fixes.reduce(0) { $0 + $1.cost(typed: letters, nearby) } }
        func moved(_ path: PinyinSyllables.Path) -> [KeyFix] { path.fixes.map { KeyFix(position: $0.position + first, kind: $0.kind) } }
        var found: [(fixes: [KeyFix], cost: Double)] = [([], 0)]
        var paths = PinyinSyllables.Paths()
        found += known.readings(typed, slips: slips, mayDropFirst: chosen == 0, limit: Self.maxReadings, paths: &paths).map(moved).map { ($0, cost($0)) }
        // An apostrophe may end the syllable.
        let syllable = all[next].filter { $0 != UInt8(ascii: "'") }
        paths = PinyinSyllables.Paths()
        found += known.readings(syllable, slips: Array(slips.prefix(syllable.count)), mayDropFirst: chosen == 0, limit: Self.maxReadings, paths: &paths)
            .filter { known.isFull($0.letters) }
            .map { moved($0) + later }.map { ($0, cost($0)) }
        found += fuzzy.respellings(of: String(decoding: syllable, as: UTF8.self))
            .filter { known.isFull(KeySpelling(syllable, fixes: [$0]).letters) }
            .map { [KeyFix(position: $0.position + first, kind: $0.kind)] + later }.map { ($0, Self.similarCost + cost(later)) }
        found += known.otherSplits(typed, besides: syllable.count)
            .map { ([KeyFix(position: $0 + first, kind: .missed(UInt8(ascii: "'")))], Self.similarCost) }
        var tried: Set<String> = []
        return found.sorted { $0.cost < $1.cost }
            .map { (fixes: $0.fixes, spelling: spelled(with: $0.fixes), cost: $0.cost) }
            .filter { $0.spelling.letters.count <= decoder.maxLetters && tried.insert($0.spelling.text).inserted }
    }

    private var title: String { (heldSyllables + [undecoded]).filter { !$0.isEmpty }.joined(separator: " ") }

    /// The syllables to choose, as the engine reads them.
    private var heldSyllables: [String] {
        let starts = decoder.syllableStarts
        return zip(starts, starts.dropFirst()).dropFirst(decoder.chosenCount)
            .map { String(decoding: spelling.letters[$0..<$1].filter { $0 != UInt8(ascii: "'") }, as: UTF8.self) }
            .filter { !$0.isEmpty }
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
            doubt: doubt,
            syllables: heldSyllables.joined(separator: " ")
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
        corrected = nil
        hidden = blocked?.phrases ?? []
        if let verdict, hidden.contains(verdict.text) { self.verdict = nil }
        order = commonFirst()
        candidates = leading(order)
        if !order.isEmpty { fetched = 1 }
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
        putEverydayFirst()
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
        offerCorrectedParts()
    }

    /// Before the bar shows them, so nothing moves later.
    private func putEverydayFirst() {
        guard isBareInitials else { return }
        var place = 0
        for word in EverydayInitials.words(for: unchosenSyllables) where !hidden.contains(word) {
            if let index = candidates.firstIndex(where: { $0.text == word }) {
                candidates.insert(candidates.remove(at: index), at: place)
            } else if let index = order.dropFirst(fetched).first(where: { decoder.candidate(at: $0) == word }) {
                candidates.insert(Candidate(id: index, text: word), at: place)
            } else { continue }
            place += 1
        }
    }

    /// The sentence with words in it the way the user corrected them. Second,
    /// as here another word may be meant; the model on this phone can put it
    /// first.
    private func offerCorrectedParts() {
        guard let corrections, own.isEmpty, choices.isEmpty, fixes.isEmpty,
              let first = candidates.first, first.id != Candidate.rawID, coversAll(first) else { return }
        let syllables = syllables
        guard syllables.count > 2, starts.last == letters.count, first.text.count == syllables.count, PhraseHistory.isChinese(first.text) else { return }
        let parts = corrections.parts(of: syllables, excluding: hidden)
        guard !parts.isEmpty else { return }
        var characters = Array(first.text)
        for part in parts { characters.replaceSubrange(part.place, with: part.right) }
        let text = String(characters)
        guard text != first.text, !hidden.contains(text) else { return }
        offer(text, at: 1)
        corrected = candidates[1].id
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
            } else if match.phrase.count == 1, let index = order.dropFirst(fetched).first(where: { decoder.candidate(at: $0) == match.phrase }) {
                // Rare in general, but not for this user.
                candidates.insert(Candidate(id: index, text: match.phrase), at: place)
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
