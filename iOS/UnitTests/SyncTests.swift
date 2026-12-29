import CryptoKit
import Foundation
import Type4MeTransferCore
import XCTest

@MainActor
final class SyncTests: XCTestCase {
    private var root: URL!
    private var clock = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SyncTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    /// iCloud Keychain, as all the iPhones see it.
    private final class Keys: SyncKeyStore, @unchecked Sendable {
        var keys: [String: SymmetricKey] = [:]
        func all() throws -> [String: SymmetricKey] { keys }
        func add(_ key: SymmetricKey, id: String) throws { keys[id] = key }
        func removeAll() throws { keys = [:] }
    }

    private let keys = Keys()

    /// One iPhone of the user's.
    @MainActor
    private final class Phone {
        var local = SyncLocal()
        var loads: () throws -> Void = {}
        /// Settings this one can't take.
        var refuses: Set<String> = []
        private(set) var runner: SyncRunner!
        let stateFile: URL

        init(_ name: String, _ test: SyncTests, keys: SyncKeyStore? = nil, known: @escaping @Sendable () async -> Set<String>? = { [] }) {
            stateFile = test.root.appendingPathComponent("\(name).state")
            let cloud = test.root.appendingPathComponent("cloud")
            runner = SyncRunner(
                store: SyncStore(
                    load: { [unowned self] in
                        try loads()
                        return local
                    },
                    save: { [unowned self] old, new in
                        local = new
                        for key in refuses { local.settings[key] = old.settings[key] }
                    }
                ),
                folder: SyncDirectory(root: { cloud }, known: known),
                keys: keys ?? test.keys,
                device: { name },
                stateFile: stateFile,
                now: { [unowned test] in test.clock }
            )
        }

        @discardableResult
        func sync() async throws -> SyncRunner.Outcome { try await runner.sync() }
    }

