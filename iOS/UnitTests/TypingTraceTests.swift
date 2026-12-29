import Type4MeIntelliSenseCore
import XCTest

/// The report on how typed letters became text, and what must not be in it.
@MainActor
final class TypingTraceTests: XCTestCase {
    private final class Field: TypingTarget {
        var field = TypingField(id: UUID())
        var textBefore = ""
        func insert(_ text: String) { textBefore += text }
        func deleteBackward() { _ = textBefore.popLast() }
        func returnKey() { textBefore += "\n" }
        func moveCursor(by offset: Int) {}
    }

    private struct Fake: CandidateScoring {
        let favourite: String
        let lead = 0.5
        let wordLead: Double? = 2
        let floor = 0.0
        let engineWeight = 0.3
        let familiar = -5.0
        func prepare(before: String) async {}
        func scores(of texts: [String], after before: String) async -> [Double?] { texts.map { $0 == favourite ? -3 : -13 } }
    }

    private let target = Field()
    private var traces: [TypingTrace] = []
    private var mayTrace = true
    private var sensitive = ""
    private var fails: Error?
    private var delay = Duration.zero

    private func makeModel(reply: String = "{}", scorer: (any CandidateScoring)? = nil, cloud: Bool = true, mayAsk: Bool = true, language: InputLanguage = .chinese) throws -> TypingModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TypingTraceTests"))
        defaults.removePersistentDomain(forName: "TypingTraceTests")
        let memory = TypingMemory(defaults: defaults)
        memory.language = language
        let model = TypingModel(target: target, decoder: AOSPPinyinDecoder.shared, memory: memory)
        model.appeared(enabled: true, usedBefore: false, options: TypingOptions(correctsKeys: true))
        model.tracer = TypingTracer(
            settings: { .init(version: "9.9", system: "iOS 26", cloud: .on(provider: "openai", model: "gpt-test", english: true)) },
            mayTrace: { [unowned self] in mayTrace },
            isSensitive: { [unowned self] in !sensitive.isEmpty && $0.contains(sensitive) }
        ) { [unowned self] in traces.append($0) }
        let ranker = CandidateRanker(
            context: { [target] in target.textBefore }, mayAsk: { mayAsk },
            personal: { _, _ in PersonalContext(phrases: ["秘密习惯"], recent: ["昨天的秘密句子"]) },
            timing: .init(pause: .milliseconds(20), fullPause: .milliseconds(20))
        ) { [unowned self] _, _ in
            let (fails, delay) = await MainActor.run { (self.fails, self.delay) }
            try? await Task.sleep(for: delay)
            if let fails { throw fails }
            return reply
        }
        let local = scorer.map { scorer in LocalRanker(context: { [target] in target.textBefore }, limit: .seconds(5)) { scorer } }
        model.assist(ranker: cloud ? ranker : nil, suggester: nil, local: local)
        return model
    }

    private func type(_ letters: String, on model: TypingModel) {
        for letter in letters { model.tap(.character(String(letter))) }
    }

    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<300 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func finished() throws -> TypingTrace {
        XCTAssertEqual(traces.count, 1)
        return try XCTUnwrap(traces.last)
    }

    func testReportHasEveryStageButNoContext() async throws {
        target.textBefore = "上文里的私事，"
        let model = try makeModel(reply: #"{"text":"做好了吗","order":[]}"#)
        type("zuigaokena", on: model)
        try await wait { model.candidates.first?.text == "做好了吗" }
        model.choose(try XCTUnwrap(model.candidates.first))
        let trace = try finished()
        XCTAssertEqual(trace.letters, "zuigaokena")
        XCTAssertEqual(trace.result, "做好了吗")
        XCTAssertTrue(trace.events.contains(.cloudLanded(.led)))
        let report = trace.report(expected: "做好了吗")
        for part in ["9.9", "gpt-test", #"{"text":"做好了吗","order":[]}"#, "0/3", "zuigaokena"] {
            XCTAssertTrue(report.contains(part), part)
        }
        for part in ["私事", "秘密"] { XCTAssertFalse(report.contains(part), part) }
        XCTAssertEqual(try JSONDecoder().decode(TypingTrace.self, from: JSONEncoder().encode(trace)), trace)
    }

    func testReplyThatRepeatsTheContextIsHidden() {
        var request = RankingRequest(before: "明天去医院复查", letters: "haode", candidates: ["好的"])
        XCTAssertNil(request.shareable("你明天去医院吗", nil))
        XCTAssertEqual(request.shareable(#"{"text":"好的"}"#, nil), #"{"text":"好的"}"#)
        request.personal.recent = ["密码是晚霞与海"]
        XCTAssertNil(request.shareable("晚霞与海", nil))
        XCTAssertEqual(request.shareable("晚霞与海", RankingAnswer(correction: "晚霞与海", order: [])), "晚霞与海")
    }

    func testReplyThatRepeatsAHabitIsHidden() {
        var request = RankingRequest(before: "", letters: "haode", candidates: ["好的"])
        request.personal = PersonalContext(phrases: ["秘密习惯", "晚霞", "tom"], picks: ["mima=海边小屋"])
        for reply in ["你的秘密习惯", "晚霞", #"{"text":"海边小屋"}"#, "Ask Tom!", #"{"text":"\u665a\u971e"}"#, #""{\"text\":\"\\u665a\\u971E\"}""#] {
            XCTAssertNil(request.shareable(reply, nil), reply)
        }
        for reply in [#"{"text":"好的","order":[1]}"#, "tomorrow"] { XCTAssertEqual(request.shareable(reply, nil), reply) }
        XCTAssertEqual(request.shareable("晚霞", RankingAnswer(correction: "晚霞", order: [])), "晚霞")
        // Not the names in the JSON.
        request.personal.phrases = ["text", "order"]
        let reply = #"{"text":"好的","order":[1]}"#
        XCTAssertEqual(request.shareable(reply, nil), reply)
        XCTAssertNil(request.shareable(#"{"text":"text"}"#, nil))
    }

    func testAShortTextBeforeTheInputIsHidden() {
        for (before, reply) in [("离婚", "离婚好的"), ("离婚，", #"{"text":"\u79bb\u5a5a"}"#), ("Tom ", "tom said so")] {
            XCTAssertNil(RankingRequest(before: before, letters: "haode", candidates: ["好的"]).shareable(reply, nil), before)
        }
    }

    /// it's raining changes the word before, which was there already.
    func testTheWordBeforeIsLeftOut() throws {
        target.textBefore = "so "
        let model = try makeModel(cloud: false, language: .english)
        type("its", on: model)
        model.tap(.space)
        traces = []
        type("raining", on: model)
        XCTAssertEqual(model.candidates.first?.text, "it's raining")
        model.tap(.space)
        XCTAssertEqual(target.textBefore, "so it's raining ")
        let trace = try finished()
        XCTAssertEqual(trace.result, "raining")
        XCTAssertFalse(trace.report().contains("it's"), trace.report())
    }

    func testTheWordBeforeIsLeftOutOfTheQuestionToo() throws {
        var request = RankingRequest(before: "so ", word: "its raining")
        request.previous = .init(typed: "its", contraction: "it's")
        let question = TypingTrace.Question(request, pause: .zero, timeout: .zero, failures: 0)
        XCTAssertEqual([question.letters] + question.candidates, ["raining", "raining"])
        XCTAssertEqual(request.own("It’s raining"), "raining")
        XCTAssertNil(request.own("it is raining"))
        XCTAssertNil(request.shareable(#"{"text":"it's raining"}"#, RankingAnswer(correction: "it's raining", order: [0])))
        XCTAssertEqual(request.shareable(#"{"text":""}"#, nil), #"{"text":""}"#)
    }

    func testASecretThatBeginsBeforeTheInputIsNotKept() throws {
        let model = try makeModel(cloud: false)
        sensitive = "Bearer nihao"
        for changesIt in [false, true] {
            target.textBefore = "Bearer "
            type("nihao", on: model)
            if changesIt {
                for _ in 0..<3 { model.tap(.delete) }
                type("men", on: model)
            }
            model.discardComposition()
        }
        XCTAssertTrue(traces.isEmpty)
        target.textBefore = "Hello "
        type("nihao", on: model)
        model.discardComposition()
        XCTAssertFalse(try finished().report().contains("Hello"))
    }

    private func trace(_ events: [TypingTrace.Event]) -> TypingTrace {
        var trace = TypingTrace(date: Date(), settings: .init())
        trace.steps = events.map { .init(milliseconds: 0, event: $0) }
        return trace
    }

    private func read(_ letters: String, _ candidates: [String]) -> TypingTrace.Event {
        .read(letters: letters, reading: letters, corrected: nil, candidates: candidates)
    }

    func testBreakpointAfterAPartialPick() {
        let ranking = L("排序", "Ranking"), missing = L("切分", "Segmentation")
        let whole = read("womenmingtian", ["我们名天", "我们", "我们明天"])
        // Offered as a whole, before a part of it was picked.
        XCTAssertTrue(trace([whole, .picked("我们", place: 1, first: "我们名天"), read("mingtian", ["名天"]), .inserted("我们名天")]).breakpoint(expected: "我们明天").contains("3"))
        // Only the rest went wrong.
        let rest = trace([read("womenmingtian", ["我们"]), .picked("我们", place: 0, first: "我们"), read("mingtian", ["名天", "明天"]), .picked("名天", place: 0, first: "名天"), .inserted("我们名天")])
        XCTAssertTrue(rest.breakpoint(expected: "我们明天").hasPrefix(ranking), rest.breakpoint(expected: "我们明天"))
        // Nothing after a wrong pick can be what was meant, until it is undone.
        let wrong: [TypingTrace.Event] = [read("womenmingtian", ["我们"]), .picked("窝们", place: 1, first: "我们"), read("mingtian", ["名天", "明天"])]
        XCTAssertTrue(trace(wrong).breakpoint(expected: "我们明天").hasPrefix(missing))
        XCTAssertTrue(trace(wrong + [.deleted, read("womenmingtian", ["我们", "我们明天"])]).breakpoint(expected: "我们明天").hasPrefix(ranking))
    }

    func testTheListPickedFromStaysWhole() throws {
        let model = try makeModel(cloud: false)
        type("womenmingtian", on: model)
        let part = try XCTUnwrap(model.candidates.first { $0.text == "我们" })
        let offered = model.candidates.prefix(RankingRequest.maxCandidates).map(\.text)
        model.choose(part)
        model.choose(try XCTUnwrap(model.candidates.first))
        XCTAssertTrue(try finished().events.contains { if case .read(_, _, _, offered) = $0 { true } else { false } })
    }

    func testAKnownAnswerEndsAnEarlierStaleOne() {
        let events: [TypingTrace.Event] = [read("ni", ["你"]), .cloudCancelled, .cloudKnown(correction: nil)]
        XCTAssertFalse(trace(events).breakpoint().hasPrefix(L("过期", "Stale")))
        XCTAssertTrue(trace(events + [.cloudCancelled]).breakpoint().hasPrefix(L("过期", "Stale")))
        // How another sentence landed says nothing about this one.
        let two = trace([.cloudKnown(correction: "你好"), .cloudLanded(.outdated), .cloudKnown(correction: "你号"), .cloudLanded(.led)])
        XCTAssertTrue(two.breakpoint(expected: "你好").hasPrefix(L("使用", "Use")))
    }

    func testBreakpointNamesTheStepThatFailed() async throws {
        fails = URLError(.timedOut)
        let model = try makeModel()
        type("woaibeijingtiananmen", on: model)
        try await wait { model.isAskingModel }
        try await wait { !model.isAskingModel }
        model.discardComposition()
        let trace = try finished()
        XCTAssertNil(trace.result)
        XCTAssertTrue(trace.breakpoint().contains(TypingAssistanceOutcome.timedOut.summary), trace.report())
    }

    func testRefusedSentenceIsAValidationProblem() async throws {
        let model = try makeModel(reply: #"{"text":"完全无关的另外一句话","order":[]}"#)
        type("woaibeijingtiananmen", on: model)
        try await wait { model.isAskingModel }
        try await wait { !model.isAskingModel }
        model.discardComposition()
        let trace = try finished()
        XCTAssertTrue(trace.breakpoint().contains(TypingAssistanceOutcome.refused.summary), trace.report())
        XCTAssertTrue(trace.breakpoint(expected: "完全无关的另外一句话").hasPrefix(L("校验", "Validation")))
    }

    func testTypingOnIsStaleAndOnlyTheLastQuestionCounts() async throws {
        delay = .milliseconds(200)
        let model = try makeModel(reply: #"{"text":"","order":[]}"#)
        type("woaibeijingtianan", on: model)
        try await wait { model.isAskingModel }
        type("men", on: model)
        XCTAssertFalse(model.isAskingModel)
        try await wait { model.isAskingModel }
        try await wait { !model.isAskingModel }
        try await Task.sleep(for: .milliseconds(50))
        model.discardComposition()
        let events = try finished().events
        XCTAssertEqual(events.filter { $0 == .cloudCancelled }.count, 1)
        let ends = events.filter { if case .cloudEnded = $0 { true } else { false } }
        XCTAssertEqual(ends.count, 1)
    }

    func testFrozenBarKeepsTheSentenceOut() async throws {
        delay = .milliseconds(150)
        let model = try makeModel(reply: #"{"text":"做好了吗","order":[]}"#)
        type("zuigaokena", on: model)
        try await wait { model.isAskingModel }
        model.touched(.scrolling, isDown: true)
        model.touched(.scrolling, isDown: false)
        try await wait { !model.isAskingModel }
        try await Task.sleep(for: .milliseconds(50))
        model.discardComposition()
        let trace = try finished()
        XCTAssertTrue(trace.events.contains(.frozen))
        XCTAssertTrue(trace.events.contains(.cloudLanded(.touched)), trace.report())
        XCTAssertTrue(trace.breakpoint(expected: "做好了吗").hasPrefix(L("使用", "Use")))
    }

    func testRankingHereAndWithoutConsent() async throws {
        target.textBefore = "组织"
        let model = try makeModel(scorer: Fake(favourite: "实施"), mayAsk: false)
        type("shishi", on: model)
        try await wait { model.candidates.first?.text == "实施" }
        try await Task.sleep(for: .milliseconds(60))
        model.choose(try XCTUnwrap(model.candidates.first))
        let trace = try finished()
        XCTAssertTrue(trace.events.contains(.localApplied(first: "实施")), trace.report())
        XCTAssertTrue(trace.events.contains(.cloudSkipped(.notAgreed)), trace.report())
        XCTAssertTrue(trace.breakpoint().contains(TypingAssistanceOutcome.notAgreed.summary))
    }

    func testNothingIsKeptWherePrivate() async throws {
        let model = try makeModel(cloud: false)
        mayTrace = false
        type("nihao", on: model)
        // Allowed only once it had begun: still not kept.
        mayTrace = true
        model.choose(try XCTUnwrap(model.candidates.first))
        type("nihao", on: model)
        mayTrace = false
        model.choose(try XCTUnwrap(model.candidates.first))
        mayTrace = true
        sensitive = "nihao"
        type("nihao", on: model)
        model.choose(try XCTUnwrap(model.candidates.first))
        XCTAssertTrue(traces.isEmpty)
        sensitive = ""
        type("nihao", on: model)
        model.choose(try XCTUnwrap(model.candidates.first))
        XCTAssertEqual(traces.count, 1)
    }

    func testKeepsTheLastOnesAndStaysCleared() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("traces-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let start = Date(timeIntervalSince1970: 0)
        for index in 0..<TypingTraces.limit + 3 {
            TypingTraces.add(TypingTrace(date: start.addingTimeInterval(Double(index)), settings: .init()), to: file, now: start) { _ in true }
        }
        TypingTraces.waitUntilSaved()
        let kept = try TypingTraces.read(file, now: start)
        XCTAssertEqual(kept.count, TypingTraces.limit)
        XCTAssertEqual(kept.first?.date, start.addingTimeInterval(Double(TypingTraces.limit + 2)))
        try SharedContainer.clearTypingTraces(file)
        // Begun before that, saved after it.
        TypingTraces.add(kept[0], to: file, now: start) { _ in false }
        TypingTraces.waitUntilSaved()
        XCTAssertTrue(try TypingTraces.read(file, now: start).isEmpty)
    }

    private func newFile() -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("traces-\(UUID().uuidString).json")
        addTeardownBlock {
            for file in [file, file.appendingPathExtension("lock")] { try? FileManager.default.removeItem(at: file) }
        }
        return file
    }

    private func dates(in file: URL) throws -> [Date] { try PrivateFile<TypingTrace>.read(file).map(\.date) }

    func testReportsExpire() throws {
        let file = newFile(), now = Date(timeIntervalSince1970: 100 * 86_400)
        let old = now.addingTimeInterval(-TypingTraces.maxAge - 1), recent = now.addingTimeInterval(-TypingTraces.maxAge + 1)
        let both = [old, recent].map { TypingTrace(date: $0, settings: .init()) }
        try PrivateFile<TypingTrace>.write(both, to: file)
        XCTAssertEqual(try TypingTraces.read(file, now: now).map(\.date), [recent])
        TypingTraces.tidy(file, now: now) { _ in true }
        XCTAssertEqual(try dates(in: file), [recent])
        try PrivateFile<TypingTrace>.write(both, to: file)
        TypingTraces.add(TypingTrace(date: now, settings: .init()), to: file, now: now) { _ in true }
        TypingTraces.waitUntilSaved()
        XCTAssertEqual(try dates(in: file), [recent, now])
    }

    func testClearingWorksWhileTheKeyboardIsSaving() throws {
        let file = newFile(), old = TypingTrace(date: Date(timeIntervalSinceNow: -60), settings: .init())
        try PrivateFile<TypingTrace>.write([old], to: file)
        try FileLock.holding(file) {
            XCTAssertThrowsError(try SharedContainer.clearTypingTraces(file), "the keyboard may be saving")
            XCTAssertEqual(try dates(in: file), [])
            // It had read them before.
            try PrivateFile<TypingTrace>.write([old], to: file)
        }
        let cleared = Date(timeIntervalSinceNow: -30), new = TypingTrace(date: Date(), settings: .init())
        TypingTraces.add(new, to: file) { $0 > cleared }
        TypingTraces.waitUntilSaved()
        XCTAssertEqual(try dates(in: file), [new.date])
    }

    func testClearingTheHistoryDeletesReportsToo() throws {
        let file = newFile(), log = newFile()
        try PrivateFile<TypingTrace>.write([TypingTrace(date: Date(), settings: .init())], to: file)
        try SharedContainer.clearTypedRecords(log: log, earlierTotals: nil, traces: file)
        XCTAssertEqual(try dates(in: file), [])
    }

    /// It is typed in after everything else was checked.
    func testASecretInWhatWasMeantIsLeftOut() {
        let trace = TypingTrace(date: Date(), settings: .init())
        let secret = "sk-abcdefghijklmnopqrstuvwxyz123456"
        let isSensitive = IntelliSenseSensitiveTextScanner.containsSensitiveContent
        let report = trace.report(expected: " \(secret)\n", isSensitive: isSensitive)
        XCTAssertFalse(report.contains(secret), report)
        XCTAssertTrue(trace.report(expected: "做好了吗", isSensitive: isSensitive).contains("做好了吗"))
    }

    func testOnlyWhoAlreadyHasRecordsKeepsThemOn() throws {
        let suite = "records-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(suite), traces = log.appendingPathExtension("traces")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: log)
        }
        let (history, reports) = (SharedSettings.Key.keyboardKeepsHistory, SharedSettings.Key.keyboardKeepsTraces)
        SharedSettings.keepEarlierRecordsOn(in: defaults, log: log, traces: traces)
        XCTAssertNil(defaults.object(forKey: history), "a new iPhone keeps nothing")
        try Data("[]".utf8).write(to: log)
        SharedSettings.keepEarlierRecordsOn(in: defaults, log: log, traces: traces)
        XCTAssertEqual(defaults.object(forKey: history) as? Bool, true)
        XCTAssertNil(defaults.object(forKey: reports))
        defaults.set(false, forKey: history)
        SharedSettings.keepEarlierRecordsOn(in: defaults, log: log, traces: traces)
        XCTAssertEqual(defaults.object(forKey: history) as? Bool, false, "turned off by the user")
    }

    func testReportsNeedKeepInHistory() {
        let (history, reports) = (SharedSettings.keyboardKeepsHistory, SharedSettings.keyboardKeepsTraces)
        defer { (SharedSettings.keyboardKeepsHistory, SharedSettings.keyboardKeepsTraces) = (history, reports) }
        for (keepsHistory, keepsReports) in [(true, true), (true, false), (false, true)] {
            (SharedSettings.keyboardKeepsHistory, SharedSettings.keyboardKeepsTraces) = (keepsHistory, keepsReports)
            XCTAssertEqual(SharedSettings.keepsTrace(from: .distantFuture), keepsHistory && keepsReports)
        }
    }
}

private extension TypingTrace {
    func report(expected: String? = nil) -> String { report(expected: expected) { _ in false } }
}
