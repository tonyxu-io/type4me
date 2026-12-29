import XCTest

/// From audio to the recognized text, against services that break.
@MainActor
final class SpeechRunTests: XCTestCase {
    func testStreamingShowsTextAsItComesAndKeepsAudioFromBeforeTheConnection() async {
        let client = FakeClient(connectDelay: 0.1, onEnd: [.transcript(.make("你好世界", isFinal: true)), .completed])
        let run = SpeechRun(service: .init(makeClient: { client }, isStreaming: true))
        var shown: [String] = []
        run.onText = { shown.append($0) }
        run.start(config: FakeConfig(), options: ASRRequestOptions(hotwords: ["Type4Me"]))
        run.send(Data([1]))
        run.send(Data([2]))

        let outcome = await run.finish()

        XCTAssertEqual(outcome, .init(text: "你好世界", error: nil))
        XCTAssertEqual(shown, ["你好世界"])
        let received = await client.received
        XCTAssertEqual(received, [Data([1]), Data([2])])
        let hotwords = await client.hotwords
        XCTAssertEqual(hotwords, ["Type4Me"])
    }

    // MARK: - Hotwords

    private func listen(_ heard: [String], hotwords: [String] = ["LinkedIn"], isStreaming: Bool = true) async -> (text: String, clients: [FakeClient]) {
        let clients = heard.map { FakeClient(onEnd: $0.isEmpty ? [.error(FakeError())] : [.transcript(.make($0, isFinal: true)), .completed]) }
        let queue = Queue(clients)
        let run = SpeechRun(service: .init(makeClient: { queue.next() }, isStreaming: isStreaming))
        run.start(config: FakeConfig(), options: ASRRequestOptions(hotwords: hotwords))
        run.send(Data([1]))
        run.send(Data([2]))
        let outcome = await run.finish()
        XCTAssertNil(outcome.error)
        return (outcome.text, clients)
    }

    func testAHotwordThatWasNotSaidGivesWayToWhatWas() async {
        for isStreaming in [true, false] {
            let (text, clients) = await listen(["LinkedIn", "为什么为什么"], isStreaming: isStreaming)
            XCTAssertEqual(text, "为什么为什么")
            let hotwords = await clients[1].hotwords
            XCTAssertEqual(hotwords, [])
            let audio = await clients[1].received
            XCTAssertEqual(audio, [Data([1]), Data([2])])
        }
    }

    func testAHotwordThatWasSaidIsKept() async {
        for second in ["LinkedIn", "linked in", "领克定"] {
            let (text, _) = await listen(["LinkedIn", second])
            XCTAssertEqual(text, "LinkedIn", second)
        }
    }

    func testAHotwordIsKeptWhenTheSecondListenFails() async {
        let (text, _) = await listen(["LinkedIn", "", "", "", ""])
        XCTAssertEqual(text, "LinkedIn")
    }

    func testOtherWordsAreRecognizedOnce() async {
        let (text, clients) = await listen(["打开 LinkedIn", "unused"])
        XCTAssertEqual(text, "打开 LinkedIn")
        let audio = await clients[1].received
        XCTAssertEqual(audio, [])
    }

    func testBatchUsesOnlyTheFinalResult() async {
        let placeholder = RecognitionEvent.transcript(.make("录音中 · 结束后识别", isFinal: false))
        let good = await outcome(FakeClient(onEnd: [placeholder, .transcript(.make("完整结果", isFinal: true)), .completed]), isStreaming: false)
        XCTAssertEqual(good, .init(text: "完整结果", error: nil))

        let silent = await outcome(FakeClient(onEnd: [placeholder, .completed]), isStreaming: false)
        XCTAssertEqual(silent, .init(text: "", error: nil), "nothing heard isn't an error")

        let interrupted = await outcome(
            FakeClient(onAudio: [.transcript(.make("未完成", isFinal: false))], endError: FakeError()), isStreaming: false
        )
        XCTAssertEqual(interrupted.text, "")
        XCTAssertNotNil(interrupted.error)

        let stalled = await outcome(FakeClient(), isStreaming: false, limits: .quick)
        XCTAssertNotNil(stalled.error, "a missing response isn't a silent recording")
    }

    func testAnErrorKeepsWhatWasAlreadyRecognized() async {
        let client = FakeClient(onAudio: [.transcript(.make("前半句", isFinal: false))], endError: FakeError())
        let result = await outcome(client, isStreaming: true)
        XCTAssertEqual(result.text, "前半句")
        XCTAssertNotNil(result.error)
    }

