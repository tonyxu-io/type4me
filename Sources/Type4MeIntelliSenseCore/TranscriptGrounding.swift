import Foundation

/// Checks that the names in a cleaned-up text were said. A text model that sees
/// hotwords, a user's background or nearby text sometimes puts a name from
/// there in place of ordinary words.
public enum TranscriptGrounding {
    public enum Violation: Equatable, Sendable {
        /// A name that sounds like nothing in the transcript.
        case ungroundedTerm(String)
        /// "为什么为什么" came back as something else, or only once.
        case lostRepetition

        /// For logs, which don't get the user's words.
        public var reason: String {
            switch self {
            case .ungroundedTerm: return "ungroundedTerm"
            case .lostRepetition: return "repetitionLost"
            }
        }
    }

    /// For text that stays in the language it was said in. `knownTerms` are
    /// names the model was given, which also catches the ones that can't be
    /// told from ordinary words, like Chinese names.
    public static func violation(
        input: String,
        output: String,
        knownTerms: [String] = []
    ) -> Violation? {
        let source = Source(input)
        if let term = ungroundedKnownTerm(in: output, source: source, knownTerms: knownTerms) {
            return .ungroundedTerm(term)
        }
        // Chinese text gets no new Latin words at all; English text can be
        // reworded, so there only what is written like a name counts.
        let everyWordCounts = source.hanCount > source.latinWords.count
        for word in latinWords(in: output) where everyWordCounts || word.looksLikeName {
            if everyWordCounts, isUnit(word.text), source.hasNumber { continue }
            if !source.grounds(word.text) { return .ungroundedTerm(word.text) }
        }
        return losesRepetition(input: input, output: output) ? .lostRepetition : nil
    }

    /// Names in `output` that weren't said but are in what the model was given,
    /// for results that may contain new words, such as translations.
    public static func termsTaken(
        from given: String,
        knownTerms: [String],
        input: String,
        output: String
    ) -> [String] {
        let source = Source(input)
        let givenWords = Set(latinWords(in: given).map { $0.text.lowercased() })
        var terms = latinWords(in: output)
            .filter { $0.looksLikeName && givenWords.contains($0.text.lowercased()) && !source.grounds($0.text) }
            .map(\.text)
        if let known = ungroundedKnownTerm(in: output, source: source, knownTerms: knownTerms) { terms.append(known) }
        return terms
    }

    /// The hotwords a transcript consists of; empty when it has other words.
    public static func hotwordsMakingUp(_ transcript: String, hotwords: [String]) -> [String] {
        var rest = compact(transcript)
        guard !rest.isEmpty else { return [] }
        var found: [String] = []
        for word in hotwords.sorted(by: { $0.count > $1.count }) {
            let key = compact(word)
            guard !key.isEmpty, rest.contains(key) else { continue }
            rest = rest.replacingOccurrences(of: key, with: " ")
            found.append(word)
        }
        return rest.allSatisfy(\.isWhitespace) ? found : []
    }

    /// Whether `term` may be what `transcript` says, spelled another way.
    public static func soundsLike(_ term: String, in transcript: String, minimum: Double = 0.6) -> Bool {
        let source = Source(transcript)
        return pieces(of: term).allSatisfy { source.grounds($0, minimum: minimum) }
    }

    // MARK: - Terms

    private struct Word {
        let text: String
        let looksLikeName: Bool
    }

    private static let latinWord = try! NSRegularExpression(pattern: #"\p{Latin}[\p{Latin}\p{M}]+"#)

    private static func latinWords(in text: String) -> [Word] {
        latinWord.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let word = String(text[range])
            let hasInnerCapital = word.dropFirst().contains(where: \.isUppercase)
            let startsCapitalized = word.first?.isUppercase ?? false
            let before = text[..<range.lowerBound].last { !$0.isWhitespace && !"\"'“‘(*#`-•".contains($0) }
            let startsSentence = before.map { $0.isNewline || "。！？.!?:：)".contains($0) } ?? true
            let startsLine = text[..<range.lowerBound].last { $0 != " " }?.isNewline ?? true
            return Word(text: word, looksLikeName: hasInnerCapital || (startsCapitalized && !startsSentence && !startsLine))
        }
    }

