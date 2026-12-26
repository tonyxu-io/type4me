import XCTest

/// Acceptance: a short press dictates, a long one is a command, letting go of
/// either keeps recording, and sliding left drops it.
final class MicPressTests: XCTestCase {
    func testHowLongTheMicIsHeldPicksTheMode() {
        for (held, expected) in [(0, VoiceMode.dictation), (0.349, .dictation), (0.35, .command), (4, .command)] as [(TimeInterval, VoiceMode)] {
            var press = MicPress()
            XCTAssertEqual(press.release(after: held), .record(expected), "\(held)")
        }
    }

    func testItTurnsIntoACommandOnceWhileHeld() {
        var press = MicPress()
        XCTAssertFalse(press.hold(for: 0.349))
        XCTAssertEqual(press.mode, .dictation)
        XCTAssertTrue(press.hold(for: 0.35))
        XCTAssertFalse(press.hold(for: 0.5), "the phone taps back only once")
        XCTAssertEqual(press.mode, .command)
        XCTAssertEqual(press.release(after: 0.1), .record(.command), "what was shown stays")
    }

    func testSlidingLeftCancelsAndSlidingBackKeepsRecording() {
        var press = MicPress()
        XCTAssertFalse(press.move(by: -69))
        XCTAssertTrue(press.move(by: -70))
        XCTAssertFalse(press.move(by: -90), "already there")
        var cancelled = press
        XCTAssertEqual(cancelled.release(after: 1), .cancel)
        XCTAssertTrue(press.move(by: -69))
        XCTAssertEqual(press.release(after: 1), .record(.command))

        var right = MicPress()
        XCTAssertFalse(right.move(by: 200))
        XCTAssertEqual(right.release(after: 0.1), .record(.dictation))
    }
}