    func testAServiceThatCannotBeReachedIsAnError() async {
        let result = await outcome(FakeClient(connectError: FakeError()), isStreaming: true)
        XCTAssertEqual(result.text, "")
        XCTAssertNotNil(result.error)
    }

    func testAServiceThatNeverAnswersIsAnError() async {
        let client = FakeClient(connectDelay: 30)
        let result = await outcome(client, isStreaming: true, limits: .quick)
        XCTAssertEqual(result.text, "")
        XCTAssertNotNil(result.error)
    }

    func testFinishingACancelledRecordingDoesNotReconnect() async {
        let service = FakeService(words: ["你好"])
        let run = SpeechRun(service: .init(makeClient: { service.open() }, isStreaming: true))
        run.start(config: FakeConfig(), options: ASRRequestOptions())
        run.send(FakeService.audio(0))
        run.cancel()
        let result = await run.finish()
        XCTAssertNotNil(result.error)
        XCTAssertEqual(service.connections, 1)
    }

    private func outcome(_ client: FakeClient, isStreaming: Bool, limits: SpeechRun.Limits? = nil) async -> SpeechRun.Outcome {
        let run = SpeechRun(service: .init(makeClient: { client }, isStreaming: isStreaming), limits: limits)
        run.start(config: FakeConfig(), options: ASRRequestOptions())
        run.send(Data([1]))
        return await run.finish()
    }

    // MARK: - All the words

    /// Sentence finals come all the time from some services. One from before
    /// the last words must not end the wait for them.
    func testWordsAfterTheLastSentenceFinalAreKept() async {
        let service = FakeService(words: ["今天", "开会。", "明天", "休息"], answerDelay: 0.2)
        let result = await service.dictate(marksEverySentenceFinal: true)
        XCTAssertEqual(result, .init(text: "今天开会。明天休息", error: nil))
        XCTAssertEqual(service.connections, 1)
    }

    func testAQueuedFinalFromBeforeStopDoesNotHideTheLastWords() async {
        let queued = RecognitionTranscript.make("第一句。", isFinal: true)
        let client = FakeClient(onEnd: [.transcript(.make("第一句。还有。", isFinal: true))], queued: queued)
        let result = await outcome(client, isStreaming: true)
        XCTAssertEqual(result, .init(text: "第一句。还有。", error: nil))
    }

    func testAFinalResultEndsTheWaitAtOnceWhenItIsTheLastOne() async {
        let service = FakeService(words: ["今天", "开会。"], completes: false)
        let started = ContinuousClock.now
        let result = await service.dictate(limits: .init(audioEnd: 5, final: 5))
        XCTAssertEqual(result.text, "今天开会。")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
    }

    // MARK: - The text model starts early

    /// A sentence final that may be the last is worked on while the service
    /// is still waited for.
    func testTheTextIsReadyWhenTheWaitIsOver() async {
        var times: [Bool: Duration] = [:]
        for isEarly in [false, true] {
            let service = FakeService(words: ["今天", "开会。"], completes: false)
            var requests = 0
            let text = EarlyStart { raw, _ in
                requests += 1
                try? await Task.sleep(for: .milliseconds(600))
                return raw + "！"
            }
            let began = ContinuousClock.now
            let heard = await service.dictate(marksEverySentenceFinal: true, onLikelyEnd: { if isEarly { text.begin($0) } })
            let result = await text.finish(heard.text) { _ in }
            times[isEarly] = began.duration(to: .now)
            XCTAssertEqual(result, "今天开会。！")
            XCTAssertEqual(requests, 1)
        }
        let (usual, early) = (times[false]! / .milliseconds(1), times[true]! / .milliseconds(1))
        print(String(format: "benchmark done to text: %.0f ms, %.0f ms with the text model started early", usual, early))
        XCTAssertLessThan(early, usual - 300)
    }

    func testWorkOnATextThatWentOnIsThrownAway() async throws {
        var worked: [String] = [], said: [String] = []
        let text = EarlyStart(pause: .milliseconds(20)) { raw, log in
            worked.append(raw)
            log(raw)
            return raw
        }
        text.begin("今天。")
        try await Task.sleep(for: .milliseconds(80))
        let result = await text.finish("今天。开会。") { said.append($0) }
        XCTAssertEqual(result, "今天。开会。")
        XCTAssertEqual(worked, ["今天。", "今天。开会。"])
        XCTAssertEqual(said, ["今天。开会。"], "as if it had never begun")
    }