    private static func ungroundedKnownTerm(in output: String, source: Source, knownTerms: [String]) -> String? {
        knownTerms.first { term in
            let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term.count > 1, contains(term, in: output) else { return false }
            return !pieces(of: term).allSatisfy { source.grounds($0) }
        }
    }

    /// Not inside a longer Latin word: "Go" isn't in "going".
    private static func contains(_ term: String, in text: String) -> Bool {
        let pattern = #"(?<![A-Za-z])"# + NSRegularExpression.escapedPattern(for: term) + #"(?![A-Za-z])"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Latin words and runs of Han; other rules look after digits.
    private static func pieces(of term: String) -> [String] {
        var pieces = latinWords(in: term).map(\.text)
        let han = String(term.filter(isHan))
        if !han.isEmpty { pieces.append(han) }
        return pieces
    }

    private static let units: Set<String> = [
        "am", "pm", "kg", "mg", "km", "cm", "mm", "nm", "ml", "kb", "mb", "gb", "tb", "kbps", "mbps", "gbps",
        "hz", "khz", "mhz", "ghz", "ms", "min", "kw", "kwh", "mah", "db", "px", "pt",
        "usd", "rmb", "cny", "eur", "gbp", "jpy", "hkd",
    ]

    private static func isUnit(_ word: String) -> Bool { units.contains(word.lowercased()) }

    private static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
    }

