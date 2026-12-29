import XCTest

/// Chinese and English typed in one go, as a whole rather than case by case:
/// every known name in every place of a sentence, and ordinary pinyin at every
/// letter. With nothing but the phone. The numbers are printed, and must not
/// fall below what is written here.
@MainActor
final class MixedInputTests: XCTestCase {
    struct Place {
        let before: (letters: String, text: String)
        let after: (letters: String, text: String)
        /// How many of the names must come first here.
        let least: Int

        func letters(_ name: String) -> String { before.letters + name.lowercased() + after.letters }
        func text(_ name: String) -> String { before.text + name + after.text }
        var label: String { text("…") }
    }

    /// Most of the rest can be read as pinyin or initials (gemini, demo, API).
    static let places = [
        Place(before: ("", ""), after: ("", ""), least: 58),
        Place(before: ("woyong", "我用"), after: ("", ""), least: 62),
        Place(before: ("dakai", "打开"), after: ("", ""), least: 62),
        Place(before: ("wode", "我的"), after: ("", ""), least: 60),
        Place(before: ("", ""), after: ("deyijian", "的意见"), least: 70),
        Place(before: ("", ""), after: ("zenmeyong", "怎么用"), least: 70),
        Place(before: ("", ""), after: ("henhao", "很好"), least: 69),
        Place(before: ("woyong", "我用"), after: ("xiexin", "写信"), least: 70),
    ]

    private func candidates(_ letters: String, own: [String] = [], at ends: ((Int, [String]) -> Void)? = nil) -> [String] {
        let options = TypingOptions(correctsKeys: true, names: EnglishNames(own: own))
        let composition = PinyinComposition(decoder: AOSPPinyinDecoder.shared!, options: options)
        for (index, touch) in MistouchTests.centred(letters).enumerated() {
            _ = composition.append(touch.letter, slips: MistouchTests.layout.slips(from: .character(String(touch.letter)), at: touch.point))
            ends?(index + 1, composition.candidates.prefix(5).map(\.text))
        }
        return composition.candidates.prefix(5).map(\.text)
    }

    func testEveryNameInEveryPlace() {
        let names = EnglishNames.names.values.sorted()
        for place in Self.places {
            let missed = names.filter { candidates(place.letters($0)).first != place.text($0) }
            let right = names.count - missed.count
            print("Mixed \(place.label): \(right)/\(names.count) first, not \(missed.joined(separator: " "))")
            XCTAssertGreaterThanOrEqual(right, place.least, "\(place.label), not \(missed)")
        }
    }

    /// The name stays while the last syllable is only begun.
    func testANameStaysWhileTheSentenceGoesOn() {
        let names = EnglishNames.names.values.sorted()
        let missed = names.filter { candidates($0.lowercased() + "deyij").first?.hasPrefix($0 + "的") != true }
        print("Mixed unfinished: \(names.count - missed.count)/\(names.count) first, not \(missed.joined(separator: " "))")
        XCTAssertGreaterThanOrEqual(names.count - missed.count, 65, "\(missed)")
    }

    /// While a sentence is typed, half a syllable must not turn into English.
    func testOrdinaryPinyinShowsNoEnglishAtAnyLetter() {
        for (text, letters) in MistouchTests.sentences {
            _ = candidates(letters) { end, found in
                let typed = String(letters.prefix(end))
                let english = found.first { $0 != typed && $0.contains { $0.isASCII && $0.isLetter } }
                XCTAssertNil(english, "\(text) at \(typed)")
            }
        }
    }

    /// Names with a slip beside or in them, or whose letters are pinyin too
    /// (o pen ai), in several places. The time is all there is without a text
    /// model; one adds its own round trip on top.
    func testNamesAmongSlipsComeFirstWithoutATextModel() {
        let cases = [
            ("weishebmeopenaiyanchigao", "为什么OpenAI延迟高"), ("weishenmeopenaiyanchigao", "为什么OpenAI延迟高"),
            ("weishebmechatgptyanchigao", "为什么ChatGPT延迟高"), ("weishebmechatgpryanchigao", "为什么ChatGPT延迟高"),
            ("openaiyanchigao", "OpenAI延迟高"), ("yongopenaixiedaima", "用OpenAI写代码"), ("woyonggeminixiexin", "我用Gemini写信"),
            ("okle", "OK了"),
        ]
        var times: [Duration] = [], first = 0
        for (letters, text) in cases {
            var last = ContinuousClock.now
            let found = candidates(letters) { _, _ in
                times.append(last.duration(to: .now))
                last = .now
            }
            XCTAssertEqual(found.first, text, letters)
            if found.first == text { first += 1 }
        }
        times.sort()
        print("Local only, no text model: \(first)/\(cases.count) first; per key p50 \(times[times.count / 2]) p95 \(times[times.count * 95 / 100]) max \(times.last!)")
    }

