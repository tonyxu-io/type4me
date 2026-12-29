import Foundation

/// Smart Cleanup without the text model, for when there is none, it can't be
/// reached or its reply can't be used: removes sounds of hesitation, carries
/// out corrections that were said out loud and completes the punctuation.
///
/// Goes by fixed rules, so it only touches what they are sure of. A
/// correction needs both a phrase that announces it and a value of the same
/// kind on either side; everything else stays as it was said.
enum LocalCleanup {
    /// `startsSentence` is off after an unfinished sentence, `endsSentence`
    /// where a full stop would be wrong: a search box, or the middle of a line.
    static func apply(_ text: String, startsSentence: Bool = true, endsSentence: Bool = true) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = removingHesitation(trimmed)
        result = resolvingCorrections(in: result)
        result = removingRestarts(in: result)
        result = normalizingPunctuation(result)
        if endsSentence { result = endingSentence(result, capitalizes: startsSentence) }
        return result.isEmpty ? text : result
    }

    // MARK: - Hesitation

    private static let chineseHesitation = regex(#"([，,、]?)\s*(?<!打)呃+(?!逆)[…\s]*([，,、]?)\s*"#)
    /// At the start it can be an answer, so only between commas.
    private static let chineseHum = regex(#"([，,])\s*嗯+(?:[，,…]|\s)+"#)
    private static let englishHesitation = regex(#"(,?)\s*(?<![\p{L}\p{N}'’-])(?:[Uu]m+|[Uu]h+|[Ee]rm)(?![\p{L}\p{N}'’-])(,?)\s*"#)

    private static func removingHesitation(_ text: String) -> String {
        var result = replace(chineseHesitation, in: text) { groups, isStart in
            if isStart { return "" }
            return groups[1].isEmpty ? groups[2] : groups[1]
        }
        result = replace(chineseHum, in: result) { groups, _ in groups[1] }
        let wasCapitalized = result.first?.isUppercase ?? false
        let spoken = replace(englishHesitation, in: result) { groups, isStart in
            if isStart { return "" }
            return groups[1].isEmpty != groups[2].isEmpty ? ", " : " "
        }
        guard spoken != result else { return result }
        let tidy = spoken.replacingOccurrences(of: #"\s+(?=[,.!?]|$)"#, with: "", options: .regularExpression)
        return wasCapitalized ? capitalized(tidy) : tidy
    }

    // MARK: - Corrections

    /// Something that can be said again with another value. `parts` are its
    /// groups; what the new value leaves out is kept from the old one.
    private struct Kind {
        let pattern: NSRegularExpression
        let atStart: NSRegularExpression
        /// Whether a last part missing from the new value may only be kept
        /// where nothing follows, as in "3 pm, no wait, 4".
        let hasUnit: Bool

        init(_ pattern: String, hasUnit: Bool = false) {
            self.pattern = LocalCleanup.regex("(?i)" + pattern)
            atStart = LocalCleanup.regex("(?i)^(?:" + pattern + ")")
            self.hasUnit = hasUnit
        }
    }

    private struct Marker {
        let pattern: NSRegularExpression
        /// Also ordinary words, so these need a pause before them or a
        /// phrase like 应该是 right after them.
        let ambiguous: Set<String>
        let kinds: [Kind]
    }

    private static let chinese: Marker = {
        let day = "大后天|大前天|今天|明天|后天|昨天|前天|(?:下下|下|这|本|上)?个?(?:周|星期|礼拜)[一二三四五六日天]"
        let period = "凌晨|早上|上午|中午|下午|傍晚|晚上"
        let hour = "(?:[0-9]{1,2}|十[一二]?|[一二两三四五六七八九])"
        let minute = "(?:半|[一三]刻|[0-9]{1,2}分|[0-9]{2}|[二三四五]?十[一二三四五六七八九]?分?|零?[一二三四五六七八九]分)"
        let time = "(?<![0-9快慢多少大小早晚有好差])\(hour)点\(minute)?|(?<![0-9])[0-9]{1,2}[:：][0-9]{2}(?![0-9])"
        let unit = "个人|个月|个|人|块钱|块|万元|元|万|分钟|小时|天|周|月|号|日|次|份|台|页|岁|公斤|斤|公里|米|%|％"
        let number = #"(?<![A-Za-z0-9.:：])[0-9]+(?:\.[0-9]+)?(?![0-9.:：]*[0-9:：])|[零一二两三四五六七八九十百千万]+(?=\#(unit))"#
        return Marker(
            pattern: regex(
                #"([\s，,。.…、]*(?:[嗯啊][\s，,]+)?)(?<!对)(?<!是)(不对不对|[哦噢啊]不对|[哦噢啊]不(?![是要能会用行可好过])|我?说错了|不对|错了)(?:(应该是|应该|改成|改到|换成|是)|[\s，,。.]*(?:应该是|应该|改成|改到|换成|是)?)[\s，,]*"#
            ),
            ambiguous: ["不对", "错了"],
            kinds: [
                Kind("(\(day))?(\(period))?(\(time))"),
                Kind("(\(day))(\(period))?"),
                Kind("(\(period))"),
                Kind("(\(number))(\(unit))?", hasUnit: true),
            ]
        )
    }()

    private static let english: Marker = {
        let day = "(?:next |this |last )?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)|tomorrow|today|tonight|yesterday"
        let unit = #"a\.m\.|p\.m\.|(?:am|pm|o['’]clock|percent|dollars|bucks|minutes|hours|days|weeks|months|people)\b|%"#
        let number = #"(?<![\p{L}\p{N}.:])\$?[0-9]+(?:[.,:][0-9]+)*(?![0-9])|\b(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty)\b"#
        return Marker(
            pattern: regex(
                #"(?i)([\s,.;—-]*)\b(?:oh,?\s+)?(no,?\s+wait|wait,?\s+no|no,?\s+sorry|sorry,?\s+no|actually,?\s+no|scratch\s+that|i\s+meant?|make\s+(?:it|that))\b[\s,.;:]*(?:make\s+(?:it|that)\s+|i\s+meant?\s+|let['’]s\s+(?:do|say|make\s+it)\s+)?(?:(?:at|on)\s+)?()"#
            ),
            ambiguous: ["make it", "make that", "i mean", "i meant"],
            kinds: [
                Kind("\\b(\(day))\\b"),
                Kind("(\(number))(\\s?(?:\(unit)))?", hasUnit: true),
            ]
        )
    }()

    private static func resolvingCorrections(in text: String) -> String {
        var text = text
        for marker in [chinese, english] {
            // Someone can correct themselves more than once.
            for _ in 0..<8 {
                guard let next = resolvingFirst(marker, in: text) else { break }
                text = next
            }
        }
        return text
    }

    private static func resolvingFirst(_ marker: Marker, in text: String) -> String? {
        let string = text as NSString
        for match in marker.pattern.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            let word = group(2, of: match, in: string).lowercased()
            let pauses = group(1, of: match, in: string).contains { ",，。.…、;—-".contains($0) }
            if marker.ambiguous.contains(word), !pauses, group(3, of: match, in: string).isEmpty { continue }
            let before = string.substring(to: match.range.location)
            let after = string.substring(from: NSMaxRange(match.range))
            for kind in marker.kinds {
                if let result = correct(kind, before: before, after: after) { return result }
            }
        }
        return nil
    }

    private static let clauseEnd = regex(#"^\s*(?:$|[，,。；;！!？?\n]|\.(?![0-9]))"#)
    /// "Not three, but four is": both are meant.
    private static let contrast = regex("^\\s*(?:才|也|都|就对|是对|(?:is|was)\\s+(?:right|correct))")

    private static func correct(_ kind: Kind, before: String, after: String) -> String? {
        let old = before as NSString, new = after as NSString
        guard let replacement = kind.atStart.firstMatch(in: after, range: NSRange(location: 0, length: new.length)) else { return nil }
        let rest = new.substring(from: NSMaxRange(replacement.range))
        guard !matches(contrast, rest) else { return nil }
        let start = sentenceStart(in: before)
        let values = kind.pattern.matches(in: before, range: NSRange(location: start, length: old.length - start))
        guard let value = values.last else { return nil }
        let isAdjacent = NSMaxRange(value.range) == old.length
        let endsClause = matches(clauseEnd, rest)
        // With words in between it has to be clear what is meant.
        guard isAdjacent || (values.count == 1 && endsClause) else { return nil }

        let count = kind.pattern.numberOfCaptureGroups
        var parts: [String] = []
        for index in 1...count {
            let was = group(index, of: value, in: old), said = group(index, of: replacement, in: new)
            if index == count, kind.hasUnit {
                if said.isEmpty, !was.isEmpty {
                    guard isAdjacent, endsClause else { return nil }
                } else if !was.isEmpty, was.trimmingCharacters(in: .whitespaces).lowercased() != said.trimmingCharacters(in: .whitespaces).lowercased() {
                    return nil
                }
                // On its own, a number before more words can count something:
                // "at 3, no wait, 4 people".
                if was.isEmpty, !endsClause { return nil }
                // Another number than the one that was counted.
                if was.isEmpty, !said.isEmpty, !isAdjacent { return nil }
            }
            guard !losesWeek(was, said) else { return nil }
            parts.append(said.isEmpty ? was : said)
        }
        return old.substring(to: value.range.location) + parts.joined() + old.substring(from: NSMaxRange(value.range)) + rest
    }

    /// "Next Wednesday, no, Thursday" doesn't say in which week.
    private static func losesWeek(_ was: String, _ said: String) -> Bool {
        let was = was.lowercased(), said = said.lowercased()
        let named = #"^(?:下|这|本|上|next |this |last )"#
        return was.range(of: named, options: .regularExpression) != nil
            && said.range(of: #"^(?:周|星期|礼拜|[a-z]+day$)"#, options: .regularExpression) != nil
            && !["today", "yesterday"].contains(said)
    }

    // MARK: - Starting over

    private static let restart = regex(
        #"(?i)(?:^|[，,。.！!？?；;\s])\s*(?:(?:算了|不对|哦不)[，,\s]*我?重新?说(?:一遍|一下|一次)?|我重新?说(?:一遍|一下|一次)?)[，,。.：:\s]+(?=\S)"#
            + #"|(?:^|[,.;!?])\s*(?:scratch that|strike that|let me start over|let me rephrase(?: that)?)\s*[,.:;]\s*(?=\S)"#
    )

    /// Drops the sentence that was given up for a new one.
    private static func removingRestarts(in text: String) -> String {
        var text = text
        while let match = restart.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
            let string = text as NSString
            var before = string.substring(to: match.range.location)
            while let last = before.last, last.isWhitespace || "，,。.！!？?；;".contains(last) { before.removeLast() }
            let kept = (before as NSString).substring(to: sentenceStart(in: before))
            text = kept + string.substring(from: NSMaxRange(match.range))
        }
        return text
    }

    private static let sentenceBreak = regex(#"[。！？!?\n]\s*|\.\s+"#)

    private static func sentenceStart(in text: String) -> Int {
        let length = (text as NSString).length
        return sentenceBreak.matches(in: text, range: NSRange(location: 0, length: length)).last.map { NSMaxRange($0.range) } ?? 0
    }

    // MARK: - Punctuation

    private static let fullWidth: [String: String] = [",": "，", "?": "？", "!": "！", ";": "；", ":": "：", ".": "。"]
    private static let halfWidthMark = regex(#"(?<=\p{Han})\s*(?:([,?!;:])|(\.)(?=\s|$|\p{Han}))\s*|(,)\s*(?=\p{Han})"#)

    private static func normalizingPunctuation(_ text: String) -> String {
        var result = replace(halfWidthMark, in: text) { groups, _ in
            fullWidth[groups[1] + groups[2] + groups[3]] ?? groups[0]
        }
        for (pattern, replacement) in [("，{2,}", "，"), ("，(?=[。！？；])", ""), (#"^[，,、。\s]+"#, "")] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }

    private static let chineseQuestion = regex(#"(?:吗|(?:什么|怎么|为什么|哪|谁|几|多少|是不是|能不能|要不要|有没有|可不可以).*呢)$"#)
    /// Perhaps a question, perhaps not: better no mark than the wrong one.
    private static let maybeQuestion = regex(
        #"(?i)^(?:(?!.*(?:知道|不管|无论|清楚|告诉)).*(?:什么|怎么|哪|谁|几(?!乎)|多少|是不是|能不能|要不要|有没有|可不可以|呢$)"#
            + #"|(?:what|when|where|why|how|who|which)\b(?!\s+(?:i|you|we|they|he|she|it)\b))"#
    )
    private static let englishQuestion = regex(
        #"(?i)^(?:(?:what|when|where|why|how|who|which)(?:['’]s|\s+(?:is|are|was|were|do|does|did|can|could|will|would|should|have|has))\b(?!.*\b(?:is|was)\b.*\b(?:is|was)\b)"#
            + #"|(?:is|are|was|were|do|does|did|can|could|will|would|should|have|has)\s+(?:i|you|we|they|he|she|it|this|that|there)\b)"#
    )

    private static let address = regex(#"[!-~]*[/@.\\_][!-~]*$"#)

    private static func endingSentence(_ text: String, capitalizes: Bool) -> String {
        var text = text
        while let last = text.last, last.isWhitespace || "，,、".contains(last) { text.removeLast() }
        guard let last = text.last, last.isLetter || last.isNumber else { return text }
        // An address, a path or a file name.
        guard !matches(address, text) else { return text }

        let sentence = (text as NSString).substring(from: sentenceStart(in: text))
        let han = sentence.unicodeScalars.filter(\.properties.isIdeographic).count
        let words = sentence.split { !$0.isASCII || !($0.isLetter || $0.isNumber || $0 == "'") }.count
        let isUnclear = matches(maybeQuestion, sentence)
        if han > 0, han >= words {
            // A word or two is more often an entry in a form than a sentence.
            guard han + words >= 4 else { return text }
            return text + (matches(chineseQuestion, sentence) ? "？" : isUnclear ? "" : "。")
        }
        guard words >= 3, sentence.contains(where: \.isLetter) else { return text }
        let kept = (text as NSString).substring(to: sentenceStart(in: text))
        return kept + (capitalizes || !kept.isEmpty ? capitalized(sentence) : sentence) + (matches(englishQuestion, sentence) ? "?" : isUnclear ? "" : ".")
    }

    /// Not names like iPhone.
    private static func capitalized(_ text: String) -> String {
        guard let first = text.first, first.isASCII, first.isLowercase,
              !text.prefix(while: { !$0.isWhitespace }).contains(where: \.isUppercase)
        else { return text }
        return first.uppercased() + text.dropFirst()
    }

    // MARK: - Patterns

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    private static func group(_ index: Int, of match: NSTextCheckingResult, in string: NSString) -> String {
        guard index < match.numberOfRanges else { return "" }
        let range = match.range(at: index)
        return range.location == NSNotFound ? "" : string.substring(with: range)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with replacement: ([String], _ isStart: Bool) -> String) -> String {
        let string = text as NSString
        var result = "", end = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            result += string.substring(with: NSRange(location: end, length: match.range.location - end))
            result += replacement((0..<match.numberOfRanges).map { group($0, of: match, in: string) }, match.range.location == 0)
            end = NSMaxRange(match.range)
        }
        return result + string.substring(from: end)
    }
}
