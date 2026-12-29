import Type4MeTransferCore
import XCTest

/// "Record in Keyboard": recognition without the app.
@MainActor
final class KeyboardDictationTests: XCTestCase {
    // MARK: - Fallback

    func testAFailureGoesToTheAppOnlyWhenItCanTakeOver() {
        XCTAssertEqual(KeyboardRunPolicy.next(text: "好", error: nil, canHandOver: true), .use(isPartial: false))
        XCTAssertEqual(KeyboardRunPolicy.next(text: "", error: nil, canHandOver: true), .fail, "silence stays silence")
        XCTAssertEqual(KeyboardRunPolicy.next(text: "前半", error: "x", canHandOver: true), .handOver)
        XCTAssertEqual(KeyboardRunPolicy.next(text: "前半", error: "x", canHandOver: false), .use(isPartial: true))
        XCTAssertEqual(KeyboardRunPolicy.next(text: "", error: "x", canHandOver: false), .fail)
    }

    func testAFailedMicrophoneKeepsWhatWasRecorded() {
        XCTAssertEqual(KeyboardRunPolicy.afterCaptureFailure(chunks: 3, appReady: true), .finish)
        XCTAssertEqual(KeyboardRunPolicy.afterCaptureFailure(chunks: 0, appReady: true), .useApp)
        XCTAssertEqual(KeyboardRunPolicy.afterCaptureFailure(chunks: 0, appReady: false), .fail)
    }

    // MARK: - Whether the microphone hears yet

    func testARunIsReadyOnlyOnceItsOwnMicrophoneIsOpen() {
        let start = Date(timeIntervalSince1970: 0)
        var mic = MicrophoneReadiness()
        mic.begin(.keyboard)
        mic.appRecords(level: 0.5, at: start)
        XCTAssertFalse(mic.isOpen, "the app only recognizes here")
        mic.keyboardOpened(at: start + 1)
        mic.keyboardOpened(at: start + 2)
        XCTAssertTrue(mic.isOpen)
        XCTAssertEqual(mic.since, start + 1)

        // Its microphone fails, and the app's has to open first.
        mic.begin(.takeOver)
        mic.appRecords(level: 0, at: start + 3)
        XCTAssertFalse(mic.isOpen, "the state from before")
        XCTAssertNotNil(mic.since, "what was said until then stays on screen")
        mic.appRecords(level: 0.1, at: start + 4)
        XCTAssertTrue(mic.isOpen)
        XCTAssertEqual(mic.since, start + 1, "the same recording")

        mic.begin(.app)
        XCTAssertNil(mic.since, "a new run")
        mic.appRecords(level: 0, at: start + 9)
        XCTAssertEqual(mic.since, start + 9)
    }

    func testBatchRecordingsAreCappedForMemory() {
        XCTAssertNil(KeyboardRunPolicy.recordingLimit(isStreaming: true, service: nil))
        XCTAssertEqual(KeyboardRunPolicy.recordingLimit(isStreaming: true, service: 900), 900)
        XCTAssertEqual(KeyboardRunPolicy.recordingLimit(isStreaming: false, service: nil), 300)
        XCTAssertEqual(KeyboardRunPolicy.recordingLimit(isStreaming: false, service: 900), 300)
        XCTAssertEqual(KeyboardRunPolicy.recordingLimit(isStreaming: false, service: 60), 60)
        XCTAssertFalse(KeyboardRunPolicy.isLowOnMemory(availableMB: 0), "unknown in the simulator")
        XCTAssertTrue(KeyboardRunPolicy.isLowOnMemory(availableMB: 10))
    }

    // MARK: - Setup

    func testTheKeyboardGetsKeysOnlyWithTheSwitchAndConsent() {
        let asr = Type4MeTransferPayload.Endpoint(provider: "deepgram", fields: ["apiKey": "key"])
        func setup(enabled: Bool = true, consented: Bool = true, asr: Type4MeTransferPayload.Endpoint?) -> KeyboardSetup? {
            KeyboardSetup.allowed(enabled: enabled, consented: consented, asr: asr) {
                KeyboardSetup(asr: $0, textOutput: .init(cjkSpacing: nil, trailingPunctuation: nil, cornerQuotes: nil), asrUID: "id")
            }
        }
        XCTAssertEqual(setup(asr: asr)?.asr, asr)
        XCTAssertNil(setup(enabled: false, asr: asr))
        XCTAssertNil(setup(consented: false, asr: asr))
        XCTAssertNil(setup(asr: nil))
        XCTAssertNil(setup(asr: .init(provider: "deepgram", fields: [:])), "no usable service")
    }

    // MARK: - Inbox

    func testInboxHandsOverOnceInOrderAndKeepsTheNewest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<(KeyboardInbox.limit + 2) {
            let item = KeyboardInbox.Item(hotword: "\(index)")
            XCTAssertTrue(KeyboardInbox.add(item, in: directory, at: start.addingTimeInterval(Double(index))))
        }
        let entry = HistoryEntry(mode: .quick, rawText: "原话", finalText: "结果", delivered: .inserted)
        XCTAssertTrue(KeyboardInbox.add(.init(entry: entry), in: directory, at: start.addingTimeInterval(1_000)))

        let items = KeyboardInbox.drain(in: directory)

        XCTAssertEqual(items.count, KeyboardInbox.limit)
        XCTAssertEqual(items.first?.hotword, "3")
        XCTAssertEqual(items.last?.entry?.finalText, "结果")
        XCTAssertTrue(KeyboardInbox.drain(in: directory).isEmpty)
    }

    func testInboxCarriesWhatBecameOfAnEntry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        KeyboardInbox.add(.init(delivery: .init(entryID: id, outcome: .copied)), in: directory)
        let items = KeyboardInbox.drain(in: directory)
        XCTAssertEqual(items.map(\.delivery), [.init(entryID: id, outcome: .copied)])
        XCTAssertNil(try JSONDecoder().decode(KeyboardInbox.Item.self, from: Data(#"{"hotword":"x"}"#.utf8)).delivery)
    }
}
