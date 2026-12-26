import XCTest

/// Candidates put in order on this phone, and when the text model is left out.
@MainActor
final class LocalRankingTests: XCTestCase {
    private final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var textBefore = ""
        func insert(_ text: String) { textBefore += text }
        func deleteBackward() { _ = textBefore.popLast() }
        func returnKey() { textBefore += "\n" }
        func moveCursor(by offset: Int) {}
    }

    /// Finds one text likelier than all others, after a while.
    private struct Fake: CandidateScoring {
        var favourite = ""
        var by = 10.0
        var delay = Duration.zero
        var base = -3.0
        let lead = 0.5
        let wordLead: Double? = 2
        let floor = 0.0
        var engineWeight = 0.3
        let familiar = -5.0
        func prepare(before: String) async {}
        func scores(of texts: [String], after before: String) async -> [Double?] {
            if delay > .zero { try? await Task.sleep(for: delay) }
            return texts.map { $0 == favourite ? base : base - by }
        }
    }

    private let target = Field()
    private var clock = Date(timeIntervalSince1970: 0)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LocalRankingTests-\(UUID().uuidString)")
    private var asked = 0
    private var outcomes: [TypingAssistanceOutcome] = []
    private var times: [Duration] = []

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func makeModel(_ scorer: (any CandidateScoring)?, cloud: Bool = false, picks: PickHistory? = nil, blocked: BlockedWords? = nil) throws -> TypingModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LocalRankingTests"))
        defaults.removePersistentDomain(forName: "LocalRankingTests")
        let memory = TypingMemory(defaults: defaults)
        memory.language = .chinese
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory, now: { [unowned self] in clock })
        model.appeared(enabled: true, usedBefore: false, options: TypingOptions(correctsKeys: true))
        let ranker = CandidateRanker(
            context: { [target] in target.textBefore },
            timing: .init(pause: .milliseconds(150), fullPause: .milliseconds(150)),
            report: { [unowned self] in outcomes.append($0) }
        ) { [unowned self] _, _ in
            await MainActor.run { asked += 1 }
            return "{}"
        }
        // Slow test machines must not decide what is tested.
        let local = LocalRanker(context: { [target] in target.textBefore }, limit: .seconds(5)) { scorer }
        local.onAnswer = { [unowned self] in times.append($0) }
        model.assist(
            ranker: cloud ? ranker : nil,
            suggester: nil,
            picks: picks.map { PickLearner(history: $0) },
            control: blocked.map { LearningControl(blocked: $0, picks: picks, corrections: nil, phrases: nil) },
            local: local
        )
        return model
    }

    private func type(_ letters: String, _ model: TypingModel) {
        for letter in letters {
            clock += 1
            model.tap(.character(String(letter)))
        }
    }

    private func settle(_ milliseconds: Int = 120) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    private func first(_ model: TypingModel) -> String? { model.candidates.first?.text }

    private func loadModel() async throws -> CandidateModel {
        let model = await CandidateModel.load()
        return try XCTUnwrap(model, "The weights are missing")
    }

    // MARK: - The model

    /// Worked out by a separate implementation of the published format.
    func testScoresMatchTheReference() async throws {
        let model = try await loadModel()
        let alone = await model.scores(of: ["今天天气怎么样", "今天天气"], after: "")
        let after = await model.scores(of: ["很有意思", "很有意识"], after: "我昨天去看电影，")
        for (score, expected) in zip(alone + after, [-2.97320, -3.47673, -3.53768, -4.64745]) {
            XCTAssertEqual(try XCTUnwrap(score), expected, accuracy: 0.001)
        }
        let unknown = await model.scores(of: ["", "😀"], after: "")
        XCTAssertEqual(unknown, [nil, nil])
    }

    func testDamagedWeightsAreRefused() throws {
        let weights = try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(CandidateModel.file)))
        var hugeHeader = weights
        hugeHeader.replaceSubrange(0..<8, with: Data(repeating: 0xff, count: 8))
        var otherShape = weights
        let shape = try XCTUnwrap(otherShape.range(of: Data(#""shape":["#.utf8)))
        otherShape[shape.upperBound] = UInt8(ascii: "1")
        let broken = [Data(), weights.prefix(4), weights.prefix(5_000), weights.dropLast(1), hugeHeader, otherShape]
        for (index, data) in broken.enumerated() {
            let file = folder.appendingPathComponent("\(index)")
            try Data(data).write(to: file)
            XCTAssertNil(t4m_lm_open(file.path), "\(index)")
        }
        XCTAssertNil(t4m_lm_open(folder.appendingPathComponent("none").path))
    }

    // MARK: - What it changes

    func testTheTextBeforeDecides() async throws {
        let model = try makeModel(try await loadModel())
        for (before, letters, wanted) in [("请结合实际认真组织", "shishi", "实施"), ("不知道这家餐馆的推荐菜有", "naxie", "哪些")] {
            target.textBefore = ""
            type(letters, model)
            try await settle()
            XCTAssertNotEqual(first(model), wanted, "The dictionary decides without a context")
            model.tap(.enter)
            target.textBefore = before
            type(letters, model)
            try await settle()
            XCTAssertEqual(first(model), wanted)
            model.tap(.space)
            XCTAssertEqual(target.textBefore, before + wanted)
        }
    }

    func testOnlyAClearlyBetterTextReplacesTheFirst() {
        func winner(_ by: Double, isWord: Bool) -> String? {
            let question = LocalQuestion(before: "", first: "甲", others: ["乙", "丙"], isWord: isWord)
            return LocalRanker.winner(question, [-4, -4 + by, nil], Fake())
        }
        XCTAssertNil(winner(0.5, isWord: false))
        XCTAssertEqual(winner(0.6, isWord: false), "乙")
        XCTAssertNil(winner(1.9, isWord: true))
        XCTAssertEqual(winner(2.1, isWord: true), "乙")
        let unjudged = LocalQuestion(before: "", first: "甲", others: ["乙"], isWord: false)
        XCTAssertNil(LocalRanker.winner(unjudged, [nil, -1], Fake()))
        XCTAssertNil(LocalRanker.winner(unjudged, [], Fake()))
    }

    /// Readings of the same letters may differ in length, so a mean would
    /// favour the longer one.
    func testReadingsWithSlipsAreComparedAsAWhole() {
        func winner(slips: Double, engine: Double, by: Double) -> String? {
            let question = LocalQuestion(before: "", first: "甲乙", others: ["甲乙丙"], isWord: false,
                                         costs: [.init(slips: 0, engine: 0), .init(slips: slips, engine: engine)])
            return LocalRanker.winner(question, [-3.0, -3.0 + by], Fake())
        }
        XCTAssertNil(winner(slips: 0, engine: 0, by: 0.5), "-7.5 against -6")
        XCTAssertEqual(winner(slips: 0, engine: 0, by: 1.5), "甲乙丙", "-4.5")
        XCTAssertNil(winner(slips: 2, engine: 0, by: 1.5), "not worth the slip")
        XCTAssertEqual(winner(slips: 0, engine: 4, by: 1.5), "甲乙丙", "the engine counts for less")
        XCTAssertNil(winner(slips: 0, engine: 6, by: 1.5))
    }

    /// Without evidence the engine's own order stands.
    func testWithoutTheModelTheEngineCountsInFull() async {
        let question = LocalQuestion(before: "", first: "甲乙", others: ["丙丁"], isWord: false,
                                     costs: [.init(slips: 3, engine: 1), .init(slips: 0, engine: 5)])
        let scorer = HabitScorer(counts: { [] })
        let scores = await scorer.scores(of: ["甲乙", "丙丁"], after: "")
        XCTAssertNil(LocalRanker.winner(question, scores, scorer))
    }

    func testOwnPicksAndBlockedWordsAreKept() async throws {
        target.textBefore = "组织"
        let picks = PickHistory(file: folder.appendingPathComponent("picks"))
        var model = try makeModel(Fake(favourite: "实施"), picks: picks)
        type("shishi", model)
        try await settle()
        XCTAssertEqual(first(model), "实施")
        while !model.candidates.contains(where: { $0.text == "事实" }) { model.loadMoreCandidates() }
        model.choose(try XCTUnwrap(model.candidates.first { $0.text == "事实" }))
        clock += 1
        model.tap(.character("，"))
        target.textBefore = "组织"
        type("shishi", model)
        try await settle()
        XCTAssertEqual(first(model), "事实")
        model.tap(.enter)

        let blocked = BlockedWords(file: folder.appendingPathComponent("blocked"))
        XCTAssertTrue(blocked.block("实施"))
        target.textBefore = "组织"
        model = try makeModel(Fake(favourite: "实施"), blocked: blocked)
        type("shishi", model)
        try await settle()
        XCTAssertFalse(model.candidates.contains { $0.text == "实施" })
    }

    func testHabitsDecideWithoutTheModel() async throws {
        target.textBefore = "组织"
        func model(_ counts: [(text: String, count: Int)]) throws -> TypingModel {
            try makeModel(HabitScorer { counts })
        }
        let plain = try model([])
        type("duojiuhao", plain)
        try await settle()
        let usual = try XCTUnwrap(first(plain))
        XCTAssertEqual(usual, "多就好")
        plain.tap(.enter)
        target.textBefore = ""
        let once = try model([("要多久", 1)])
        type("duojiuhao", once)
        try await settle()
        XCTAssertEqual(first(once), usual, "Once is chance")
        once.tap(.enter)
        target.textBefore = ""
        let often = try model([("要多久", 9), ("多久好", 6)])
        type("duojiuhao", often)
        try await settle()
        XCTAssertEqual(first(often), "多久好")
    }

    // MARK: - Nothing jumps

    func testNothingMovesUnderAFingerOrTooLate() async throws {
        target.textBefore = "组织"
        var model = try makeModel(Fake(favourite: "实施", delay: .milliseconds(60)))
        type("shishi", model)
        let usual = first(model)
        model.touched(.candidates, isDown: true)
        try await settle(200)
        XCTAssertEqual(first(model), usual)
        model.touched(.candidates, isDown: false)
        XCTAssertEqual(first(model), "实施", "Once the finger is gone")
        model.tap(.enter)

        target.textBefore = "组织"
        model = try makeModel(nil)
        let late = LocalRanker(context: { "组织" }, limit: .milliseconds(20)) { Fake(favourite: "实施", delay: .milliseconds(60)) }
        model.assist(ranker: nil, suggester: nil, local: late)
        type("shishi", model)
        try await settle(200)
        XCTAssertEqual(first(model), usual)
    }

    /// For each letter the first word may change once, right behind the key,
    /// and then stays.
    func testTheFirstWordChangesOnceForEachLetter() async throws {
        let model = try makeModel(try await loadModel())
        target.textBefore = "你家装修"
        for letter in "haiyaoduojiuhao" {
            type(String(letter), model)
            var seen = [first(model)]
            for _ in 0..<25 {
                try await Task.sleep(for: .milliseconds(5))
                if first(model) != seen.last { seen.append(first(model)) }
            }
            XCTAssertLessThanOrEqual(seen.count, 2, "\(letter): \(seen)")
        }
    }

    // MARK: - When the text model is asked

    func testTheTextModelIsAskedOnlyWhereItHelps() async throws {
        let scorer = try await loadModel()
        for (letters, count) in [
            ("shijian", 0), ("wozailushang", 0),
            // A sentence, shorthand and a name.
            ("womenmingtianquchifan", 1), ("wzailushangma", 1), ("chensiyuan", 1),
            // Many slips, also where they happen to spell full syllables.
            ("weishebmeyaiwowennicaikaigong", 1), ("yunduanjiucuoeongranfanweishiduoshao", 1), ("zuigaokena", 1), ("wogaidhijuedekiucuivuhiugao", 1), ("xualayouhuahsokema", 1),
        ] {
            asked = 0
            outcomes = []
            target.textBefore = ""
            let model = try makeModel(scorer, cloud: true)
            type(letters, model)
            try await settle(500)
            XCTAssertEqual(asked, count, "\(letters) \(first(model) ?? "") \(outcomes)")
            XCTAssertEqual(outcomes.contains(.settledHere), count == 0, letters)
            model.tap(.enter)
        }
    }

    // MARK: - Cost

    func testAnswersComeInTimeAndTakeLittleMemory() async throws {
        CandidateModel.unload()
        _ = AOSPPinyinDecoder.shared
        let before = residentBytes()
        let model = try makeModel(try await loadModel())
        for (context, letters) in [
            ("你家装修还要", "duojiuhao"), ("请结合实际认真组织", "shishi"), ("我昨天去看电影，", "henyouyisi"),
            ("今天天气不错，我们", "yiqichuquwan"), ("", "wozhengzailushang"), ("这件事情", "zenmebanne"),
            ("他说下周三之前要把", "baogaojiaogeilaoban"), ("晚上", "qunalichifan"),
        ] {
            target.textBefore = context
            for letter in letters {
                type(String(letter), model)
                try await settle(60)
            }
            model.tap(.enter)
        }
        let sorted = times.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }.sorted()
        XCTAssertGreaterThan(sorted.count, 30)
        let p95 = sorted[sorted.count * 95 / 100]
        let grown = Double(residentBytes() - before) / 1_048_576
        print(String(format: "local ranking: %d answers, p50 %.1f ms, p95 %.1f ms, max %.1f ms, resident +%.1f MB", sorted.count, sorted[sorted.count / 2], p95, sorted.last!, grown))
        XCTAssertLessThan(p95, 50)
        XCTAssertLessThan(grown, 20)
    }

    private func residentBytes() -> Int {
        #if canImport(Darwin)
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return Int(info.resident_size)
        #else
        let pages = (try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8))?.split(separator: " ")[1]
        return (pages.flatMap { Int($0) } ?? 0) * 4096
        #endif
    }
}
