import XCTest

/// The totals on Home: what was typed, counted by day, and dictation.
@MainActor
final class HomeStatsTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HomeStatsTests-\(UUID().uuidString)")
    /// 2026-01-31 12:00 UTC.
    private var clock = Date(timeIntervalSince1970: 1_769_860_800)
    private var zone = TimeZone(secondsFromGMT: 0)!

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private var logFile: URL { directory.appendingPathComponent("log") }
    private var totalsFile: URL { directory.appendingPathComponent("totals") }
    /// A new one each time, as the app and the keyboard each have their own.
    private var log: TypingLog {
        TypingLog(file: logFile, earlierTotals: totalsFile, zone: { [unowned self] in zone }, now: { [unowned self] in clock })
    }
    private var stats: HomeStats { HomeStats(dictations: [], typing: log.days, now: clock, zone: zone) }

    private func type(_ text: String) { log.record([TypedPiece(text: text)]) }

    /// What is in the file, seen or not.
    private struct Line: Codable {
        var id: UUID?
        var pieces: [TypedPiece]?
    }
    private func savedTexts() throws -> [String] {
        try JSONDecoder().decode([Line].self, from: Data(contentsOf: logFile)).compactMap { $0.pieces?.text }
    }
    /// As earlier versions saved them, without what is only here now.
    private func save(_ entries: [TypingLog.Entry]) throws { try JSONEncoder().encode(entries).write(to: logFile, options: .atomic) }
    private func entry(_ text: String, ago: TimeInterval = 0, day: String? = nil) -> TypingLog.Entry {
        TypingLog.Entry(date: clock - ago, pieces: [TypedPiece(text: text)], day: day)
    }
    /// As full as it gets, in one save.
    private func fill() throws { try save((0..<TypingLog.maxEntries).map { _ in entry("明天见", day: "2026-01-31") }) }
    /// The keyboard's, which stays. `runTries` is when it tries again.
    private func keyboardLog(mayKeep: @escaping () -> Bool = { true }) -> TypingLog {
        TypingLog(file: logFile, earlierTotals: totalsFile, now: { [unowned self] in clock }, mayKeep: mayKeep, later: { [unowned self] in tries.append($0) })
    }
    private var tries: [() -> Void] = []
    private func runTries() {
        let now = tries
        tries = []
        for run in now { run() }
    }
    private func clear() throws { try SharedContainer.clearTypingLog(logFile, earlierTotals: totalsFile) }

    private func dictation(_ text: String, ago: TimeInterval = 0, delivered: HistoryEntry.Delivery = .inserted) -> HistoryEntry {
        HistoryEntry(date: clock - ago, mode: .quick, rawText: text, finalText: text, delivered: delivered)
    }

    func testCountsOutliveTheEntries() throws {
        try fill()
        for _ in 0..<5 { type("明天见") }
        XCTAssertEqual(log.entries.count, TypingLog.maxEntries)
        XCTAssertEqual(stats.typed, .init(characters: 915, times: 305))

        clock += TypingLog.maxAge
        type("hello")
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(stats.typed, .init(characters: 920, times: 306))
        XCTAssertEqual(stats.today, 5)

        XCTAssertEqual(try savedTexts(), ["hello"], "only the counts stay of the others")
    }

    func testStartsFromWhatWasKeptOnce() throws {
        try save([entry("明天见", ago: 86_400), entry("你好")])
        let before = try Data(contentsOf: logFile)
        XCTAssertEqual(stats.typed, .init(characters: 5, times: 2))
        XCTAssertEqual(stats.today, 2)
        XCTAssertEqual(try Data(contentsOf: logFile), before, "reading saves nothing")

        type("好的")
        type("好的")
        XCTAssertEqual(stats.typed, .init(characters: 9, times: 4), "not started again")
    }

    // MARK: - What may be kept

    /// An earlier build kept text it couldn't count elsewhere.
    func testDeletingBringsNothingBackAndLeavesNoHiddenText() throws {
        try save([entry("过期的", ago: TypingLog.maxAge + 1)] + (0..<TypingLog.maxEntries + 20).map { entry("第\($0)条", ago: TimeInterval(1_000 - $0)) })
        let before = stats.typed
        let shown = log.entries
        XCTAssertEqual(shown.count, TypingLog.maxEntries)
        XCTAssertTrue(log.remove(shown[0].id))
        XCTAssertEqual(log.entries, Array(shown.dropFirst()).map(settled), "no older one takes its place")
        XCTAssertEqual(try savedTexts().count, TypingLog.maxEntries - 1)
        XCTAssertEqual(stats.typed, .init(characters: before.characters - shown[0].characters, times: before.times - 1))
    }

    private func settled(_ entry: TypingLog.Entry) -> TypingLog.Entry {
        var entry = entry
        entry.day = TypingDay.name(of: entry.date, in: zone)
        return entry
    }

    func testOpeningTheAppDeletesExpiredText() throws {
        type("明天见")
        clock += TypingLog.maxAge
        log.tidy()
        XCTAssertEqual(try savedTexts(), [])
        XCTAssertEqual(stats.typed, .init(characters: 3, times: 1))
    }

    // MARK: - While the log can't be changed

    func testTypingNeitherWaitsForTheLockNorGoesUncounted() throws {
        type("明天见")
        let keyboard = keyboardLog()
        try FileLock.holding(logFile) {
            let start = Date()
            for _ in 0..<5 { keyboard.record([TypedPiece(text: "你好")]) }
            log.tidy()
            XCTAssertLessThan(Date().timeIntervalSince(start), 0.4, "one wait would be 0.5")
            XCTAssertEqual(tries.count, 1, "one try for all of them")
            runTries()
            XCTAssertEqual(stats.typed, .init(characters: 3, times: 1))
        }
        runTries()
        XCTAssertEqual(try savedTexts(), ["明天见"], "of the others only the counts waited")
        XCTAssertEqual(stats.typed, .init(characters: 13, times: 6))
        XCTAssertTrue(tries.isEmpty, "done")
    }

    /// No keyboard holds on to text, so what is in the file is all there is.
    func testSeveralKeyboardsKeepNoMoreThanTheLimit() throws {
        try fill()
        let keyboards = (0..<3).map { _ in keyboardLog() }
        try FileLock.holding(logFile) {
            for keyboard in keyboards { for _ in 0..<60 { keyboard.record([TypedPiece(text: "你好")]) } }
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            XCTAssertEqual(try files.filter { try String(contentsOf: $0, encoding: .utf8).contains("你好") }, [])
        }
        XCTAssertEqual(tries.count, 3)
        runTries()
        XCTAssertEqual(try savedTexts(), Array(repeating: "明天见", count: 300), "none of what couldn't be saved")
        XCTAssertEqual(stats.typed, .init(characters: 900 + 360, times: 480))

        for keyboard in keyboards { keyboard.record([TypedPiece(text: "你好")]) }
        XCTAssertEqual(try savedTexts().count, 300)
        XCTAssertEqual(try savedTexts().filter { $0 == "你好" }.count, 3)
        XCTAssertEqual(stats.typed.times, 483)
    }

    func testCountsWaitForTheNextEntryWhenTheLogStaysOutOfReach() throws {
        let keyboard = keyboardLog()
        // Can't be read or replaced.
        try FileManager.default.createDirectory(at: logFile, withIntermediateDirectories: true)
        for _ in 0..<60 { keyboard.record([TypedPiece(text: "明天见")]) }
        for _ in 0..<TypingLog.maxTries {
            XCTAssertEqual(tries.count, 1)
            runTries()
        }
        XCTAssertTrue(tries.isEmpty, "gave up")

        try FileManager.default.removeItem(at: logFile)
        keyboard.record([TypedPiece(text: "你好")])
        XCTAssertEqual(try savedTexts(), ["你好"])
        XCTAssertEqual(stats.typed, .init(characters: 182, times: 61))
    }

    /// As each time the keyboard appears or its settings change.
    func testCountsOutliveTheRecorder() throws {
        func makeRecorder() -> TypedTextRecorder {
            let log = TypingLog.ofKeyboard(file: logFile, earlierTotals: totalsFile, mayKeep: { true })
            return TypedTextRecorder(history: nil, mayKeep: { false }, log: log, mayLog: { true }, isSensitive: { _ in false })
        }
        try FileLock.holding(logFile) {
            let recorder = makeRecorder()
            recorder.type("明天见", after: "")
            recorder.finish()
        }
        let next = makeRecorder()
        next.type("你好", after: "")
        next.finish()
        XCTAssertEqual(log.days.map(\.entries), [2])
        XCTAssertEqual(log.days.map(\.characters), [5])
    }

    func testClearingKeepsOutWhatWasTypedBefore() throws {
        let keyboard = keyboardLog()
        for _ in 0..<2 {
            try FileLock.holding(logFile) { keyboard.record([TypedPiece(text: "你好")]) }
            try clear()
            runTries()
            XCTAssertEqual(log.days, [])
        }

        // Not finished yet when it is cleared.
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: keyboard, mayLog: { true }, isSensitive: { _ in false })
        recorder.type("你", after: "")
        try clear()
        recorder.type("好", after: "你")
        recorder.finish()
        XCTAssertEqual(log.days, [])

        recorder.type("明天见", after: "")
        recorder.finish()
        XCTAssertEqual(try savedTexts(), ["明天见"], "typed after it")
    }

    /// Turned off while the log is locked, then on again before the next try.
    func testAFailedClearStillKeepsOutWhatWasTypedBefore() throws {
        var mayKeep = true
        let keyboard = keyboardLog(mayKeep: { mayKeep })
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: keyboard, mayLog: { mayKeep }, isSensitive: { _ in false })
        recorder.type("还没打完", after: "")
        try FileLock.holding(logFile) {
            keyboard.record([TypedPiece(text: "你好")])
            mayKeep = false
            XCTAssertThrowsError(try clear())
            mayKeep = true
        }
        runTries()
        recorder.finish()
        XCTAssertEqual(log.days, [])

        recorder.type("明天见", after: "")
        recorder.finish()
        XCTAssertEqual(try savedTexts(), ["明天见"], "typed after it")
        XCTAssertEqual(stats.typed, .init(characters: 3, times: 1))
    }

    // MARK: - While it can't be told whether the log was cleared

    private var generationFile: URL { logFile.appendingPathExtension("generation") }
    /// A folder can be neither read nor replaced by a file.
    private func blockGeneration() throws {
        try? FileManager.default.removeItem(at: generationFile)
        try FileManager.default.createDirectory(at: generationFile, withIntermediateDirectories: true)
    }

    /// Nothing can be written in its place, and the log is locked too.
    func testClearingWithoutWritingKeepsOutWhatWasTypedBefore() throws {
        let keyboard = keyboardLog()
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: keyboard, mayLog: { true }, isSensitive: { _ in false })
        recorder.type("还没打完", after: "")
        try FileLock.holding(logFile) {
            keyboard.record([TypedPiece(text: "你好")])
            try blockGeneration()
            XCTAssertThrowsError(try clear())
        }
        runTries()
        recorder.finish()
        XCTAssertEqual(log.days, [])

        recorder.type("明天见", after: "")
        recorder.finish()
        XCTAssertEqual(try savedTexts(), ["明天见"], "typed after it")
    }

    /// The first `count` ways to end a generation fail, and it stays readable.
    private func ways(failing count: Int) -> [(URL) throws -> Void] {
        FileLock.waysToEnd.enumerated().map { index, end in index < count ? { _ in throw CocoaError(.fileWriteNoPermission) } : end }
    }

    /// Nothing but Clear: Keep in History and Use Recent Typing stay on.
    func testAGenerationThatCannotBeDeletedKeepsOutWhatWasTypedBefore() throws {
        for failing in 1..<FileLock.waysToEnd.count {
            let keyboard = keyboardLog()
            let sentences = sentences
            let recorder = TypedTextRecorder(history: sentences, mayKeep: { true }, log: keyboard, mayLog: { true }, isSensitive: { _ in false })
            recorder.type("我们明天开会", after: "")
            try FileLock.holding(logFile) { keyboard.record([TypedPiece(text: "你好")]) }
            try SharedContainer.clearTypingLog(logFile, earlierTotals: totalsFile, endingBy: ways(failing: failing))
            try SharedContainer.clearTypedText(sentencesFile, endingBy: ways(failing: failing))
            XCTAssertTrue(FileManager.default.fileExists(atPath: generationFile.path), "not deleted")
            runTries()
            recorder.finish()
            XCTAssertEqual(log.days, [], "\(failing) failed")
            XCTAssertEqual(sentences.recent(before: ""), [], "\(failing) failed")

            recorder.type("周末一起爬山", after: "")
            recorder.finish()
            XCTAssertEqual(try savedTexts(), ["周末一起爬山"], "typed after it")
            XCTAssertEqual(sentences.recent(before: ""), ["周末一起爬山"], "typed after it")
            try clear()
            try SharedContainer.clearTypedText(sentencesFile)
        }
    }

    /// The system itself refuses to delete anything here.
    func testAReadOnlyFolderKeepsOutWhatWasTypedBefore() throws {
        try XCTSkipIf(geteuid() == 0, "root may delete anyway")
        let sentences = sentences
        let recorder = TypedTextRecorder(history: sentences, mayKeep: { true }, log: log, mayLog: { true }, isSensitive: { _ in false })
        recorder.type("周末一起爬山", after: "")
        recorder.finish()
        recorder.type("我们明天开会", after: "")

        let files = FileManager.default
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        XCTAssertThrowsError(try files.removeItem(at: generationFile))
        XCTAssertThrowsError(try clear(), "what was saved is still there")
        XCTAssertThrowsError(try SharedContainer.clearTypedText(sentencesFile))
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)

        recorder.finish()
        XCTAssertEqual(try savedTexts(), ["周末一起爬山"])
        XCTAssertEqual(sentences.recent(before: ""), ["周末一起爬山"])
    }

    func testClearingSaysWhenNothingEndsTheGeneration() throws {
        type("明天见")
        sentences.record("我们明天开会")
        let none = ways(failing: FileLock.waysToEnd.count)
        XCTAssertThrowsError(try SharedContainer.clearTypingLog(logFile, earlierTotals: totalsFile, endingBy: none))
        XCTAssertThrowsError(try SharedContainer.clearTypedText(sentencesFile, endingBy: none))
        XCTAssertEqual(log.days, [], "what was saved is deleted all the same")
        XCTAssertEqual(sentences.recent(before: ""), [])
    }

    /// Without the App Group nothing is deleted, so nothing may turn on again.
    func testClearingWithoutStorageFails() {
        XCTAssertThrowsError(try SharedContainer.clearTypingLog(nil, earlierTotals: nil))
        XCTAssertThrowsError(try SharedContainer.clearTypedText(nil))
    }

    // MARK: - Sentences for the text model

    private var sentencesFile: URL { directory.appendingPathComponent("sentences") }
    private var sentences: TypedTextHistory { TypedTextHistory(file: sentencesFile, now: { [unowned self] in clock }) }

    /// Cleared, or turned off and on again, before the sentence is finished.
    func testClearingKeepsOutSentencesTypedBefore() throws {
        var mayKeep = true
        let recorder = TypedTextRecorder(history: sentences, mayKeep: { mayKeep }, isSensitive: { _ in false })
        for turnsOff in [false, true] {
            recorder.type("我们明天", after: "")
            mayKeep = !turnsOff
            try SharedContainer.clearTypedText(sentencesFile)
            mayKeep = true
            recorder.type("下午开会", after: "我们明天")
            recorder.finish()
            XCTAssertEqual(sentences.recent(before: ""), [])

            recorder.type("周末一起爬山", after: "")
            recorder.finish()
            XCTAssertEqual(sentences.recent(before: ""), ["周末一起爬山"], "typed after it")
        }
    }

    func testAFailedClearStillKeepsOutSentencesTypedBefore() throws {
        sentences.record("周末一起爬山")
        let recorder = TypedTextRecorder(history: sentences, mayKeep: { true }, isSensitive: { _ in false })
        recorder.type("我们明天开会", after: "")
        try FileLock.holding(sentencesFile) {
            XCTAssertThrowsError(try SharedContainer.clearTypedText(sentencesFile), "the keyboard may be saving")
        }
        recorder.finish()
        XCTAssertEqual(sentences.recent(before: ""), [])
    }

    /// The keyboard was open all along, and the sentences couldn't be deleted.
    func testTurningRecentTypingOffStopsItsUseInAnOpenKeyboard() throws {
        for _ in 1...2 { sentences.record("周末一起爬山") }
        var isOn = true
        let sentences = TypedTextHistory(file: sentencesFile, mayUse: { isOn }, now: { [unowned self] in clock })
        let habits = PersonalHabits(recent: sentences) { true }
        for on in [true, false, true] {
            isOn = on
            let expected = on ? ["周末一起爬山"] : []
            XCTAssertEqual(sentences.offers(before: "").map(\.phrase), expected, "suggested, \(on)")
            XCTAssertEqual(sentences.offers(before: "周末一起").map(\.phrase), on ? ["爬山"] : [], "completed, \(on)")
            XCTAssertEqual(habits.context().recent, expected, "sent, \(on)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: sentencesFile.path), "not deleted")
        }
    }

    /// Wherever it leads: to nothing, or to itself.
    func testAnEndedMarkerThatIsABrokenLinkKeepsTextOut() throws {
        let marker = sentencesFile.appendingPathExtension("ended")
        for destination in [marker.path + ".missing", marker.path] {
            let recorder = TypedTextRecorder(history: sentences, mayKeep: { true }, isSensitive: { _ in false })
            recorder.type("我们明天开会", after: "")
            try FileManager.default.createSymbolicLink(atPath: marker.path, withDestinationPath: destination)
            XCTAssertNil(try FileLock.generation(of: sentencesFile), destination)
            recorder.finish()
            XCTAssertEqual(sentences.recent(before: ""), [], destination)

            XCTAssertNotNil(sentences.startGeneration(), "a new one takes it away")
            XCTAssertNotNil(try FileLock.generation(of: sentencesFile))
        }
        sentences.record("周末一起爬山")
        XCTAssertEqual(sentences.recent(before: ""), ["周末一起爬山"])
    }

    func testTextTypedWhileThatIsUnknownIsNeverSaved() throws {
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: log, mayLog: { true }, isSensitive: { _ in false })
        try blockGeneration()
        recorder.type("你好", after: "")
        try FileManager.default.removeItem(at: generationFile)
        recorder.finish()
        XCTAssertEqual(log.days, [])
    }

    func testCountsWaitUntilThatIsKnown() throws {
        let keyboard = keyboardLog()
        for isCleared in [false, true] {
            let generation = try XCTUnwrap(keyboard.startGeneration())
            try blockGeneration()
            keyboard.record([TypedPiece(text: "你好")], since: generation)
            runTries()
            XCTAssertEqual(tries.count, 1, "neither saved nor given up")
            XCTAssertEqual(log.days, [])
            if isCleared { try clear() } else {
                try FileManager.default.removeItem(at: generationFile)
                try generation.write(to: generationFile)
            }
            runTries()
            XCTAssertEqual(log.days.map(\.characters), isCleared ? [] : [2])
            XCTAssertTrue(tries.isEmpty)
            try clear()
        }
    }

    func testTotalsThatCannotBeDeletedDoNotKeepTheText() throws {
        type("你好")
        try Data("[]".utf8).write(to: totalsFile)
        // Not a file URL, so deleting it fails.
        let undeletable = try XCTUnwrap(URL(string: "unsupported:" + totalsFile.path))
        XCTAssertThrowsError(try SharedContainer.clearTypingLog(logFile, earlierTotals: undeletable))
        XCTAssertFalse(FileManager.default.fileExists(atPath: logFile.path))
    }

    // MARK: - In memory

    /// The keyboard's log lives as long as its process.
    func testTheLogHoldsNoTextBetweenChanges() throws {
        let keyboard = keyboardLog()
        func held() -> String {
            var all = ""
            dump(keyboard, to: &all)
            return all
        }
        keyboard.record([TypedPiece(text: "明天见")])
        XCTAssertFalse(held().contains("明天见"), "another process may delete it")
        XCTAssertEqual(keyboard.entries.count, 1)
        XCTAssertEqual(keyboard.days.count, 1)
        XCTAssertFalse(held().contains("明天见"), "after reading")
    }

    func testAFailedWriteLeavesNothingInMemory() throws {
        let folder = directory.appendingPathComponent("later")
        let file = PrivateFile<String>(folder.appendingPathComponent("list"))
        XCTAssertFalse(file.update { $0.append("你好") }, "no folder to write in")
        XCTAssertEqual(file.entries, [])

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertTrue(file.update { $0.append("明天见") })
        XCTAssertEqual(file.entries, ["明天见"], "the failed one doesn't follow")
    }

    // MARK: - Asking again at the end

    func testAsksAgainBeforeKeepingWhatWasTyped() throws {
        var (mayKeep, mayLog, isInOwnApp) = (true, true, false)
        let sentences = TypedTextHistory(file: directory.appendingPathComponent("sentences"), now: { [unowned self] in clock })
        let recorder = TypedTextRecorder(history: sentences, mayKeep: { mayKeep }, log: log, mayLog: { mayLog }, isInOwnApp: { isInOwnApp }, isSensitive: { _ in false })
        func type(then change: () -> Void) {
            (mayKeep, mayLog, isInOwnApp) = (true, true, false)
            recorder.type("我们明天开会", after: "")
            change()
            recorder.finish()
        }
        type { (mayKeep, mayLog) = (false, false) }
        XCTAssertEqual(sentences.recent(before: ""), [])
        XCTAssertEqual(log.days, [])

        type { mayKeep = false }
        XCTAssertEqual(sentences.recent(before: ""), [])
        XCTAssertEqual(log.entries.count, 1)

        type { mayLog = false }
        XCTAssertEqual(sentences.recent(before: ""), ["我们明天开会"])
        XCTAssertEqual(log.entries.count, 1)

        type { isInOwnApp = true }
        XCTAssertEqual(log.entries.count, 2, "typed elsewhere, before the app was opened")
        recorder.type("搜索记录", after: "")
        isInOwnApp = false
        recorder.finish()
        XCTAssertEqual(log.entries.count, 2, "typed in the app")
    }

    func testClearingInTheMiddleOfAnInsertionKeepsItOut() throws {
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: log, mayLog: { true }, isSensitive: { _ in false })
        recorder.willInsert(after: "")
        try clear()
        recorder.inserted("你好")
        recorder.finish()
        XCTAssertEqual(log.days, [])
    }

    /// Development builds put text there that couldn't be saved.
    func testWaitingTextOfEarlierBuildsIsDeleted() throws {
        let waiting = logFile.appendingPathExtension("waiting")
        func leaveText() throws {
            try FileManager.default.createDirectory(at: waiting, withIntermediateDirectories: true)
            try Data("你好".utf8).write(to: waiting.appendingPathComponent("\(UUID().uuidString).json"))
        }
        func isGone() -> Bool { !FileManager.default.fileExists(atPath: waiting.path) }

        try leaveText()
        log.tidy()
        XCTAssertTrue(isGone(), "when the app opens")
        try leaveText()
        type("明天见")
        XCTAssertTrue(isGone(), "when something is typed")
        try leaveText()
        try clear()
        XCTAssertTrue(isGone())
        try leaveText()
        try FileLock.holding(logFile) { XCTAssertThrowsError(try clear()) }
        XCTAssertTrue(isGone(), "also when the rest couldn't be cleared")
        XCTAssertEqual(log.days, [])
    }

    func testNothingClearsBetweenAskingAndSaving() throws {
        var cleared: Bool?
        let keyboard = keyboardLog(mayKeep: { [unowned self] in
            cleared = (try? clear()) != nil
            return true
        })
        keyboard.record([TypedPiece(text: "你好")])
        XCTAssertEqual(cleared, false, "it has to wait")
        try clear()
        XCTAssertEqual(log.days, [])
    }

    /// The counts that waited go in, and an entry pushes another out, in the
    /// middle of a read.
    func testReadingWhileWhatWaitedGoesInCountsOnce() throws {
        // Without a day, so that reading asks for the time zone.
        try save((0..<TypingLog.maxEntries).map { _ in entry("你好") })
        let keyboard = keyboardLog()
        try FileLock.holding(logFile) { for _ in 0..<5 { keyboard.record([TypedPiece(text: "你好")]) } }
        let reader = TypingLog(file: logFile, zone: { [unowned self] in
            if !tries.isEmpty {
                runTries()
                keyboard.record([TypedPiece(text: "你好")])
            }
            return zone
        }, now: { [unowned self] in clock })
        let before = reader.days
        XCTAssertTrue(tries.isEmpty, "it went in")
        XCTAssertEqual(before.map(\.entries), [TypingLog.maxEntries])
        XCTAssertEqual(reader.days.map(\.entries), [TypingLog.maxEntries + 6])
    }

    func testReadingWhileEntriesLeaveNeverCountsTwice() throws {
        try fill()
        let (logFile, clock) = (logFile, clock)
        let added = 40
        let isDone = expectation(description: "typed")
        DispatchQueue.global().async {
            let log = TypingLog(file: logFile, now: { clock })
            for _ in 0..<added { log.record([TypedPiece(text: "你好")]) }
            isDone.fulfill()
        }
        let reader = log
        let deadline = Date(timeIntervalSinceNow: 10)
        var last = TypingLog.maxEntries
        while last < TypingLog.maxEntries + added, Date() < deadline {
            let times = reader.days.reduce(0) { $0 + $1.entries }
            guard times >= last, times <= TypingLog.maxEntries + added else {
                XCTFail("\(times) after \(last)")
                break
            }
            last = times
        }
        wait(for: [isDone], timeout: 10)
        XCTAssertEqual(reader.days.reduce(0) { $0 + $1.entries }, TypingLog.maxEntries + added)
    }

    // MARK: - Totals of development builds

    func testTakesTheFirstTotalsThatIncludedTheLog() throws {
        try save([entry("明天见", day: "2026-01-31"), entry("你好", day: "2026-01-31")])
        try JSONEncoder().encode([TypingDay(day: "2026-01-30", characters: 40, entries: 9), TypingDay(day: "2026-01-31", characters: 11, entries: 4)]).write(to: totalsFile)
        try checkTaken(characters: 51, times: 13)
    }

    func testTakesTheTotalsOfWhatHadLeftTheLog() throws {
        let twice = entry("明天见", day: "2026-01-31")
        try save([twice, entry("你好", day: "2026-01-31")])
        let archive = EarlierTotals.Archive(
            days: [TypingDay(day: "2026-01-31", characters: 13, entries: 5)],
            moved: [.init(id: twice.id, day: "2026-01-31", characters: 3), .init(id: UUID(), day: "2026-01-31", characters: 4)]
        )
        try JSONEncoder().encode([archive]).write(to: totalsFile)
        try checkTaken(characters: 15, times: 6)
    }

    private func checkTaken(characters: Int, times: Int) throws {
        let earlier = try Data(contentsOf: totalsFile)
        XCTAssertEqual(stats.typed, .init(characters: characters, times: times))
        type("好的")
        XCTAssertFalse(FileManager.default.fileExists(atPath: totalsFile.path))
        XCTAssertEqual(stats.typed, .init(characters: characters + 2, times: times + 1))
        // It ended after saving, before deleting them.
        try earlier.write(to: totalsFile)
        XCTAssertEqual(stats.typed, .init(characters: characters + 2, times: times + 1))
        type("好的")
        XCTAssertEqual(stats.typed, .init(characters: characters + 4, times: times + 2), "once")
    }

    // MARK: -

    func testDeletingAnEntryFromBeforeTotalsInAnotherTimeZone() throws {
        try save([entry("明天见")])
        clock += 86_400
        type("好的呀")
        zone = TimeZone(secondsFromGMT: 14 * 3600)!
        XCTAssertEqual(log.days.map(\.day), ["2026-01-31", "2026-02-01"], "settled by the first save")
        let entry = try XCTUnwrap(log.entries.first { $0.text == "明天见" })
        XCTAssertTrue(log.remove(entry.id))
        XCTAssertEqual(log.days, [TypingDay(day: "2026-02-01", characters: 3, entries: 1)])
    }

    func testWritersTakeTurns() throws {
        let (logFile, clock) = (logFile, clock)
        try fill()
        DispatchQueue.concurrentPerform(iterations: 4) { @Sendable _ in
            var next: (() -> Void)?
            let log = TypingLog(file: logFile, now: { clock }, later: { next = $0 })
            for _ in 0..<5 { log.record([TypedPiece(text: "你好")]) }
            while let run = next {
                next = nil
                usleep(20_000)
                run()
            }
        }
        XCTAssertEqual(stats.typed, .init(characters: 940, times: 320))
        XCTAssertEqual(try savedTexts().count, TypingLog.maxEntries)

        let entry = try XCTUnwrap(log.entries.first)
        try FileLock.holding(logFile) {
            XCTAssertFalse(log.remove(entry.id), "says so when the other one is still writing")
        }
        XCTAssertTrue(log.remove(entry.id))
        XCTAssertEqual(stats.typed.times, 319)
    }

    func testTellsWhatAllTimeLeavesOut() {
        let saved = AppLanguage.override
        defer { AppLanguage.override = saved }
        for (language, history, total) in [(AppLanguage.zh, "历史", "累计"), (.en, "history", "All time")] {
            AppLanguage.override = language
            XCTAssertTrue(HomeStats.retention.contains(history) && HomeStats.retention.contains(total))
            for text in [HomeStats.retention, HomeStats.spokenRetention] { XCTAssertTrue(text.contains("\(HistoryEntry.maxKept)"), text) }
        }
    }

    func testDaysChangeAtLocalMidnight() {
        zone = TimeZone(secondsFromGMT: 8 * 3600)!
        clock = Date(timeIntervalSince1970: 1_769_875_199) // 23:59:59 there
        type("你好")
        XCTAssertEqual(log.days, [TypingDay(day: "2026-01-31", characters: 2, entries: 1)])
        XCTAssertEqual(stats.today, 2)
        clock += 1
        XCTAssertEqual(stats.today, 0)
        type("早上好")
        XCTAssertEqual(stats.today, 3)
        XCTAssertEqual(log.days.map(\.day), ["2026-01-31", "2026-02-01"])
        XCTAssertEqual(stats.total, 5)
        XCTAssertEqual(HomeStats(dictations: [dictation("再见", ago: 1)], typing: [], now: clock, zone: zone).today, 0)
    }

    func testDeletingTakesAnEntryOutOfItsOwnDay() throws {
        type("明天见")
        type("你好")
        let entry = try XCTUnwrap(log.entries.first { $0.text == "你好" })
        XCTAssertTrue(log.fix(entry.id, to: "你们好吗", lessons: [], corrections: nil, teaches: false))
        XCTAssertEqual(stats.total, 5, "a fix isn't typing")

        zone = TimeZone(secondsFromGMT: 14 * 3600)!
        XCTAssertTrue(log.remove(entry.id))
        XCTAssertTrue(log.remove(entry.id))
        XCTAssertEqual(log.days, [TypingDay(day: "2026-01-31", characters: 3, entries: 1)], "once, though it is the next day here")
    }

    func testClearingStartsFromZero() throws {
        try fill()
        type("明天见")
        try SharedContainer.clearTypingLog(logFile, earlierTotals: totalsFile)
        XCTAssertEqual(stats, HomeStats(dictations: [], typing: []))
        type("你好")
        XCTAssertEqual(stats.typed, .init(characters: 2, times: 1))
    }

    func testCountsOnlyWhatTheHistoryMayKeep() {
        var mayLog = false
        let recorder = TypedTextRecorder(history: nil, mayKeep: { false }, log: log, mayLog: { mayLog }, isSensitive: { $0.contains("密钥") })
        recorder.type("不记的内容", after: "")
        recorder.finish()
        mayLog = true
        recorder.type("服务器的密钥", after: "")
        recorder.finish()
        XCTAssertEqual(log.days, [])

        recorder.type("明天见吧", after: "")
        recorder.deleted()
        XCTAssertEqual(log.days, [], "not before it is finished")
        recorder.finish()
        XCTAssertEqual(stats.typed, .init(characters: 3, times: 1), "without what was deleted")

        let off = TypedTextRecorder(history: nil, mayKeep: { false }, log: nil, mayLog: { true }, isSensitive: { _ in false })
        off.type("你好", after: "")
        off.finish()
        XCTAssertEqual(stats.typed.times, 1, "Keep in History is off")
    }

    func testOnlyDictationSavesTime() {
        let dictated = [
            dictation(String(repeating: "字", count: 1_000)),
            dictation(String(repeating: "字", count: 500), ago: 86_400),
            dictation("没有插入", delivered: .failed),
        ]
        let typing = [TypingDay(day: "2026-01-30", characters: 4_000, entries: 40), TypingDay(day: "2026-01-31", characters: 200, entries: 3)]
        let stats = HomeStats(dictations: dictated, typing: typing, now: clock, zone: zone)
        XCTAssertEqual(stats.today, 1_200)
        XCTAssertEqual(stats.total, 5_700)
        XCTAssertEqual(stats.dictated, .init(characters: 1_500, times: 2))
        XCTAssertEqual(stats.typed, .init(characters: 4_200, times: 43))
        XCTAssertEqual(stats.savedMinutes, 30)
    }
}

extension TypingLog {
    /// Typed just now.
    func record(_ pieces: [TypedPiece]) {
        guard let generation = startGeneration() else { return XCTFail("no generation") }
        record(pieces, since: generation)
    }
}

extension TypedTextHistory {
    /// Typed just now.
    func record(_ text: String) {
        guard let generation = startGeneration() else { return XCTFail("no generation") }
        record(text, since: generation)
    }
}

extension TypedTextRecorder {
    /// Both steps of what `TypingModel` does.
    func type(_ text: String, after before: String) {
        willInsert(after: before)
        inserted(text)
    }
}