    private var cloudFiles: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("cloud/Sync"), includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
    }

    private func pass(_ seconds: TimeInterval = 60) { clock += seconds }

    /// Until nothing changes any more.
    private func settle(_ phones: Phone...) async throws {
        for _ in 0..<2 {
            for phone in phones {
                pass(1)
                try await phone.sync()
            }
        }
    }

    private func pick(_ phrase: String, _ input: String = "ni", count: Int = 1) -> PickHistory.Entry {
        .init(input: input, syllables: phrase.map { _ in input }, phrase: phrase, count: count, isDeliberate: true, lastUsed: clock)
    }

    private func pair() async throws -> (Phone, Phone) {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.hotwords = ["GitHub", "Swift"]
        one.local.quickPhrases = ["谢谢"]
        one.local.picks = [pick("你好", count: 5)]
        try await settle(one, two)
        XCTAssertEqual(two.local.hotwords, one.local.hotwords)
        XCTAssertEqual(two.local.quickPhrases, ["谢谢"])
        XCTAssertEqual(two.local.picks, one.local.picks)
        return (one, two)
    }

    // MARK: - Joining

    func testJoiningAddsUpWithoutTakingAnythingAway() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.hotwords = ["GitHub", "Swift"]
        one.local.picks = [pick("你好", count: 5)]
        one.local.blocked = [.init(phrase: "坏词", blockedAt: clock)]
        two.local.hotwords = ["github", "Kotlin"]
        two.local.picks = [pick("你好", count: 2), pick("你们", count: 1)]
        try await settle(one, two)
        XCTAssertEqual(one.local.hotwords, ["GitHub", "Swift", "Kotlin"])
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Kotlin", "Swift"], "the order here stays")
        XCTAssertEqual(one.local.picks?.map(\.count), [5, 1], "the higher count, not the sum")
        XCTAssertEqual(Set(two.local.picks!.map(\.phrase)), ["你好", "你们"])
        XCTAssertEqual(two.local.blocked, one.local.blocked)
    }

    func testARestoredIPhoneDeletesNothing() async throws {
        let (one, two) = try await pair()
        // Its lists aren't in the backup, and neither is what they were.
        two.local = SyncLocal()
        try FileManager.default.removeItem(at: two.stateFile)
        try await settle(two, one)
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"])
        XCTAssertEqual(one.local.picks?.count, 1)

        // Only one list lost.
        two.local.picks = nil
        try await settle(two, one)
        XCTAssertEqual(two.local.picks, one.local.picks)
        XCTAssertEqual(one.local.picks?.count, 1)
    }

    func testWaitsForTheOthersBeforeJoining() async throws {
        let one = Phone("one", self), two = Phone("two", self)
        one.local.hotwords = ["GitHub"]
        try await one.sync()
        let file = try XCTUnwrap(cloudFiles.first)
        let placeholder = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
        try FileManager.default.moveItem(at: file, to: placeholder)
        do {
            try await two.sync()
            XCTFail("joined without what the other has")
        } catch { XCTAssertEqual(error as? SyncRunner.Failure, .waiting) }
        XCTAssertEqual(cloudFiles.count, 1)

        try FileManager.default.moveItem(at: placeholder, to: file)
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["GitHub"])
        try FileManager.default.moveItem(at: file, to: placeholder)
        let outcome = try await two.sync()
        XCTAssertEqual(outcome.pending, 1, "later on it doesn't wait")
        XCTAssertEqual(two.local.hotwords, ["GitHub"], "and what can't be read isn't deleted")
    }

    func testWhatCannotBeReadIsNotDeleted() async throws {
        let (one, two) = try await pair()
        two.local.hotwords = []
        two.loads = { throw CocoaError(.fileReadNoPermission) }
        do {
            try await two.sync()
            XCTFail("synced what it couldn't read")
        } catch { XCTAssertTrue(error is CocoaError) }
        try await one.sync()
        XCTAssertEqual(one.local.hotwords, ["GitHub", "Swift"])
    }

    // MARK: - What the user writes

    func testTheLastChangeWins() async throws {
        let (one, two) = try await pair()
        one.local.hotwords = ["GitHub"]
        pass()
        try await one.sync()
        two.local.hotwords = ["GitHub", "Swift UI", "Swift"]
        try await settle(two, one)
        XCTAssertEqual(one.local.hotwords, ["GitHub", "Swift UI"])
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift UI"])

        one.local.hotwords = ["GitHub", "Swift UI", "Swift"]
        try await settle(one, two)
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift UI", "Swift"], "added again after it was deleted")

        // Both at once: written differently here, deleted there a little later.
        one.local.hotwords = ["GITHUB", "Swift UI", "Swift"]
        two.local.hotwords = ["Swift UI", "Swift"]
        try await one.sync()
        pass()
        try await settle(two, one)
        XCTAssertEqual(one.local.hotwords, ["Swift UI", "Swift"])
        XCTAssertEqual(two.local.hotwords, ["Swift UI", "Swift"])

        one.local.quickPhrases = []
        try await settle(one, two)
        XCTAssertEqual(two.local.quickPhrases, [], "an empty list is one the user emptied")
    }

    func testWhatHasNoRoomIsNotDeletedElsewhere() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.quickPhrases = (0..<60).map { "甲\($0)" }
        two.local.quickPhrases = (0..<60).map { "乙\($0)" }
        try await settle(one, two)
        XCTAssertEqual(one.local.quickPhrases?.count, QuickPhrase.maxCount)
        XCTAssertEqual(two.local.quickPhrases?.count, QuickPhrase.maxCount)
        XCTAssertTrue(one.local.quickPhrases!.starts(with: (0..<60).map { "甲\($0)" }))
        XCTAssertTrue(two.local.quickPhrases!.starts(with: (0..<60).map { "乙\($0)" }))

        one.local.quickPhrases!.removeFirst(30)
        try await settle(one, two)
        XCTAssertEqual(one.local.quickPhrases?.count, 90)
        XCTAssertEqual(Set(one.local.quickPhrases!), Set(two.local.quickPhrases!))
    }

    // MARK: - What the keyboard learns

    func testDeletedLearningComesBackOnlyWhenUsedAgain() async throws {
        let (one, two) = try await pair()
        pass()
        one.local.picks = []
        try await settle(one, two)
        XCTAssertEqual(two.local.picks, [])

        pass()
        two.local.picks = [pick("你好")]
        try await settle(two, one)
        XCTAssertEqual(one.local.picks, two.local.picks)
        XCTAssertEqual(one.local.picks?.map(\.count), [1], "what it had before stays gone")

        // Used there after it was deleted here, before either knew.
        pass()
        one.local.picks = []
        try await one.sync()
        pass()
        two.local.picks = [pick("你好", count: 2)]
        try await settle(two, one)
        XCTAssertEqual(one.local.picks?.map(\.count), [2])
    }

    func testTakingBackAUseLowersItEverywhere() async throws {
        let (one, two) = try await pair()
        let before = one.local.picks![0]
        pass()
        one.local.picks = [pick("你好", count: 6)]
        try await settle(one, two)
        XCTAssertEqual(two.local.picks?[0].count, 6)
        pass()
        one.local.picks = [before]
        try await settle(one, two)
        XCTAssertEqual(two.local.picks, [before])
        XCTAssertEqual(one.local.picks, [before])

        // A deletion undone is as if it never happened.
        one.local.picks = []
        try await settle(one, two)
        one.local.picks = [before]
        try await settle(one, two)
        XCTAssertEqual(two.local.picks, [before])
    }

    func testClearingReachesTheOtherIPhones() async throws {
        let (one, two) = try await pair()
        pass()
        one.local.picks = nil
        one.local.clearedAt["learning"] = clock
        pass()
        two.local.picks!.append(pick("你们", count: 3))
        try await settle(one, two)
        try await settle(one, two)
        XCTAssertEqual(one.local.picks?.map(\.phrase), ["你们"])
        XCTAssertEqual(two.local.picks?.map(\.phrase), ["你们"])
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"], "the user's own lists stay")

        // One that joins afterwards keeps what it learned.
        let three = Phone("three", self)
        three.local.picks = [.init(input: "wo", syllables: ["wo", "wo"], phrase: "我们", count: 2, isDeliberate: true, lastUsed: clock - 100_000)]
        try await settle(three, one)
        XCTAssertEqual(Set(one.local.picks!.map(\.phrase)), ["你们", "我们"])
    }

    func testMakingRoomIsNotDeleting() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        func letters(_ number: Int) -> String { String(String(number).map { Character(UnicodeScalar(UInt8(ascii: "a") + $0.asciiValue! - 48)) }) }
        one.local.picks = (0..<PickHistory.maxEntries).map { pick("你好", letters($0 + 1_000), count: $0 == 0 ? 1 : 2) }
        try await settle(one, two)
        pass()
        one.local.picks!.removeFirst()
        one.local.picks!.append(pick("你好", "zz", count: 3))
        try await one.sync()
        let state = try state(one)
        XCTAssertEqual(state.content.picks.count, PickHistory.maxEntries)
        XCTAssertFalse(state.content.picks.values.contains { $0.entry == nil })
        try await two.sync()
        XCTAssertEqual(Set(two.local.picks!.map(\.input)), Set(one.local.picks!.map(\.input)))
    }

    func testTheSameLettersSplitTwoWaysSettle() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.picks = [.init(input: "xian", syllables: ["xi", "an"], phrase: "西安", count: 1, isDeliberate: true, lastUsed: clock)]
        two.local.picks = [.init(input: "xian", syllables: ["x", "ian"], phrase: "西安", count: 1, isDeliberate: true, lastUsed: clock)]
        try await settle(one, two)
        XCTAssertEqual(one.local.picks, two.local.picks)
    }

    // MARK: - Settings

    func testAnIPhoneThatJoinsTakesOverTheSettings() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.settings = ["keySounds": "0", "fuzzy": nil]
        two.local.settings = ["keySounds": "1", "fuzzy": "3"]
        try await settle(one, two)
        XCTAssertEqual(two.local.settings, ["keySounds": "0", "fuzzy": "3"])
        XCTAssertEqual(one.local.settings, two.local.settings)

        two.local.settings["keySounds"] = "1"
        try await settle(two, one)
        XCTAssertEqual(one.local.settings["keySounds"], "1", "chosen since")
        one.local.settings["keySounds"] = "0"
        try await one.sync()
        pass()
        two.local.settings["keySounds"] = "0"
        try await settle(two, one)
        XCTAssertEqual(one.local.settings["keySounds"], "0")
    }

    func testASettingNotKnownHereIsPassedOnAndLeftAlone() async throws {
        let (one, two, three) = (Phone("one", self), Phone("two", self), Phone("three", self))
        one.local.settings = ["future": "x", "cleanup": "mine"]
        two.local.settings = ["cleanup": "smart"]
        two.refuses = ["cleanup"]
        try await one.sync()
        pass()
        try await two.sync()
        XCTAssertEqual(try document("two").content.settings["future"]?.value, "x")
        XCTAssertNil(two.local.settings["future"])
        XCTAssertEqual(two.local.settings["cleanup"], "smart")
        three.local.settings = ["cleanup": nil]
        try await settle(two, one, three)
        XCTAssertEqual(one.local.settings["cleanup"], "mine", "not taking it isn't choosing another")
        XCTAssertEqual(three.local.settings["cleanup"], "mine")
    }

    private func state(_ phone: Phone) throws -> SyncState {
        try SyncEnvelope(Data(contentsOf: phone.stateFile), format: SyncState.format).open(SyncState.self, with: keys.keys)
    }

    private func file(_ device: String) -> URL { root.appendingPathComponent("cloud/Sync/\(device).json") }
    private func document(_ device: String) throws -> SyncDocument { try SyncDocument(Data(contentsOf: file(device)), keys: keys.keys) }

    /// Puts another iPhone's file there.
    private func put(_ device: String, _ content: SyncContent) throws {
        let key = try XCTUnwrap(keys.keys.first)
        try SyncDocument(device: device, savedAt: clock, key: key.key, content: content).sealed(with: key.value).write(to: file(device))
    }

    // MARK: - What leaves, and what comes in

    func testSensitiveContentSyncsSealed() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.hotwords = ["GitHub", "me@example.com"]
        one.local.quickPhrases = ["电话 13800138000", "谢谢"]
        one.local.services = [.init(kind: "llm", endpoint: .init(provider: "deepseek", fields: ["apiKey": "sk-secret"]))]
        try await settle(one, two)
        XCTAssertEqual(two.local.hotwords, one.local.hotwords)
        XCTAssertEqual(two.local.quickPhrases, one.local.quickPhrases)
        XCTAssertEqual(two.local.services, one.local.services)
        for file in cloudFiles + [one.stateFile] {
            let text = try String(contentsOf: file, encoding: .utf8)
            for secret in ["example.com", "13800138000", "谢谢", "sk-secret", "deepseek", "hotwords"] { XCTAssertFalse(text.contains(secret), secret) }
        }
    }

    func testMisfiledAndFutureEntriesAreNotTakenIn() async throws {
        let (_, two) = try await pair()
        var content = SyncContent()
        content.hotwords["wrong"] = SyncRecord(at: clock, entry: "Rust")
        content.hotwords[SyncContent.hash(["go"])] = SyncRecord(at: clock.addingTimeInterval(10 * 86_400), entry: "Go")
        content.hotwords[SyncContent.hash(["zig"])] = SyncRecord(at: clock, entry: "Zig")
        try put("edited", content)
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift", "Zig"])
    }

    func testAChangedFileIsNotTakenIn() async throws {
        let (one, two) = try await pair()
        one.local.hotwords!.append("Rust")
        try await one.sync()
        let data = try Data(contentsOf: file("one"))
        // Another iPhone's file under this one's name, and a date moved on.
        try Data(contentsOf: file("two")).write(to: file("one"))
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"])
        var header = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        header["savedAt"] = clock.timeIntervalSinceReferenceDate + 500
        try JSONSerialization.data(withJSONObject: header).write(to: file("one"))
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"])
        try data.write(to: file("one"))
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift", "Rust"])
    }

    // MARK: - Keys

    func testWaitsForTheKey() async throws {
        let one = Phone("one", self), late = Keys()
        one.local.hotwords = ["GitHub"]
        try await one.sync()
        let two = Phone("two", self, keys: late)
        two.local.hotwords = ["Swift"]
        do {
            try await two.sync()
            XCTFail("started over beside what is there")
        } catch { XCTAssertEqual(error as? SyncRunner.Failure, .needsKey) }
        XCTAssertTrue(late.keys.isEmpty)
        XCTAssertEqual(cloudFiles.count, 1)
        late.keys = keys.keys
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["Swift", "GitHub"])
    }

    func testTwoThatBeganAtOnceSettleOnOneKey() async throws {
        let other = Keys(), one = Phone("one", self), two = Phone("two", self, keys: other)
        one.local.hotwords = ["GitHub"]
        two.local.hotwords = ["Swift"]
        try await one.sync()
        let mine = file("one"), aside = root.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: mine, to: aside)
        try await two.sync()
        try FileManager.default.moveItem(at: aside, to: mine)
        let both = keys.keys.merging(other.keys) { first, _ in first }
        (keys.keys, other.keys) = (both, both)
        try await settle(one, two)
        XCTAssertEqual(Set(one.local.hotwords!), ["GitHub", "Swift"])
        XCTAssertEqual(Set(two.local.hotwords!), ["GitHub", "Swift"])
        XCTAssertEqual(try document("one").key, both.keys.min())
        XCTAssertEqual(try document("two").key, both.keys.min())
    }

    func testDeletedTextIsNotKeptInICloud() async throws {
        let (one, two) = try await pair()
        one.local.quickPhrases = []
        try await settle(one, two)
        for device in ["one", "two"] { XCTAssertTrue(try document(device).content.quickPhrases.values.allSatisfy { $0.entry == nil }) }
        pass(SyncMerge.memory / 2)
        try await settle(one, two)
        XCTAssertFalse(try state(one).content.quickPhrases.isEmpty)
        pass(SyncMerge.memory / 2 + 86_400)
        try await settle(one, two)
        XCTAssertTrue(try state(one).content.quickPhrases.isEmpty, "nor the mark that it was deleted, in the end")
    }

    func testDamagedAndNewerFilesAreLeftAlone() async throws {
        let (one, two) = try await pair()
        let damaged = root.appendingPathComponent("cloud/Sync/damaged.json"), newer = root.appendingPathComponent("cloud/Sync/newer.json")
        try Data("{".utf8).write(to: damaged)
        try Data(#"{"format":"type4me.sync","version":3}"#.utf8).write(to: newer)
        let outcome = try await two.sync()
        XCTAssertTrue(outcome.needsUpdate)
        XCTAssertEqual(two.local.hotwords, one.local.hotwords)
        XCTAssertTrue(FileManager.default.fileExists(atPath: damaged.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newer.path))

        let plain = file("plain")
        try Data(#"{"format":"type4me.sync","version":1,"device":"plain","savedAt":0,"content":{}}"#.utf8).write(to: plain)
        try await two.sync()
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.path), "a development build's, which wasn't sealed")

        let entry = #"{"hotwords":{"x":5,"\#(SyncContent.hash(["zig"]))":{"at":\#(clock.timeIntervalSinceReferenceDate),"entry":"Zig"}}}"#
        try put("part", JSONDecoder().decode(SyncContent.self, from: Data(entry.utf8)))
        try await two.sync()
        XCTAssertEqual(two.local.hotwords?.last, "Zig", "one bad entry doesn't cost the others")
    }

    // MARK: - Running

    func testNothingNewWritesNothing() async throws {
        let (one, two) = try await pair()
        try await settle(one, two)
        let before = try cloudFiles.map { try Data(contentsOf: $0) }
        pass(86_400)
        let outcome = try await one.sync()
        XCTAssertEqual(outcome, .init())
        try await two.sync()
        XCTAssertEqual(try cloudFiles.map { try Data(contentsOf: $0) }, before)

        pass(SyncRunner.maxAge)
        try await one.sync()
        XCTAssertNotEqual(try cloudFiles.map { try Data(contentsOf: $0) }, before, "says that it is still there")
    }

    func testAChangeDuringASyncIsNotLost() async throws {
        let (one, two) = try await pair()
        one.local.hotwords!.append("Rust")
        try await one.sync()
        var loads = 0
        two.loads = { [unowned two] in
            loads += 1
            if loads == 2 { two.local.hotwords!.append("Zig") }
        }
        try await two.sync()
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift", "Zig", "Rust"])
        try await one.sync()
        XCTAssertEqual(Set(one.local.hotwords!), Set(two.local.hotwords!))

        two.loads = { [unowned two] in two.local.hotwords!.append("词\(two.local.hotwords!.count)") }
        do {
            try await two.sync()
            XCTFail("saved over what was changing")
        } catch { XCTAssertEqual(error as? SyncRunner.Failure, .busy) }
    }

    func testStopsBetweenSavingHereAndICloud() async throws {
        let (one, two) = try await pair()
        one.local.hotwords = ["GitHub", "Rust"]
        // As if the app had ended before its file was written.
        let file = self.file("one"), before = try Data(contentsOf: file)
        try await one.sync()
        try before.write(to: file)
        try await settle(one, two)
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Rust"])
    }

    func testTurningOffTakesOnlyItsOwnFileAway() async throws {
        let (one, two) = try await pair()
        try await two.runner.leave()
        XCTAssertEqual(cloudFiles.map { $0.deletingPathExtension().lastPathComponent }, ["one"])
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: two.stateFile.path))
        try await two.runner.leave()

        two.local.hotwords = ["GitHub"]
        try await settle(two, one)
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"], "on again, it joins like a new one")

        try await one.runner.deleteEverything()
        XCTAssertEqual(cloudFiles.map(\.lastPathComponent), ["deleted.json"])
        XCTAssertTrue(keys.keys.isEmpty)
        XCTAssertEqual(one.local.hotwords, ["GitHub", "Swift"])
        do {
            try await two.sync()
            XCTFail("put back what was deleted")
        } catch { XCTAssertEqual(error as? SyncRunner.Failure, .deleted) }
        XCTAssertEqual(cloudFiles.map(\.lastPathComponent), ["deleted.json"])
        XCTAssertEqual(two.local.hotwords, ["GitHub", "Swift"], "what is on the iPhones stays")

        // Turned on again there, it starts anew.
        try await settle(two, one)
        XCTAssertEqual(cloudFiles.count, 3)
    }

    func testAnIPhoneGoneForLongNoLongerCounts() async throws {
        let (one, two) = try await pair()
        two.local.hotwords!.append("Zig")
        try await two.sync()
        for _ in 0..<4 {
            pass(40 * 86_400)
            try await one.sync()
        }
        XCTAssertEqual(one.local.hotwords, ["GitHub", "Swift", "Zig"])
        one.local.hotwords = ["GitHub"]
        try await one.sync()
        XCTAssertEqual(cloudFiles.count, 2)
        pass(30 * 86_400)
        try await one.sync()
        XCTAssertEqual(cloudFiles.count, 1, "what it deleted is in there")
        // It has been away too long to know what was deleted, and adds.
        try await settle(two, one)
        XCTAssertEqual(Set(one.local.hotwords!), ["GitHub", "Swift", "Zig"])

    }

    func testDeletingWaitsUntilAllIsKnown() async throws {
        let known = Known()
        let one = Phone("one", self, known: { known.names })
        one.local.hotwords = ["GitHub"]
        for names in [nil, ["one.json", "far.json"]] as [Set<String>?] {
            known.names = []
            try await one.sync()
            known.names = names
            do {
                try await one.runner.deleteEverything()
                XCTFail("said that everything is gone")
            } catch { XCTAssertEqual(error as? SyncRunner.Failure, .waiting) }
            XCTAssertFalse(keys.keys.isEmpty)
        }
        known.names = ["one.json"]
        try await one.runner.deleteEverything()
        XCTAssertEqual(cloudFiles.map(\.lastPathComponent), ["deleted.json"])
    }

    func testDoesNotJoinBeforeICloudHasAnswered() async throws {
        let known = Known()
        known.names = nil
        let one = Phone("one", self, known: { known.names })
        do {
            try await one.sync()
            XCTFail("joined without knowing what is there")
        } catch { XCTAssertEqual(error as? SyncRunner.Failure, .waiting) }
        XCTAssertEqual(cloudFiles, [])
    }

    private final class Known: @unchecked Sendable { var names: Set<String>? = [] }

    // MARK: - Damaged lists

    func testADamagedListDeletesNothing() async throws {
        let (one, two) = try await pair()
        // It began anew, and something was added before the next sync.
        pass()
        two.local.picks = [pick("你们")]
        two.local.hotwords = ["Zig"]
        two.local.restarted = [\SyncLocal.picks, \SyncLocal.hotwords]
        try await settle(two, one)
        XCTAssertEqual(Set(two.local.picks!.map(\.phrase)), ["你好", "你们"])
        XCTAssertEqual(Set(one.local.picks!.map(\.phrase)), ["你好", "你们"])
        XCTAssertEqual(Set(one.local.hotwords!), ["GitHub", "Swift", "Zig"])
    }

    // MARK: - History

    private func dictation(_ text: String, at date: Date) -> HistoryEntry { HistoryEntry(date: date, mode: .quick, rawText: text, finalText: text, delivered: .inserted) }
    private func typing(_ text: String, at date: Date) -> TypingLog.Entry { TypingLog.Entry(id: UUID(), date: date, pieces: [.init(text: text)]) }

    func testHistorySyncsAndClearingReachesAll() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.dictations = [dictation("乙", at: clock - 10), dictation("甲", at: clock - 500)]
        two.local.dictations = [dictation("丙", at: clock - 100)]
        one.local.typings = [typing("一", at: clock - 300)]
        two.local.typings = [typing("二", at: clock - 200)]
        try await settle(one, two)
        XCTAssertEqual(one.local.dictations?.map(\.finalText), ["乙", "丙", "甲"], "newest first")
        XCTAssertEqual(two.local.dictations, one.local.dictations)
        XCTAssertEqual(one.local.typings?.map(\.pieces.text), ["一", "二"], "oldest first")
        XCTAssertEqual(two.local.typings, one.local.typings)

        two.local.dictations!.removeAll { $0.finalText == "丙" }
        try await settle(two, one)
        XCTAssertEqual(one.local.dictations?.map(\.finalText), ["乙", "甲"])

        pass()
        one.local.dictations = []
        one.local.clearedAt["dictation"] = clock
        // Dictated before that, but not known there yet.
        two.local.dictations!.insert(dictation("丁", at: clock - 30), at: 0)
        pass()
        two.local.dictations!.insert(dictation("戊", at: clock), at: 0)
        try await settle(one, two)
        try await settle(one, two)
        XCTAssertEqual(one.local.dictations?.map(\.finalText), ["戊"])
        XCTAssertEqual(two.local.dictations?.map(\.finalText), ["戊"])
        XCTAssertEqual(two.local.typings?.count, 2, "cleared apart")
        for device in ["one", "two"] { XCTAssertEqual(try document(device).content.dictations.values.compactMap(\.entry).map(\.finalText), ["戊"]) }
    }

    func testOldHistoryLeavesWithoutBeingDeleted() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.dictations = (0..<HistoryEntry.maxKept).map { dictation("甲\($0)", at: clock - 10 - Double($0)) }
        two.local.dictations = (0..<50).map { dictation("乙\($0)", at: clock - 5 + Double($0) / 100) }
        one.local.typings = [typing("旧", at: clock - TypingLog.maxAge + 100), typing("新", at: clock - 100)]
        try await settle(one, two)
        XCTAssertEqual(one.local.dictations?.count, HistoryEntry.maxKept)
        XCTAssertEqual(one.local.dictations, two.local.dictations)
        XCTAssertEqual(one.local.dictations?.prefix(50).allSatisfy { $0.finalText.hasPrefix("乙") }, true)
        XCTAssertEqual(two.local.typings?.count, 2)

        pass(200)
        // As the log itself drops it.
        one.local.typings!.removeFirst()
        try await settle(one, two)
        XCTAssertEqual(two.local.typings?.map(\.pieces.text), ["新"])
        XCTAssertEqual(try state(one).content.typings.count, 1)
    }

    func testAListThatIsOffStaysOutOfIt() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.typings = [typing("一", at: clock)]
        two.local.off = [\SyncLocal.typings]
        try await settle(one, two)
        XCTAssertNil(two.local.typings)
        XCTAssertEqual(one.local.typings?.count, 1)
        two.local.off = []
        try await settle(two, one)
        XCTAssertEqual(two.local.typings, one.local.typings)
        two.local.off = [\SyncLocal.typings]
        two.local.typings = nil
        try await settle(two, one)
        XCTAssertEqual(one.local.typings?.count, 1)
    }

    // MARK: - Snippets, modes and services

    func testSnippetsModesAndServicesSync() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        let mode = ModeDefinition(id: UUID().uuidString, kind: .custom, name: "周报", prompt: "整理成周报", onKeyboard: true)
        one.local.snippets = [.init(trigger: "我的 邮箱", replacement: "me@example.com")]
        one.local.modes = [mode]
        one.local.services = [.init(kind: "asr", endpoint: .init(provider: "volcano", fields: ["accessKey": "a"]))]
        two.local.snippets = [.init(trigger: "我的邮箱", replacement: "other@example.com")]
        two.local.services = [.init(kind: "asr", endpoint: .init(provider: "soniox", fields: ["apiKey": "b"]))]
        try await settle(one, two)
        XCTAssertEqual(two.local.snippets?.map(\.replacement), one.local.snippets?.map(\.replacement), "one of the two, the same everywhere")
        XCTAssertEqual(two.local.modes, [mode])
        XCTAssertEqual(Set(one.local.services!.map(\.endpoint.provider)), ["volcano", "soniox"])

        one.local.services = one.local.services!.map { service in
            var service = service
            if service.endpoint.provider == "volcano" { service.endpoint.fields["accessKey"] = "new" }
            return service
        }
        two.local.modes = []
        try await settle(one, two)
        XCTAssertEqual(two.local.services?.first { $0.endpoint.provider == "volcano" }?.endpoint.fields["accessKey"], "new")
        XCTAssertEqual(one.local.modes, [])
    }

    // MARK: - Settings that decide what is sent

    func testJoiningKeepsPrivacyChoicesUnlessTheOthersAreStricter() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        let context = SharedSettings.Key.intelliSenseContext, history = SharedSettings.Key.keyboardKeepsHistory
        let cleanup = SharedSettings.Key.dictationCleanup, typing = SharedSettings.Key.keyboardTyping
        one.local.settings = [context: "1", history: "0", cleanup: "smart", typing: "1", "consent.ranking": "7", "consent.assist": "7"]
        two.local.settings = [context: "0", history: "1", cleanup: "raw", typing: "0", "consent.ranking": "0", "consent.assist": nil]
        try await settle(one, two)
        XCTAssertEqual(two.local.settings, [context: "0", history: "0", cleanup: "raw", typing: "0", "consent.ranking": "0", "consent.assist": "7"])
        XCTAssertEqual(one.local.settings[context], "1")

        // From here on, a choice counts everywhere.
        one.local.settings["consent.assist"] = "0"
        two.local.settings[context] = "1"
        try await settle(one, two)
        two.local.settings[context] = "0"
        one.local.settings[cleanup] = "raw"
        try await settle(two, one)
        XCTAssertEqual(one.local.settings[context], "0")
        XCTAssertEqual(two.local.settings["consent.assist"], "0")
        one.local.settings[cleanup] = "smart"
        try await settle(one, two)
        XCTAssertEqual(two.local.settings[cleanup], "smart")
    }

    func testAnEmptySettingIsAChoiceOnlyAfterJoining() async throws {
        let (one, two) = (Phone("one", self), Phone("two", self))
        one.local.settings = ["address": "上海"]
        two.local.settings = ["address": ""]
        try await settle(two, one)
        XCTAssertEqual(two.local.settings["address"], "上海")
        two.local.settings["address"] = ""
        try await settle(two, one)
        XCTAssertEqual(one.local.settings["address"], "")
    }

    // MARK: - What is on this iPhone

    /// The real files and settings, with a folder and defaults of their own.
    @MainActor
    private final class Device {
        let files: PreferenceStore
        let shared: UserDefaults
        let app: UserDefaults
        let folder: URL
        var hotwords: [String]? = []
        var services: [SyncService] = []
        var outside: [String: String] = [:]
        var clearedTraces = 0
        var forgotten: URL { folder.appendingPathComponent("forgotten") }
        var log: URL { folder.appendingPathComponent("log") }
        var cleanups: Set<String> = []
        private(set) var store: SyncStore!

        init(_ name: String, _ test: SyncTests) throws {
            folder = test.root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let suites = ["shared", "app"].map { "SyncTests.\(name).\($0).\(UUID().uuidString)" }
            (shared, app) = (UserDefaults(suiteName: suites[0])!, UserDefaults(suiteName: suites[1])!)
            files = PreferenceStore(
                picks: folder.appendingPathComponent("picks"), corrections: folder.appendingPathComponent("corrections"),
                phrases: folder.appendingPathComponent("phrases"), sentences: folder.appendingPathComponent("sentences"),
                blocked: folder.appendingPathComponent("blocked"), hotwords: { [] }, addHotwords: { _ in },
                quickPhrases: { [] }, setQuickPhrases: { _ in }, fuzzy: { nil }, setFuzzy: { _ in },
                now: { [unowned test] in test.clock }
            )
            test.addTeardownBlock { suites.forEach { UserDefaults().removePersistentDomain(forName: $0) } }
            func outside(_ key: String) -> SyncSettings.Outside {
                .init(read: { [unowned self] in self.outside[key] ?? "" }, write: { [unowned self] in self.outside[key] = $0 })
            }
            store = SyncStore(.init(
                files: files,
                forgotten: forgotten,
                log: log,
                settings: SyncSettings(
                    shared: shared, app: app,
                    hasCleanup: { [unowned self] in
                        if case .custom(let id) = $0 { return cleanups.contains(id) }
                        return true
                    },
                    context: ContextSync(defaults: shared, source: { nil }),
                    activeASR: outside("asr"), activeLLM: outside("llm"), contextSource: outside("context")
                ),
                vocabulary: { [unowned self] in
                    guard let hotwords else { throw CocoaError(.fileReadNoPermission) }
                    return (hotwords, [])
                },
                setVocabulary: { [unowned self] words, _ in hotwords = words },
                modes: { nil }, setModes: { _ in },
                services: { [unowned self] in services },
                setServices: { [unowned self] in services = $0 },
                dictations: { [] }, setDictations: { _ in },
                clearTraces: { [unowned self] in clearedTraces += 1 }
            ))
        }

        func runner(_ name: String, _ test: SyncTests) -> SyncRunner {
            let cloud = test.root.appendingPathComponent("cloud")
            return SyncRunner(store: store, folder: SyncDirectory(root: { cloud }), keys: test.keys, device: { name }, stateFile: test.root.appendingPathComponent("\(name).state"), now: { [unowned test] in test.clock })
        }
    }

    func testUnreadableIsNotMissing() throws {
        let device = try Device("one", self)
        XCTAssertNil(try device.store.load().picks)
        // A folder in its place exists and can't be read, like a locked file.
        try FileManager.default.createDirectory(at: device.files.picks!, withIntermediateDirectories: true)
        XCTAssertThrowsError(try device.store.load())
        try FileManager.default.removeItem(at: device.files.picks!)
        device.hotwords = nil
        XCTAssertThrowsError(try device.store.load())
    }

    func testOnlyWhatChangedIsWritten() throws {
        let device = try Device("one", self)
        try PrivateFile.write([pick("你好")], to: device.files.picks!)
        let before = try Data(contentsOf: device.files.picks!)
        let old = try device.store.load()
        var new = old
        new.corrections = []
        new.hotwords = ["Swift"]
        new.quickPhrases = ["谢谢"]
        try device.store.save(old, new)
        XCTAssertEqual(try Data(contentsOf: device.files.picks!), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.files.phrases!.path))
        XCTAssertEqual(try device.store.load(), new)
    }

    func testRealSettingsSync() async throws {
        let one = try Device("one", self), two = try Device("two", self)
        one.shared.set(true, forKey: SharedSettings.Key.keyboardTyping)
        one.shared.set(false, forKey: SharedSettings.Key.keySounds)
        one.shared.set(5, forKey: SharedSettings.Key.keyboardFuzzyPairs)
        one.app.set(CJKSpacingMode.allCases.last!.rawValue, forKey: CJKSpacingMode.storageKey)
        one.shared.set(false, forKey: SharedSettings.Key.keyboardKeepsTraces)
        for key in [SharedSettings.Key.keyboardKeepsHistory, SharedSettings.Key.keyboardKeepsTraces] { two.shared.set(true, forKey: key) }
        one.shared.set("北京", forKey: SharedSettings.Key.quickPhraseAddress)
        one.shared.set(AppLanguage.en.rawValue, forKey: AppLanguage.storageKey)
        one.app.set(30, forKey: SyncSettings.timeoutKey)
        one.outside = ["asr": "volcano", "llm": "deepseek"]
        one.app.set(["asr:volcano", "llm:deepseek:correction", TypingConsent.key(provider: "deepseek", baseURL: "https://a.example")], forKey: SyncSettings.consentKey)
        one.app.set([String](), forKey: SyncSettings.assistConsentKey)
        let first = one.runner("one", self), second = two.runner("two", self)
        _ = try await first.sync()
        pass()
        let outcome = try await second.sync()
        XCTAssertTrue(outcome.changed)
        XCTAssertEqual(two.shared.object(forKey: SharedSettings.Key.keyboardTyping) as? Bool, true)
        XCTAssertEqual(two.shared.object(forKey: SharedSettings.Key.keySounds) as? Bool, false)
        XCTAssertEqual(two.shared.object(forKey: SharedSettings.Key.keyboardFuzzyPairs) as? Int, 5)
        XCTAssertEqual(two.app.string(forKey: CJKSpacingMode.storageKey), CJKSpacingMode.allCases.last!.rawValue)
        XCTAssertNil(two.shared.object(forKey: SharedSettings.Key.keyHaptics), "never set, so it stays that way")
        XCTAssertEqual(two.clearedTraces, 1, "typing reports are off now")
        XCTAssertEqual(two.shared.string(forKey: SharedSettings.Key.quickPhraseAddress), "北京")
        XCTAssertEqual(two.shared.string(forKey: AppLanguage.storageKey), "en")
        XCTAssertEqual(two.app.object(forKey: SyncSettings.timeoutKey) as? Int, 30)
        XCTAssertEqual(two.outside["llm"], "deepseek")

        // Agreed to the same, for whichever service there is.
        let agreed = Set(two.app.stringArray(forKey: SyncSettings.consentKey) ?? [])
        XCTAssertTrue(DictationConsent.covers(agreed, ["asr:soniox", "llm:openai:correction"]))
        let key = TypingConsent.key(provider: "openai", baseURL: "https://b.example")
        XCTAssertNotNil(TypingConsent.standing(in: TypingConsent.carried(agreed, to: .service(key)), for: .service(key)))
        XCTAssertEqual(two.app.stringArray(forKey: SyncSettings.assistConsentKey), [])

        // Withdrawn there, and the language as the system has it again.
        two.app.set(agreed.filter { !TypingConsent.isOn([$0]) }.sorted(), forKey: SyncSettings.consentKey)
        two.shared.removeObject(forKey: AppLanguage.storageKey)
        pass()
        _ = try await second.sync()
        _ = try await first.sync()
        let left = Set(one.app.stringArray(forKey: SyncSettings.consentKey) ?? [])
        XCTAssertFalse(TypingConsent.isOn(left))
        XCTAssertTrue(DictationConsent.covers(left, ["asr:volcano", "llm:deepseek:correction"]))
        XCTAssertNil(one.shared.object(forKey: AppLanguage.storageKey))
    }

    func testAnUnchosenCleanupTakesTheOthers() async throws {
        let one = try Device("one", self), two = try Device("two", self)
        one.shared.set("raw", forKey: SharedSettings.Key.dictationCleanup)
        two.shared.set("smart", forKey: SharedSettings.Key.dictationCleanup)
        two.shared.set(true, forKey: SharedSettings.Key.dictationCleanupIsDefault)
        _ = try await two.runner("two", self).sync()
        pass()
        _ = try await one.runner("one", self).sync()
        pass()
        _ = try await two.runner("two", self).sync()
        XCTAssertEqual(one.shared.string(forKey: SharedSettings.Key.dictationCleanup), "raw")
        XCTAssertEqual(two.shared.string(forKey: SharedSettings.Key.dictationCleanup), "raw")
    }

    func testTheTypingLogTakesPart() async throws {
        let one = try Device("one", self), two = try Device("two", self)
        let (first, second) = (one.runner("one", self), two.runner("two", self))
        let mine = typing("一", at: clock - 20), other = typing("二", at: clock - 10)
        for device in [one, two] { device.shared.set(true, forKey: SharedSettings.Key.keyboardKeepsHistory) }
        try PrivateFile.write([mine], to: one.log)
        try PrivateFile.write([other], to: two.log)
        _ = try await first.sync()
        pass()
        _ = try await second.sync()
        XCTAssertEqual(try two.store.load().typings?.map(\.pieces.text), ["一", "二"])
        pass()
        _ = try await first.sync()

        // Cleared on one, with its totals and reports on the other too.
        pass()
        try FileManager.default.removeItem(at: one.log)
        one.shared.set(clock, forKey: ClearedPart.typing.storageKey)
        pass()
        _ = try await first.sync()
        _ = try await second.sync()
        XCTAssertEqual(try two.store.load().typings, [])
        XCTAssertEqual(two.clearedTraces, 1)
        XCTAssertTrue(TypingLog(file: two.log, now: { self.clock }).days.isEmpty)
        _ = try await second.sync()
        XCTAssertEqual(two.clearedTraces, 1)
    }

    func testADamagedFileIsNotAnEmptyOne() async throws {
        let one = try Device("one", self), two = try Device("two", self)
        let (first, second) = (one.runner("one", self), two.runner("two", self))
        try PrivateFile.write([pick("你好")], to: one.files.picks!)
        _ = try await first.sync()
        _ = try await second.sync()
        // The keyboard finds it damaged and goes on with an empty one.
        try Data("{".utf8).write(to: two.files.picks!)
        PrivateFile<PickHistory.Entry>(two.files.picks!).update { $0.append(self.pick("你们")) }
        XCTAssertTrue(try two.store.load().restarted.contains(\SyncLocal.picks))
        pass()
        _ = try await second.sync()
        XCTAssertFalse(try two.store.load().restarted.contains(\SyncLocal.picks))
        _ = try await first.sync()
        XCTAssertEqual(Set(try PrivateFile<PickHistory.Entry>.read(one.files.picks!).map(\.phrase)), ["你好", "你们"])
    }

    func testAModeThatIsNotHereIsNotApplied() async throws {
        let one = try Device("one", self), two = try Device("two", self)
        let mode = UUID()
        one.shared.set(mode.uuidString, forKey: SharedSettings.Key.dictationCleanup)
        one.cleanups = [mode.uuidString]
        let first = one.runner("one", self), second = two.runner("two", self)
        _ = try await first.sync()
        for _ in 0..<2 {
            pass()
            let outcome = try await second.sync()
            XCTAssertFalse(outcome.changed)
        }
        XCTAssertNil(two.shared.object(forKey: SharedSettings.Key.dictationCleanup))
        pass()
        let outcome = try await first.sync()
        XCTAssertFalse(outcome.changed)
        XCTAssertEqual(one.shared.string(forKey: SharedSettings.Key.dictationCleanup), mode.uuidString)
    }

    func testAClearFromBeforeJoiningStaysHere() async throws {
        let one = Phone("one", self), two = Phone("two", self)
        one.local.picks = [pick("你好")]
        try await one.sync()
        pass()
        two.local.clearedAt["learning"] = clock
        pass()
        try await settle(two, one)
        XCTAssertEqual(one.local.picks?.count, 1)
        pass()
        two.local.clearedAt["learning"] = clock
        two.local.picks = nil
        try await settle(two, one)
        XCTAssertEqual(one.local.picks ?? [], [])
    }
}