    /// Letters and digits only, lowercased.
    private static func compact(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber })
    }

    // MARK: - Sound

    /// A transcript as syllables, so that a name can be looked for by sound.
    private struct Source {
        let compacted: String
        let hanCount: Int
        let latinWords: [String]
        let hasNumber: Bool
        private let initials: String
        private let syllables: [(letters: String, consonants: String)]

        init(_ text: String) {
            compacted = compact(text)
            hanCount = text.filter(isHan).count
            latinWords = TranscriptGrounding.latinWords(in: text).map(\.text)
            hasNumber = text.contains { $0.isNumber || "零一二两三四五六七八九十百千万".contains($0) }
            let words = text.split { !$0.isLetter }
            initials = String(words.compactMap { word in word.first.flatMap { $0.isASCII ? $0 : nil } }).lowercased()
            syllables = romanized(text)
        }

        func grounds(_ term: String, minimum: Double = 0.6) -> Bool {
            let key = compact(term)
            guard !key.isEmpty, !compacted.contains(key) else { return true }
            // "as soon as possible" and ASAP
            if key.count >= 3, initials.contains(key) { return true }
            let parts = romanized(term)
            let letters = parts.map(\.letters).joined()
            let consonants = parts.map(\.consonants).joined()
            guard !letters.isEmpty else { return true }
            let longest = letters.count * 8 / 5 + 2
            for start in syllables.indices {
                var heard = "", heardConsonants = ""
                for syllable in syllables[start...] {
                    heard += syllable.letters
                    heardConsonants += syllable.consonants
                    guard heard.count <= longest else { break }
                    let similarity = similarity(letters, heard)
                    if similarity >= minimum { return true }
                    // "派森" and Python share little spelling, but the consonants.
                    if consonants.first == heardConsonants.first,
                       consonants.count >= 3
                        ? similarity >= 0.3 && TranscriptGrounding.similarity(consonants, heardConsonants) >= 0.75
                        : consonants.count == 2 && consonants == heardConsonants && similarity >= 0.5 {
                        return true
                    }
                }
            }
            return false
        }

        private func similarity(_ a: String, _ b: String) -> Double { TranscriptGrounding.similarity(a, b) }
    }

    private static func romanized(_ text: String) -> [(letters: String, consonants: String)] {
        var result: [(String, String)] = []
        var latin = ""
        func flush() {
            if !latin.isEmpty { result.append((latin, consonants(latin, isPinyin: false))) }
            latin = ""
        }
        for character in text {
            if character.isASCII, character.isLetter {
                latin += character.lowercased()
                continue
            }
            flush()
            guard character.isLetter, let sound = String(character).applyingTransform(.toLatin, reverse: false) else { continue }
            let letters = sound.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .filter { $0.isASCII && $0.isLetter }
            if !letters.isEmpty { result.append((letters, consonants(letters, isPinyin: isHan(character)))) }
        }
        flush()
        return result
    }

    /// The consonants, with those that are mixed up between Chinese and
    /// English made the same.
    private static func consonants(_ letters: String, isPinyin: Bool) -> String {
        var text = letters
        for (spelling, sound) in [("sch", "s"), ("tch", "s"), ("ph", "f"), ("th", "s"), ("sh", "s"), ("ch", "s"), ("zh", "s"), ("wh", "f"), ("ng", "n"), ("ck", "k")] {
            text = text.replacingOccurrences(of: spelling, with: sound)
        }
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let sound: Character
            switch character {
            case "a", "e", "i", "o", "u", "y": continue
            case "b", "p": sound = "p"
            case "d", "t": sound = "t"
            case "g", "k": sound = "k"
            case "q": sound = isPinyin ? "s" : "k"
            case "c": sound = isPinyin || next.map { "eiy".contains($0) } ?? false ? "s" : "k"
            case "j", "s", "x", "z": sound = "s"
            case "f", "v", "w": sound = "f"
            case "r":
                // Silent in "cursor", unlike in "ray".
                guard isPinyin || next.map({ "aeiouy".contains($0) }) ?? false else { continue }
                sound = "l"
            default: sound = character
            }
            if result.last != sound { result.append(sound) }
        }
        return result
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? diagonal : min(diagonal, row[j], row[j - 1]) + 1
                diagonal = row[j]
                row[j] = cost
            }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }

    // MARK: - Repetition

    /// Said twice while thinking, not to make a point.
    private static let fillers: Set<String> = [
        "那个", "这个", "就是", "就是说", "然后", "所以", "嗯嗯", "呃呃", "啊啊", "额额", "um", "uh", "er", "erm", "like",
    ]

    /// Only when a phrase said again and again is all there is: inside a
    /// sentence it can be a stutter, which cleanup removes.
    private static func losesRepetition(input: String, output: String) -> Bool {
        let units = repetitionUnits(input)
        guard let unit = repeatedUnit(units), !fillers.contains(unit.text) else { return false }
        let cleaned = repetitionUnits(output)
        if cleaned.joined().components(separatedBy: unit.text).count - 1 >= unit.count { return false }
        // The same number of times in a corrected spelling.
        return (repeatedUnit(cleaned)?.count ?? 1) < unit.count
    }

    /// Han one by one, Latin by the word.
    private static func repetitionUnits(_ text: String) -> [String] {
        var units: [String] = []
        var word = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber, !isHan(character) {
                word.append(character)
                continue
            }
            if !word.isEmpty { units.append(word); word = "" }
            if isHan(character) { units.append(String(character)) }
        }
        if !word.isEmpty { units.append(word) }
        return units
    }

    private static func repeatedUnit(_ units: [String]) -> (text: String, count: Int)? {
        guard units.count >= 2 else { return nil }
        for size in 1...min(10, units.count / 2) where units.count.isMultiple(of: size) {
            guard units.indices.allSatisfy({ units[$0] == units[$0 % size] }) else { continue }
            let text = units.prefix(size).joined()
            // 我我 is a stutter and 谢谢 a word.
            return text.count >= 2 ? (text, units.count / size) : nil
        }
        return nil
    }
}