    func testFinishingDuringThePauseDoesNotSendAnotherRequest() async throws {
        var worked: [String] = []
        let text = EarlyStart(pause: .milliseconds(20)) { raw, log in
            worked.append(raw)
            log(raw)
            return raw
        }
        text.begin("今天。")
        text.cancel()
        text.begin("明天。")
        var said: [String] = []
        let result = await text.finish("明天。") { said.append($0) }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(result, "明天。")
        XCTAssertEqual(worked, ["明天。"])
        XCTAssertEqual(said, ["明天。"])
    }

    func testOnlyTheLastOfSeveralSentencesIsWorkedOnAndNotTooOften() async throws {
        var worked: [String] = []
        let text = EarlyStart(pause: .milliseconds(40)) { raw, _ in worked.append(raw) }
        for raw in ["一。", "一。二。", "一。二。三。"] { text.begin(raw) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(worked, ["一。二。三。"])
        for raw in ["四。", "五。", "六。"] {
            text.begin(raw)
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(worked, ["一。二。三。", "四。"], "each may cost money")
        text.begin("七。")
        text.cancel()
    }

    func testOnlyAFinalFromAfterTheAudioCountsAsALikelyEnd() async {
        var ends: [String] = []
        _ = await FakeService(words: ["今天", "开会。", "明天", "休息"]).dictate(marksEverySentenceFinal: true, onLikelyEnd: { ends.append($0) })
        XCTAssertEqual(ends, ["今天开会。明天休息"])
        ends = []
        _ = await FakeService(words: ["今天", "开会。"]).dictate(onLikelyEnd: { ends.append($0) })
        XCTAssertEqual(ends, [], "it is over at once")
    }

    // MARK: - Lost connections

    func testALostConnectionStartsOverWithTheWholeRecording() async {
        for loss in [FakeService.Loss.completed, .error, .send] {
            let service = FakeService(words: ["今天", "开会。", "明天", "休息"], losses: [loss])
            let result = await service.dictate(marksEverySentenceFinal: true)
            XCTAssertEqual(result, .init(text: "今天开会。明天休息", error: nil), "\(loss)")
            XCTAssertEqual(service.connections, 2, "\(loss)")
        }
    }

    func testTheTextOnScreenNeverGetsShorterWhileStartingOver() async {
        let service = FakeService(words: ["今天", "开会。", "明天", "休息"], losses: [.error])
        var shown: [String] = []
        _ = await service.dictate(marksEverySentenceFinal: true, onText: { shown.append($0) })
        XCTAssertEqual(shown.map(\.count), shown.map(\.count).sorted())
        XCTAssertEqual(shown.last, "今天开会。明天休息")
    }

    func testAConnectionThatGoesSilentIsReplaced() async {
        let service = FakeService(words: ["今天", "开会。", "明天", "休息"], losses: [.silence])
        let result = await service.dictate(marksEverySentenceFinal: true, limits: .quick)
        XCTAssertEqual(result, .init(text: "今天开会。明天休息", error: nil))
        XCTAssertEqual(service.connections, 2)
    }

    func testASilentReplayDoesNotPassOffAPartialAsComplete() async {
        let service = FakeService(words: ["今天", "开会。", "明天"], losses: [.silence, .silence])
        let result = await service.dictate(marksEverySentenceFinal: true, limits: .quick)
        XCTAssertEqual(result.text, "今天开会。")
        XCTAssertNotNil(result.error)
        XCTAssertEqual(service.connections, 2)
    }

    func testAnEmptyReplayCannotConfirmAnEarlierPartial() async {
        let first = FakeClient(onAudio: [.transcript(.make("前半句", isFinal: false))], endError: FakeError())
        let clients = Queue([first, FakeClient(onEnd: [.completed])])
        let run = SpeechRun(service: .init(makeClient: { clients.next() }, isStreaming: true))
        run.start(config: FakeConfig(), options: ASRRequestOptions())
        run.send(FakeService.audio(0))
        let result = await run.finish()
        XCTAssertEqual(result.text, "前半句")
        XCTAssertNotNil(result.error)
    }

    func testWhatWasRecognizedStaysWhenEveryConnectionFails() async {
        let service = FakeService(words: ["今天", "开会。", "明天", "休息"], losses: Array(repeating: .error, count: 20))
        let result = await service.dictate(marksEverySentenceFinal: true)
        XCTAssertEqual(result.text, "今天开会。")
        XCTAssertNotNil(result.error)
        XCTAssertLessThan(service.connections, 8, "it gives up")
    }

    /// The keyboard has little memory, so only so much audio is kept.
    func testARecordingTooLongToKeepIsNotSentAgain() async {
        let service = FakeService(words: ["今天", "开会。", "明天", "休息"], losses: [.error])
        let result = await service.dictate(marksEverySentenceFinal: true, maxReplaySeconds: 0)
        XCTAssertEqual(result.text, "今天开会。")
        XCTAssertNotNil(result.error)
        XCTAssertEqual(service.connections, 1)
    }

    /// Each upload costs money and up to a minute.
    func testABatchUploadIsRepeatedOnlyAfterAQuickNetworkFailure() async {
        let network = FakeClient(endError: URLError(.networkConnectionLost))
        let good = FakeClient(onEnd: [.transcript(.make("完整结果", isFinal: true)), .completed])
        let clients = Queue([network, good])
        let run = SpeechRun(service: .init(makeClient: { clients.next() }, isStreaming: false))
        run.start(config: FakeConfig(), options: ASRRequestOptions())
        run.send(Data([1]))
        let result = await run.finish()
        XCTAssertEqual(result, .init(text: "完整结果", error: nil))
        let received = await good.received
        XCTAssertEqual(received, [Data([1])])

        let slow = await outcome(FakeClient(endError: URLError(.timedOut)), isStreaming: false)
        XCTAssertNotNil(slow.error)
    }

    func testWarmUpContactsOnlyTheOrigin() throws {
        let request = try XCTUnwrap(ChatClient.warmUpRequest("https://user:pass@example.org:8443/key/v1?token=value#fragment"))
        XCTAssertEqual(request.url?.absoluteString, "https://example.org:8443/")
        XCTAssertEqual(request.httpMethod, "HEAD")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(ChatClient.warmUpRequest("file:///example"))
    }

    func testTheTextModelIsContactedAgainOnlyWhenTheConnectionMayHaveClosed() {
        let warmUp = TextModelWarmUp()
        let now = ContinuousClock.now
        XCTAssertTrue(warmUp.isDue("https://a.example", at: now))
        XCTAssertFalse(warmUp.isDue("https://a.example", at: now + .seconds(20)))
        XCTAssertTrue(warmUp.isDue("https://b.example", at: now + .seconds(21)))
        XCTAssertTrue(warmUp.isDue("https://b.example", at: now + .seconds(60)))
    }
}

private extension SpeechRun.Limits {
    static let quick = Self(audioEnd: 0.2, final: 0.2, settle: 0.1, connect: 0.2, replay: 0.4)
}

/// Hears one word per chunk, and really only the ones it was sent.
private final class FakeService: @unchecked Sendable {
    enum Loss { case completed, error, send, silence }

    /// Loud enough to count as speech; the first sample numbers the word.
    static func audio(_ index: Int) -> Data {
        var samples = [Int16](repeating: 12_000, count: 160)
        samples[0] = Int16(index)
        return samples.withUnsafeBytes { Data($0) }
    }

    let words: [String]
    let answerDelay: Double
    let completes: Bool
    private let lock = NSLock()
    private var losses: [Loss]
    private var opened = 0
    var connections: Int { lock.withLock { opened } }

    /// Each of the first connections is lost after two words.
    init(words: [String], losses: [Loss] = [], answerDelay: Double = 0, completes: Bool = true) {
        self.words = words
        self.losses = losses
        self.answerDelay = answerDelay
        self.completes = completes
    }

    func open() -> any SpeechRecognizer {
        let loss: Loss? = lock.withLock {
            opened += 1
            return losses.isEmpty ? nil : losses.removeFirst()
        }
        return Client(service: self, loss: loss)
    }

    @MainActor
    func dictate(
        marksEverySentenceFinal: Bool = false, maxReplaySeconds: TimeInterval = 600, limits: SpeechRun.Limits? = nil,
        onLikelyEnd: ((String) -> Void)? = nil, onText: ((String) -> Void)? = nil
    ) async -> SpeechRun.Outcome {
        let run = SpeechRun(
            service: .init(makeClient: { self.open() }, isStreaming: true, marksEverySentenceFinal: marksEverySentenceFinal),
            maxReplaySeconds: maxReplaySeconds, limits: limits
        )
        run.onText = onText
        run.onLikelyEnd = onLikelyEnd
        run.start(config: FakeConfig(), options: ASRRequestOptions())
        for index in words.indices {
            run.send(Self.audio(index))
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await run.finish()
    }

    private actor Client: SpeechRecognizer {
        let service: FakeService
        let loss: Loss?
        let events: AsyncStream<RecognitionEvent>
        private let continuation: AsyncStream<RecognitionEvent>.Continuation
        private var heard: [String] = []

        init(service: FakeService, loss: Loss?) {
            self.service = service
            self.loss = loss
            (events, continuation) = AsyncStream<RecognitionEvent>.makeStream()
        }

        func connect(config: any ASRProviderConfig, options: ASRRequestOptions) async throws {}

        func sendAudio(_ data: Data) async throws {
            if heard.count == 2, let loss {
                switch loss {
                case .completed: continuation.yield(.completed)
                case .error: continuation.yield(.error(FakeError()))
                case .send: throw FakeError()
                case .silence: break
                }
                return
            }
            heard.append(service.words[Int(data[0])])
            let text = heard.joined()
            // The last sentence is still being worked out when the audio ends.
            if heard.count < service.words.count { continuation.yield(.transcript(.make(text, isFinal: text.hasSuffix("。")))) }
        }

        func endAudio() async throws {
            guard loss == nil || heard.count < 2 else { return }
            let text = heard.joined()
            let service = service, continuation = continuation
            Task {
                try? await Task.sleep(for: .seconds(service.answerDelay))
                continuation.yield(.transcript(.make(text, isFinal: true)))
                if service.completes { continuation.yield(.completed) }
            }
        }

        func disconnect() async { continuation.finish() }
    }
}

private final class Queue: @unchecked Sendable {
    private var clients: [FakeClient]
    private let lock = NSLock()
    init(_ clients: [FakeClient]) { self.clients = clients }
    func next() -> FakeClient { lock.withLock { clients.removeFirst() } }
}

private struct FakeError: LocalizedError {
    var errorDescription: String? { "broken" }
}

private struct FakeConfig: ASRProviderConfig {
    static let provider = ASRProvider.custom
    static let displayName = "Fake"
    static let credentialFields: [CredentialField] = []
    init() {}
    init?(credentials: [String: String]) {}
    func toCredentials() -> [String: String] { [:] }
    var isValid: Bool { true }
}

private extension RecognitionTranscript {
    static func make(_ text: String, isFinal: Bool) -> RecognitionTranscript {
        RecognitionTranscript(confirmedSegments: [], partialText: "", authoritativeText: text, isFinal: isFinal)
    }
}

private actor FakeClient: SpeechRecognizer {
    private let connectDelay: Double
    private let connectError: (any Error)?
    private let onAudio: [RecognitionEvent]
    private let onEnd: [RecognitionEvent]
    private let endError: (any Error)?
    private let queued: RecognitionTranscript?
    private let stream: AsyncStream<RecognitionEvent>
    private let continuation: AsyncStream<RecognitionEvent>.Continuation
    private(set) var received: [Data] = []
    private(set) var hotwords: [String] = []

    init(
        connectDelay: Double = 0, connectError: (any Error)? = nil,
        onAudio: [RecognitionEvent] = [], onEnd: [RecognitionEvent] = [], endError: (any Error)? = nil,
        queued: RecognitionTranscript? = nil
    ) {
        self.connectDelay = connectDelay
        self.connectError = connectError
        self.onAudio = onAudio
        self.onEnd = onEnd
        self.endError = endError
        self.queued = queued
        (stream, continuation) = AsyncStream<RecognitionEvent>.makeStream()
    }

    var events: AsyncStream<RecognitionEvent> { stream }

    func connect(config: any ASRProviderConfig, options: ASRRequestOptions) async throws {
        hotwords = options.hotwords
        if connectDelay > 0 { try await Task.sleep(for: .seconds(connectDelay)) }
        if let connectError { throw connectError }
    }

    func sendAudio(_ data: Data) async throws {
        received.append(data)
        onAudio.forEach { continuation.yield($0) }
        // Lets the reader see them before the audio ends.
        try await Task.sleep(for: .milliseconds(20))
    }

    func endAudio() async throws {
        if let endError { throw endError }
        if let queued { continuation.yield(.transcript(queued)) }
        for event in onEnd {
            if case .transcript(var transcript) = event {
                transcript.emitTime = .now
                continuation.yield(.transcript(transcript))
            } else {
                continuation.yield(event)
            }
        }
    }

    func disconnect() async { continuation.finish() }
}
