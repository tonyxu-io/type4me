import XCTest

final class CommandQueueTests: XCTestCase {
    private var queue: CommandQueue!
    private let now = Date(timeIntervalSince1970: 1_798_222_740)

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        queue = CommandQueue(directory: directory)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: queue.directory)
    }

    private var files: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: queue.directory.path) }
    }

    private func command(_ kind: KeyboardCommand.Kind, age: TimeInterval) -> KeyboardCommand {
        KeyboardCommand(kind: kind, sentAt: now.addingTimeInterval(-age))
    }

    /// As versions before `ping.json` named them, one file for each.
    private func addAsBefore(_ command: KeyboardCommand) throws {
        let stamp = String(format: "%013.0f", command.sentAt.timeIntervalSince1970 * 1000)
        try DictationChannel.encoder.encode(command).write(to: queue.directory.appendingPathComponent("\(stamp)-\(command.id.uuidString).json"))
    }

    func testAnyNumberOfAppearancesLeavesOnePing() throws {
        let pings = (0..<200).map { command(.ping, age: Double(200 - $0) * 0.01) }
        for ping in pings { XCTAssertTrue(queue.add(ping)) }
        XCTAssertEqual(try files.count, 1)
        let drained = queue.drain(now: now)
        XCTAssertEqual(drained.commands.map(\.id), [pings[199].id], "the one the keyboard waits for")
        XCTAssertEqual(drained.expired.count, 0)
        XCTAssertEqual(try files.count, 0)
    }

    func testOtherCommandsAllArriveInOrder() {
        let sent = [command(.start, age: 3), command(.stop, age: 2), command(.delivered, age: 1)]
        for command in sent.reversed() { XCTAssertTrue(queue.add(command)) }
        XCTAssertTrue(queue.add(command(.ping, age: 0)))
        XCTAssertEqual(queue.drain(now: now).commands.map(\.kind), [.start, .stop, .delivered, .ping])
    }

    func testARecordingGivenUpWhileTheAppWasAwayNeverStarts() {
        let old = UUID(), new = UUID()
        for (kind, id, age) in [(KeyboardCommand.Kind.start, old, 5.0), (.cancel, old, 3), (.start, new, 1)] {
            XCTAssertTrue(queue.add(KeyboardCommand(kind: kind, requestID: id, sentAt: now.addingTimeInterval(-age))))
        }
        let commands = queue.drain(now: now).commands
        XCTAssertEqual(commands.map(\.kind), [.cancel, .start])
        XCTAssertEqual(commands.last?.requestID, new)
    }

    func testExpiresAtTwentySeconds() {
        XCTAssertTrue(queue.add(command(.start, age: 19)))
        XCTAssertTrue(queue.add(command(.stop, age: 20)))
        let drained = queue.drain(now: now)
        XCTAssertEqual(drained.commands.map(\.kind), [.start])
        XCTAssertEqual(drained.expired.map(\.kind), [.stop])
    }

    func testAFloodOfExpiredPingsIsNotLogged() throws {
        for age in 100..<400 { try addAsBefore(command(.ping, age: Double(age))) }
        let drained = queue.drain(now: now)
        XCTAssertEqual(drained.commands.count, 0)
        XCTAssertEqual(drained.expired.count, 300)
        XCTAssertNil(drained.expiredSummary(now: now))
        XCTAssertEqual(try files.count, 0)
    }

    func testOtherExpiredCommandsShareOneLine() throws {
        for (kind, age) in [(.start, 90), (.stop, 60), (.ping, 300), (.start, 30)] as [(KeyboardCommand.Kind, Double)] {
            try addAsBefore(command(kind, age: age))
        }
        let summary = try XCTUnwrap(queue.drain(now: now).expiredSummary(now: now))
        XCTAssertTrue(summary.contains("start×2 stop×1"), summary)
        XCTAssertTrue(summary.contains("90s"), "the ping is older but doesn't count: \(summary)")
    }

    func testTheKeyboardSweepsOnlyWhatExpired() throws {
        for age in 20..<120 { try addAsBefore(command(.ping, age: Double(age))) }
        XCTAssertTrue(queue.add(command(.start, age: 19)))
        XCTAssertTrue(queue.add(command(.ping, age: 0)))
        XCTAssertEqual(queue.sweep(now: now), 100)
        XCTAssertEqual(queue.sweep(now: now), 0)
        XCTAssertEqual(queue.drain(now: now).commands.map(\.kind), [.start, .ping])
    }

    func testAnUnreadableCommandDoesNotBlockTheRest() throws {
        try Data("{".utf8).write(to: queue.directory.appendingPathComponent("0000000000001-broken.json"))
        XCTAssertTrue(queue.add(command(.start, age: 1)))
        XCTAssertEqual(queue.drain(now: now).commands.map(\.kind), [.start])
        XCTAssertEqual(try files.count, 0)
    }
}