    /// The syllables shown are those around the name, not o pen ai.
    func testTheReadingKeepsANameWhole() {
        for letters in ["weishebmeopenaiyanchigao", "weishenmeopenaiyanchigao"] {
            let composition = PinyinComposition(decoder: AOSPPinyinDecoder.shared!, options: TypingOptions(correctsKeys: true))
            for touch in MistouchTests.centred(letters) {
                _ = composition.append(touch.letter, slips: MistouchTests.layout.slips(from: .character(String(touch.letter)), at: touch.point))
            }
            for reading in [composition.reading, composition.correctedReading] {
                XCTAssertTrue(reading.contains(" openai "), reading)
                XCTAssertFalse(reading.contains("o pen ai"), reading)
            }
        }
    }

    func testCommonWordsAreReadAmongPinyin() {
        for (letters, text) in [
            ("zenmefixde", "怎么fix的"), ("zenmefix", "怎么fix"), ("fixyixia", "fix一下"), ("bangwocheckyixia", "帮我check一下"),
            ("zenmedebugde", "怎么debug的"), ("zenmecancelde", "怎么cancel的"), ("zenmesettingde", "怎么setting的"),
        ] {
            XCTAssertEqual(candidates(letters).first, text, letters)
        }
    }

    func testAMisspelledCommonWordIsReadAmongPinyin() {
        for (letters, text) in [("wohuirecieve", "我会receive"), ("zenmeseperate", "怎么separate"), ("womendegoverment", "我们的government")] {
            XCTAssertEqual(candidates(letters).first, text, letters)
        }
    }

    /// One letter from fix, and fix with a letter of pinyin behind it.
    func testPinyinLikeACommonWordStaysChinese() {
        for (letters, text) in [("zenmefuxide", "怎么复习的"), ("woyaofuxi", "我要复习"), ("woyaofixi", "我要复习")] {
            XCTAssertEqual(candidates(letters).first, text, letters)
        }
    }

    func testOnlyHotwordsThatCanBeTypedAreUsed() {
        let words = ["BCD Tofu House", "豆腐", "me@example.com", "GPT-5", "ab", "Type-C", "555 0100", String(repeating: "a", count: 25), ""]
        XCTAssertEqual(EnglishHotword.usable(words), ["BCD Tofu House", "Type-C"])
        XCTAssertEqual(EnglishHotword.letters(of: " BCD Tofu House "), "bcdtofuhouse")
    }

    func testTheUsersOwnNamesAreReadToo() {
        XCTAssertEqual(candidates("woxiangqubcdtofuhouse", own: ["BCD Tofu House", "豆腐"]).first, "我想去BCD Tofu House")
        XCTAssertNotEqual(candidates("woxiangqubcdtofuhouse").first, "我想去BCD Tofu House")
    }

    /// xia chong is spelled in full, so 现充 and 小虫, which need a letter put
    /// in, never take its place, whatever a model on the phone thinks.
    func testSyllablesSpelledInFullStayFirstAtEveryLetter() {
        let letters = "xiachongbukeyibing"
        let found = candidates(letters) { end, found in
            guard end >= "xiachong".count else { return }
            XCTAssertTrue(found.first?.hasPrefix("下冲") == true || found.first == "夏虫不可语冰" || end < "xiachongbu".count, "\(found) at \(letters.prefix(end))")
            for wrong in ["现充", "小虫"] { XCTAssertFalse(found.first?.hasPrefix(wrong) == true, "\(letters.prefix(end))") }
        }
        XCTAssertEqual(found.first, "夏虫不可语冰")
    }

    /// Idioms are words of the dictionary, so a key beside the right one is
    /// undone in them as in any other word, even where every syllable is one.
    func testIdiomsComeFirstDespiteAKeyBesideTheRightOne() {
        for (letters, text) in [
            ("xiachongbukeyubing", "夏虫不可语冰"), ("xiachongbukeyibing", "夏虫不可语冰"), ("xiachongbujeyubing", "夏虫不可语冰"),
            ("jinshuiloutaixiandeyue", "近水楼台先得月"), ("wushibuxiaobaibu", "五十步笑百步"), ("fanghuanyuweiran", "防患于未然"),
        ] {
            XCTAssertEqual(candidates(letters).first, text, letters)
        }
        for (letters, text) in [("jinshuiloutaixiandryue", "近水楼台先得月"), ("wushibuxiaobaiby", "五十步笑百步"), ("duiniutanqim", "对牛弹琴"), ("huashetianzy", "画蛇添足")] {
            XCTAssertEqual(candidates(letters).first, text, letters)
        }
    }
}
