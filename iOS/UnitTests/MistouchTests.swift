import CoreGraphics
import XCTest

/// How often what was meant comes first after a slip, with nothing but the
/// phone: every case ever reported, and slips made up from a fixed seed. The
/// numbers are printed, and must not fall below what is written here.
@MainActor
final class MistouchTests: XCTestCase {
    final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var text = ""
        var textBefore: String { text }
        func insert(_ text: String) { self.text += text }
        func deleteBackward() { _ = text.popLast() }
        func returnKey() { text += "\n" }
        func moveCursor(by offset: Int) {}
    }

    struct Touch { let letter: Character, point: CGPoint }

    struct Case {
        let touches: [Touch]
        /// More than one where the letters can't tell.
        let meant: Set<String>
        var before = ""
        var letters: String { String(touches.map(\.letter)) }
    }

    enum Slip: String, CaseIterable { case none, neighbour, twoNeighbours, swapped, missing, extra }

    struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ limit: Int) -> Int { Int(next() >> 33) % limit }
        mutating func unit() -> Double { (Double(next() >> 11) + 0.5) / 9_007_199_254_740_992 }
        mutating func gauss() -> Double { (-2 * log(unit())).squareRoot() * cos(2 * .pi * unit()) }
    }

    nonisolated static let layout = KeyLayout(width: 393, rows: .letters, bottom: .keys(face: .numbers, emojiSlot: .emoji, globe: false))

    static func middle(_ letter: Character) -> CGPoint {
        let face = layout.keys.first { $0.key == .character(String(letter).lowercased()) }!.face
        return CGPoint(x: face.midX, y: face.midY)
    }

    /// In the middle of each key, or as far toward another as a finger that
    /// only just missed it.
    static func centred(_ letters: String, toward others: [Int: Character] = [:]) -> [Touch] {
        letters.enumerated().map { index, letter in
            var point = middle(letter)
            if let other = others[index].map(middle) { point = CGPoint(x: point.x * 0.6 + other.x * 0.4, y: point.y * 0.6 + other.y * 0.4) }
            return Touch(letter: letter, point: point)
        }
    }

    /// Where a finger aimed at `letter` lands. `misses` says whether it has to
    /// hit another letter instead.
    static func aim(_ letter: Character, misses: Bool, drift: CGPoint = .zero, _ random: inout Random) -> Touch {
        let aim = middle(letter), pitch = layout.keys.first { $0.key == .character("g") }!.face.width + KeyLayout.gap
        while true {
            let point = CGPoint(x: aim.x + (drift.x + CGFloat(random.gauss() * 0.42)) * pitch, y: aim.y + (drift.y + CGFloat(random.gauss() * 0.42)) * pitch)
            guard case .character(let text)? = layout.key(at: point)?.key, let hit = text.first, hit.isLetter, (hit != letter) == misses else { continue }
            return Touch(letter: hit, point: point)
        }
    }

    static func make(_ text: String, _ letters: String, _ slip: Slip, drift: CGPoint = .zero, _ random: inout Random) -> Case {
        var letters = Array(letters)
        var wrong: Set<Int> = []
        switch slip {
        case .none: break
        case .neighbour: wrong = [random.below(letters.count)]
        case .twoNeighbours: while wrong.count < 2 { wrong.insert(random.below(letters.count)) }
        case .swapped:
            let places = letters.indices.dropLast().filter { letters[$0] != letters[$0 + 1] }
            let place = places[random.below(places.count)]
            letters.swapAt(place, place + 1)
        case .missing: letters.remove(at: 1 + random.below(letters.count - 1))
        case .extra:
            // The key hit twice, or the one beside it brushed as well.
            let place = random.below(letters.count)
            letters.insert(random.below(2) == 0 ? letters[place] : aim(letters[place], misses: true, &random).letter, at: place + 1)
        }
        return Case(touches: letters.enumerated().map { aim($0.element, misses: wrong.contains($0.offset), drift: drift, &random) }, meant: [text])
    }

    static func generate(_ items: [(text: String, letters: String)], _ slip: Slip, seed: UInt64, before: String = "", drift: CGPoint = .zero) -> [Case] {
        var random = Random(state: seed &+ UInt64(Slip.allCases.firstIndex(of: slip)!) &* 1_000_003)
        return items.map {
            var item = make($0.text, $0.letters, slip, drift: drift, &random)
            item.before = before
            return item
        }
    }

    // MARK: - Typing them

    private func makeModel(_ language: InputLanguage, _ target: Field, scorer: @escaping () async -> CandidateScoring?, isWord: ((String) -> Bool)?) throws -> (TypingModel, () -> Int) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MistouchTests"))
        defaults.removePersistentDomain(forName: "MistouchTests")
        let memory = TypingMemory(defaults: defaults)
        memory.language = language
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory)
        model.appeared(enabled: true, usedBefore: false)
        var answers = 0
        let local = LocalRanker(context: { target.text }, limit: .seconds(5), load: scorer)
        local.onAnswer = { _ in answers += 1 }
        model.assist(ranker: nil, suggester: nil, local: local, isWord: isWord)
        return (model, { answers })
    }

    /// The first candidate for each case, as space would take it.
    func firsts(_ cases: [Case], _ language: InputLanguage = .chinese, scorer: @escaping () async -> CandidateScoring? = { await CandidateModel.load() }, isWord: ((String) -> Bool)? = nil, bias: TouchBias = TouchBias()) async throws -> [String] {
        let target = Field()
        let (model, answers) = try makeModel(language, target, scorer: scorer, isWord: isWord)
        var result: [String] = []
        for item in cases {
            target.text = item.before
            model.fieldChanged()
            for touch in item.touches {
                let key = Key.character(String(touch.letter).lowercased())
                if touch.letter.isUppercase, model.shift == .off { model.tap(.shift) }
                model.tap(key, slips: Self.layout.slips(from: key, at: touch.point, bias: bias))
            }
            let seen = answers()
            if language == .chinese {
                // An answer comes within a few milliseconds, if there is a question.
                for _ in 0..<60 where answers() == seen { try await Task.sleep(for: .milliseconds(5)) }
                try await Task.sleep(for: .milliseconds(1))
            }
            result.append(model.candidates.first?.text ?? String(target.text.dropFirst(item.before.count)))
            model.discardComposition()
        }
        return result
    }

    static func right(_ cases: [Case], _ firsts: [String]) -> Int { zip(cases, firsts).filter { $0.meant.contains($1) }.count }

    // MARK: - What was meant

    /// Everyday sentences, none of which any number in the correction was
    /// chosen by.
    static let sentences: [(text: String, letters: String)] = [
        ("你吃饭了吗", "nichifanlema"), ("我现在有点忙", "woxianzaiyoudianmang"), ("明天要不要一起吃饭", "mingtianyaobuyaoyiqichifan"),
        ("他昨天没来上班", "tazuotianmeilaishangban"), ("你到家了告诉我", "nidaojialegaosuwo"), ("这件衣服多少钱", "zhejianyifuduoshaoqian"),
        ("我已经到楼下了", "woyijingdaolouxiale"), ("晚上想吃什么", "wanshangxiangchishenme"), ("公司附近有地铁吗", "gongsifujinyouditiema"),
        ("下周我要出差", "xiazhouwoyaochuchai"), ("帮我拿一下快递", "bangwonayixiakuaidi"), ("这个周末去爬山吧", "zhegezhoumoqupashanba"),
        ("你看到我的消息了吗", "nikandaowodexiaoxilema"), ("孩子今天有点发烧", "haizijintianyoudianfashao"), ("老师说明天考试", "laoshishuomingtiankaoshi"),
        ("我们换个地方见面", "womenhuangedifangjianmian"), ("房间里太热了", "fangjianlitairele"), ("记得把门关好", "jidebamenguanhao"),
        ("这道题我不会做", "zhedaotiwobuhuizuo"), ("医生让我多喝水", "yishengrangwoduoheshui"), ("火车票买好了吗", "huochepiaomaihaolema"),
        ("今天的工作完成了", "jintiandegongzuowanchengle"), ("你觉得哪个更好", "nijuedenagegenghao"), ("我刚下飞机", "wogangxiafeiji"),
        ("中午一起喝咖啡", "zhongwuyiqihekafei"), ("他的电话打不通", "tadedianhuadabutong"), ("这部电影很好看", "zhebudianyinghenhaokan"),
        ("我想换个手机", "woxianghuangeshouji"), ("请问洗手间在哪里", "qingwenxishoujianzainali"), ("冰箱里还有牛奶", "bingxianglihaiyouniunai"),
        ("我忘记带钱包了", "wowangjidaiqianbaole"), ("你先休息一会儿", "nixianxiuxiyihuier"), ("他们已经出发了", "tamenyijingchufale"),
        ("这次考试很难", "zhecikaoshihennan"), ("我把照片发给你", "wobazhaopianfageini"), ("超市几点关门", "chaoshijidianguanmen"),
        ("最近天气变冷了", "zuijintianqibianlengle"), ("你什么时候回来", "nishenmeshihouhuilai"), ("我听不清你说什么", "wotingbuqingnishuoshenme"),
        ("大家都在等你", "dajiadouzaidengni"),
    ]

    /// Likewise.
    static let words = """
    about again always another answer because before between bring business change coffee company could decide different dinner during early enough
    every family finish friend happy important interesting kitchen language later letter listen little maybe meeting minute morning mother night nothing
    people person phone picture place please probably problem question really remember school should something sorry station summer thank their think
    thought through together tomorrow travel under water weather weekend window without wonder would write yesterday
    """.split(whereSeparator: \.isWhitespace).map { (text: String($0), letters: String($0)) }

    /// Told from slips by their meaning alone, if at all.
    static let distractors: Set<String> = [
        "abut", "agin", "bing", "brig", "coffer", "could", "cold", "darling", "diner", "early", "earl", "ever", "very", "finch", "fiend", "fried", "hippy", "harpy",
        "latter", "litter", "liter", "lite", "listed", "might", "nigh", "right", "smother", "moth", "other", "person", "parson", "phone", "phony", "prone", "lace", "plate",
        "plane", "pleas", "really", "rally", "scowl", "sorry", "soy", "simmer", "summed", "tank", "thane", "there", "thin", "thing", "thick", "though", "tough", "trough",
        "travels", "wander", "wader", "waiter", "later", "whether", "wether", "widow", "winder", "wold", "wound", "white", "wrote", "writ", "writer", "winter",
    ]

    // MARK: - The benchmark

    /// Everything reported or tried before. What was meant holds names and
    /// English that the phone can't know, so not all of them can come first.
    static let reported: [Case] = {
        var meant: [String: Set<String>] = [:]
        for item in TypingTests.acceptance { meant[item.letters, default: []].insert(item.meant) }
        var seen: Set<String> = []
        return TypingTests.acceptance.filter { seen.insert($0.letters).inserted }.map {
            Case(touches: centred($0.letters), meant: meant[$0.letters]!, before: $0.before)
        } + [
            Case(touches: centred("nihso", toward: [3: "a"]), meant: ["你好"]),
            Case(touches: centred("doudakaike", toward: [8: "l"]), meant: ["都打开了"]),
            Case(touches: centred("nihsomingtian", toward: [3: "a"]), meant: ["你好明天"]),
        ]
    }()

    static let reportedEnglish: [Case] = TypingTests.englishSlips.map { Case(touches: centred($0.typed), meant: [$0.meant], before: $0.before) } + [
        Case(touches: centred("bih", toward: [2: "g"]), meant: ["big"], before: "a "),
        Case(touches: centred("Goid", toward: [2: "o"]), meant: ["Good"], before: "so "),
        Case(touches: centred("Gokd", toward: [2: "o"]), meant: ["Good"], before: "so "),
        Case(touches: centred("dpnt", toward: [1: "o"]), meant: ["don't"], before: "so "),
        Case(touches: centred("xant", toward: [0: "c"]), meant: ["can't"], before: "so "),
    ]

    private static let noModel: () async -> CandidateScoring? = { HabitScorer(counts: { [] }) }
    private static let dictionary = distractors.union(words.map(\.text))

    /// Prints the rate, so a change that helps shows too.
    private func check(_ name: String, _ cases: [Case], atLeast least: Int, _ language: InputLanguage = .chinese, scorer: @escaping () async -> CandidateScoring? = { await CandidateModel.load() }, line: UInt = #line) async throws {
        let found = try await firsts(cases, language, scorer: scorer, isWord: language == .english ? Self.dictionary.contains : nil)
        let right = Self.right(cases, found)
        print("Mistouch \(name): \(right)/\(cases.count) first")
        XCTAssertGreaterThanOrEqual(right, least, name, line: line)
    }

    func testReportedCases() async throws {
        try await check("zh reported", Self.reported, atLeast: 20)
        try await check("zh reported, no model", Self.reported, atLeast: 19, scorer: Self.noModel)
        try await check("en reported", Self.reportedEnglish, atLeast: 20, .english)
    }

    func testMadeUpSlipsInSentences() async throws {
        let least: [Slip: (model: Int, none: Int)] = [
            // Cheaper missing letters in long input took one from each of
            // neighbour with the model (32) and two neighbours without (23).
            .none: (37, 36), .neighbour: (31, 31), .twoNeighbours: (30, 22), .swapped: (35, 34), .missing: (31, 26), .extra: (37, 34),
        ]
        for slip in Slip.allCases {
            let cases = Self.generate(Self.sentences, slip, seed: 11)
            try await check("zh \(slip)", cases, atLeast: least[slip]!.model)
            try await check("zh \(slip), no model", cases, atLeast: least[slip]!.none, scorer: Self.noModel)
        }
    }

    func testMadeUpSlipsInWords() async throws {
        let least: [Slip: Int] = [.none: 75, .neighbour: 74, .twoNeighbours: 60, .swapped: 75, .missing: 70, .extra: 75]
        for slip in Slip.allCases {
            try await check("en \(slip)", Self.generate(Self.words, slip, seed: 11, before: "so "), atLeast: least[slip]!, .english)
        }
    }

    // MARK: - One by one

    func testEachKindOfSlipIsUndone() async throws {
        let cases = [("womnejintianqugongyuan", "我们今天去公园"), ("womejintianqugongyuan", "我们今天去公园"), ("wommenjintianqugongyuan", "我们今天去公园"), ("xiexei", "谢谢"),
                     // The swapped letters belong to two syllables.
                     ("jitnianwanshang", "今天晚上")]
            .map { Case(touches: Self.centred($0.0), meant: [$0.1]) }
        let found = try await firsts(cases, scorer: Self.noModel)
        XCTAssertEqual(found, cases.map { $0.meant.first! })
    }

    /// A slip near the end may look like a sentence that goes on, or like
    /// shorthand. The engine can't tell, so the model has to be asked.
    func testTheModelIsAskedAboutDoubtfulEndings() {
        for (letters, meant) in [("zhendehenduibuq", "真的很对不起"), ("wotongyinidekanf", "我同意你的看法")] {
            let composition = PinyinComposition(decoder: AOSPPinyinDecoder.shared!, options: TypingOptions(correctsKeys: true))
            for touch in Self.centred(letters) {
                _ = composition.append(touch.letter, slips: Self.layout.slips(from: .character(String(touch.letter)), at: touch.point))
            }
            let question = composition.localQuestion(before: "")
            XCTAssertTrue(([question?.first] + (question?.others ?? [])).contains(meant), "\(letters): \(String(describing: question))")
            XCTAssertEqual(question?.costs.count, question.map { $0.others.count + 1 })
        }
    }

    func testWritingShorthandIsNoSlip() throws {
        for letters in ["women", "wom", "wmqcf", "baozj", "zhongg", "jintianw", "nihaom", "xian"] {
            let firsts = [true, false].map { corrects in
                let composition = PinyinComposition(decoder: AOSPPinyinDecoder.shared!, options: TypingOptions(correctsKeys: corrects))
                for touch in Self.centred(letters) {
                    _ = composition.append(touch.letter, slips: Self.layout.slips(from: .character(String(touch.letter)), at: touch.point))
                }
                return composition.candidates.first?.text
            }
            XCTAssertEqual(firsts[0], firsts[1], letters)
        }
    }

    func testTheLastLetterMayBeMissing() async throws {
        let cases = [("mingtia", "明天"), ("womenmingtianqugongyua", "我们明天去公园")]
            .map { Case(touches: Self.centred($0.0), meant: [$0.1]) }
        let found = try await firsts(cases, scorer: Self.noModel)
        XCTAssertEqual(found, cases.map { $0.meant.first! })
    }

    // MARK: - English among pinyin

    func testAnEnglishNameAmongPinyin() async throws {
        let cases = [("chatgptdeyijian", "ChatGPT的意见"), ("woyongchatgptxiexin", "我用ChatGPT写信"), ("wodeppt", "我的PPT"), ("xiazaiapp", "下载App")]
            .map { Case(touches: Self.centred($0.0), meant: [$0.1]) }
        let found = try await firsts(cases, scorer: Self.noModel)
        XCTAssertEqual(found, cases.map { $0.meant.first! })
    }

    func testSpaceWritesTheEnglishNameAndDeleteGoesBack() throws {
        let target = Field()
        let (model, _) = try makeModel(.chinese, target, scorer: Self.noModel, isWord: nil)
        func type(_ letters: String) {
            for touch in Self.centred(letters) {
                let key = Key.character(String(touch.letter))
                model.tap(key, slips: Self.layout.slips(from: key, at: touch.point))
            }
        }
        type("chatgptdeyijian")
        XCTAssertEqual(model.candidates.first?.text, "ChatGPT的意见")
        model.tap(.delete)
        model.tap(.delete)
        type("an")
        model.tap(.space)
        XCTAssertEqual(target.text, "ChatGPT的意见")
        XCTAssertFalse(model.isComposing)
    }

    func testPinyinIsNotTakenForEnglish() async throws {
        let cases = [("womendemo", "我们的"), ("shijian", "时间"), ("xianzai", "现在"), ("dianying", "电影")]
            .map { Case(touches: Self.centred($0.0), meant: [$0.1]) }
        let found = try await firsts(cases, scorer: Self.noModel)
        for (item, first) in zip(cases, found) {
            XCTAssertTrue(first.hasPrefix(item.meant.first!), "\(item.letters): \(first)")
            XCTAssertFalse(first.contains(where: \.isASCII), "\(item.letters): \(first)")
        }
    }

    func testPickingPartOfAMendedSentenceAndGoingBack() throws {
        let target = Field()
        let (model, _) = try makeModel(.chinese, target, scorer: Self.noModel, isWord: nil)
        for touch in Self.centred("womnejintianqugongyuan") {
            let key = Key.character(String(touch.letter))
            model.tap(key, slips: Self.layout.slips(from: key, at: touch.point))
        }
        XCTAssertEqual(model.candidates.first?.text, "我们今天去公园")
        model.choose(try XCTUnwrap(model.candidates.first { $0.text == "我们" }))
        XCTAssertEqual(model.candidates.first?.text, "今天去公园")
        model.tap(.delete)
        XCTAssertEqual(model.reading.filter { $0 != " " }, "womnejintianqugongyuan", "the letters as they were typed")
        XCTAssertEqual(model.candidates.first?.text, "我们今天去公园")
        model.tap(.space)
        XCTAssertEqual(target.text, "我们今天去公园")
    }

    func testEnglishIsMendedWithoutATextModel() async throws {
        let cases = [("so ", "teh", "the"), ("so ", "becuase", "because"), ("so ", "tomorow", "tomorrow"), ("so ", "reallly", "really"), ("", "teh", "The")]
            .map { Case(touches: Self.centred($0.1), meant: [$0.2], before: $0.0) }
        let found = try await firsts(cases, .english, scorer: Self.noModel, isWord: Self.dictionary.contains)
        XCTAssertEqual(found, cases.map { $0.meant.first! })
    }

    /// Typed as they are often misspelled, not only hit wrong, also right
    /// after Chinese.
    static let misspelled: [(typed: String, meant: String)] = """
    teh the, recieve receive, adress address, taht that, wich which, thier their, freind friend, wierd weird, untill until, seperate separate,
    definately definitely, occured occurred, tommorow tomorrow, begining beginning, beleive believe, enviroment environment, goverment government,
    accomodate accommodate, embarass embarrass, neccessary necessary, reccomend recommend, dissapoint disappoint, grammer grammar, calender calendar,
    collegue colleague, relevent relevant, shedule schedule, suprise surprise, wether whether, alot a lot
    """.split(separator: ",").map { pair in
        let parts = pair.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        return (String(parts[0]), parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func testCommonMisspellingsAreMendedWhateverTheDictionarySays() async throws {
        for (name, isWord) in [("strict", Self.dictionary.contains), ("takes anything", { _ in true })] as [(String, (String) -> Bool)] {
            for before in ["so ", "我明天", "他说："] {
                let cases = Self.misspelled.map { Case(touches: Self.centred($0.typed), meant: [$0.meant], before: before) }
                let found = try await firsts(cases, .english, scorer: Self.noModel, isWord: isWord)
                print("Mistouch misspelled after \(before), dictionary \(name): \(Self.right(cases, found))/\(cases.count) first")
                XCTAssertEqual(found, Self.misspelled.map(\.meant))
            }
        }
        XCTAssertEqual(Misspellings.table.keys.filter(CommonWords.isKnown), [])
    }

    /// Found by rule, without being listed.
    func testAnotherVowelOrTheWrongLetterDoubledIsMended() async throws {
        let cases = [("persistant", "persistent"), ("dissapearance", "disappearance"), ("confidant", "confidant")]
        for (typed, meant) in cases {
            XCTAssertNil(Misspellings.right(for: typed))
            let found = try await firsts([Case(touches: Self.centred(typed), meant: [meant], before: "so ")], .english, scorer: Self.noModel, isWord: Set(cases.map(\.1)).contains)
            XCTAssertEqual(found, [meant])
        }
    }

    /// One that isn't on the phone finds nothing wrong with anything.
    func testADictionaryThatIsNotThereIsNotAsked() {
        func dictionary(on phone: Set<String>) -> EnglishDictionary {
            EnglishDictionary(["en_US", "en_GB"], others: { ["de_DE", "en_AU"] }) { word, language in
                phone.contains(language) && !["receive", "address"].contains(word)
            }
        }
        for (phone, usable) in [(["en_US"], ["en_US"]), (["en_US", "en_GB"], ["en_US", "en_GB"]), (["en_AU", "de_DE"], ["en_AU"])] as [(Set<String>, [String])] {
            let dictionary = dictionary(on: phone)
            XCTAssertEqual(dictionary.usable, usable)
            XCTAssertTrue(dictionary.isWord("address"))
            XCTAssertFalse(dictionary.isWord("adress"))
        }
        XCTAssertEqual(dictionary(on: []).usable, [])
        XCTAssertTrue(dictionary(on: []).isWord("Kvein"), "nothing can be told, so nothing is changed")
    }

    func testNamesAndWordsAreLeftAsTyped() async throws {
        let isWord: (String) -> Bool = { ["Tony", "tone", "phone", "network", "form", "from"].contains($0) }
        for letters in ["tony", "iphone", "newyork", "form", "lol", "Kvein"] {
            let found = try await firsts([Case(touches: Self.centred(letters), meant: [], before: "so ")], .english, scorer: Self.noModel, isWord: isWord)
            XCTAssertEqual(found, [letters])
        }
    }

    // MARK: - Where the finger lands

    func testTheOffsetOfAFingerIsLearned() {
        var random = Random(state: 7), bias = TouchBias()
        XCTAssertEqual(bias.offset, .zero)
        let pitch = Self.layout.keys.first { $0.key == .character("g") }!.face.width + KeyLayout.gap
        for index in 0..<300 {
            let aim = Self.middle(Array("etaoinshrdlu")[index % 12])
            let point = CGPoint(x: aim.x + CGFloat(0.15 + random.gauss() * 0.25) * pitch, y: aim.y + CGFloat(0.2 + random.gauss() * 0.25) * pitch)
            if let key = Self.layout.key(at: point)?.key, let offset = Self.layout.offset(from: key, at: point) { bias.add(offset) }
        }
        XCTAssertGreaterThan(bias.offset.x, 0.05)
        XCTAssertGreaterThan(bias.offset.y, 0.1)

        // Low on the g: with a finger that always lands low, v is less likely.
        let point = CGPoint(x: Self.middle("g").x, y: Self.middle("g").y + 0.3 * pitch)
        func cost(_ bias: TouchBias) -> Double { Self.layout.slips(from: .character("g"), at: point, bias: bias).first { $0.letter == "v" }!.cost }
        XCTAssertGreaterThan(cost(bias), cost(TouchBias()))
    }

    func testTheOffsetIsKeptAndABadOneIsNot() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MistouchTests"))
        defaults.removePersistentDomain(forName: "MistouchTests")
        let memory = TypingMemory(defaults: defaults)
        XCTAssertEqual(memory.touchBias, TouchBias())
        var bias = TouchBias()
        for _ in 0..<50 { bias.add(CGPoint(x: 0.1, y: 0.2)) }
        memory.touchBias = bias
        XCTAssertEqual(memory.touchBias.values, bias.values)
        for values in [[1.0], [.nan, 0, 5], [4, 0, 5], [0, 0, -1]] { XCTAssertEqual(TouchBias(values: values), TouchBias()) }
    }
}
