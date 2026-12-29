import Foundation
import Type4MeIntelliSenseCore

/// One recording going through a speech service, in the app or in the
/// keyboard. The recording is kept until the text is in: when the connection
/// breaks, a new one gets all of it again, as on the Mac.
@MainActor
final class SpeechRun {
    struct Service {
        var makeClient: @Sendable () -> any SpeechRecognizer
        /// False when the whole recording is uploaded at the end.
        var isStreaming: Bool
        /// Its "final" only ends a sentence, so one from before the last
        /// words doesn't mean that all of them are in.
        var marksEverySentenceFinal = false
    }

    /// How long the service may stay silent after the audio has ended.
    struct Limits {
        /// Until the client has taken all audio, then until its last result.
        var audioEnd: TimeInterval
        var final: TimeInterval
        /// After a final result that may only end a sentence.
        var settle: TimeInterval = 1
        /// For another connection to open.
        var connect: TimeInterval = 5
        /// For a recording that is sent all at once.
        var replay: TimeInterval = 8
        /// For everything, however busy the service is.
        var total: TimeInterval = 35
        static let maxReplayWait: TimeInterval = 120

        /// Allow three text model requests (including a translation correction),
        /// a second listen without hotwords and delivery.
        static func resultLimit(isStreaming: Bool, replaysAudio: Bool = false) -> TimeInterval {
            let recognition = standard(isStreaming: isStreaming).total
            return (replaysAudio ? max(maxReplayWait, recognition) : recognition) + 45 + DictationText.retryTimeout + withoutHotwords.total
        }

        /// The user is already waiting, so this one gets little time.
        static let withoutHotwords = Limits(audioEnd: 5, final: 2, connect: 3, replay: 5, total: 6)

        static func standard(isStreaming: Bool) -> Limits {
            isStreaming
                ? Limits(audioEnd: 3, final: 2)
                : Limits(audioEnd: BatchASRHTTP.requestTimeout + 5, final: 5, total: BatchASRHTTP.requestTimeout + 10)
        }
    }

    struct Outcome: Equatable {
        /// What was recognized; with an `error`, possibly only a part of it.
        var text: String
        /// nil when the service worked, also when it heard nothing.
        var error: String?
    }

    /// The transcript so far.
    var onText: ((String) -> Void)?
    /// Probably all of the text, though the service doesn't say so and may
    /// still add to it. Comes up to `settle` before `finish` returns.
    var onLikelyEnd: ((String) -> Void)?
    var log: ((String) -> Void)?

    /// One connection and what came of it.
    @MainActor
    private final class Attempt {
        let client: any SpeechRecognizer
        let isReplay: Bool
        /// Wakes the pump when there is more audio, or no more to come.
        let wake: AsyncStream<Void>.Continuation
        let wakes: AsyncStream<Void>
        var pump: Task<Void, Never>?
        var reader: Task<Void, Never>?
        var transcript = ""
        var isConnected = false
        var sentAllAt: ContinuousClock.Instant?
        var audioEnded = false
        var hasNewsSinceEnd = false
        var latestIsFinal = false

        init(client: any SpeechRecognizer, isReplay: Bool) {
            self.client = client
            self.isReplay = isReplay
            (wakes, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        }

        func close() {
            wake.finish()
            pump?.cancel()
            reader?.cancel()
            let client = client
            Task { await client.disconnect() }
        }
    }

    private let service: Service
    private let limits: Limits
    private let maxReplaySeconds: TimeInterval
    /// The recording was made before this run started.
    private let replaysAudio: Bool
    private let input: AsyncStream<Data>.Continuation
    private let inputStream: AsyncStream<Data>
    private var intake: Task<Void, Never>?
    private var connect: ((any SpeechRecognizer) async throws -> Void)?
    private var setup: (config: any ASRProviderConfig, options: ASRRequestOptions)?
    private var secondListen: SpeechRun?

    private var recording: [Data] = []
    /// Chunks no longer in `recording`, once it got too long to send again.
    private var dropped = 0
    private var bytes = 0
    private var hasSpeech = false
    private var inputEnded = false

    private var attempt: Attempt?
    private var restart: Task<Void, Never>?
    private var retries = 0
    private var retriesLeft: Int
    /// The most that earlier connections recognized.
    private var best = ""
    private var shown = ""
    private var failure: String?
    private var isSettled = false
    /// Counts up with everything that happens; `finish` waits for it.
    private var news = 0
    private var newsSignal: AsyncStream<Void>.Continuation?

    /// `maxReplaySeconds` is how much audio is kept to be sent again; a
    /// longer recording goes on without that safety net. 32 KB a second.
    init(service: Service, replaysAudio: Bool = false, maxReplaySeconds: TimeInterval = 600, limits: Limits? = nil) {
        self.service = service
        self.replaysAudio = replaysAudio
        self.maxReplaySeconds = maxReplaySeconds
        self.limits = limits ?? .standard(isStreaming: service.isStreaming)
        retriesLeft = service.isStreaming ? 3 : 1
        (inputStream, input) = AsyncStream<Data>.makeStream()
    }

    func start(config: any ASRProviderConfig, options: ASRRequestOptions) {
        setup = (config, options)
        connect = { try await $0.connect(config: config, options: options) }
        let stream = inputStream
        intake = Task { [weak self] in
            for await chunk in stream { self?.take(chunk) }
            self?.inputEnded = true
            self?.attempt?.wake.yield()
        }
        begin()
    }

    /// Safe to call from the capture queue; the order is kept.
    nonisolated func send(_ pcm: Data) {
        input.yield(pcm)
    }

    /// Ends the audio and waits for the last result.
    func finish() async -> Outcome {
        input.finish()
        await intake?.value
        if service.isStreaming { retriesLeft = 2 }
        if failure != nil, connect != nil, canReplay, service.isStreaming, !Task.isCancelled {
            // It gave up while recording; the network may be back.
            log?(L("识别连接断开过，录完后再试一次", "The speech connection was lost earlier; trying again now"))
            retriesLeft = 1
            failure = nil
            begin()
        }
        // A saved recording can take a service a while to get through.
        let total = replaysAudio ? max(limits.total, min(Limits.maxReplayWait, limits.total + seconds)) : limits.total
        let deadline = ContinuousClock.now + .seconds(total)
        while !isSettled, failure == nil, !Task.isCancelled {
            let left = (deadline - .now) / .seconds(1)
            guard left > 0 else {
                failure = Self.noResponse
                break
            }
            let seen = news
            await waitForNews(min(patience, left))
            if news == seen, left > patience { stalled() }
        }
        // A replay that heard nothing cannot confirm an earlier partial.
        let usingPartial = !best.isEmpty && attempt?.transcript.isEmpty == true
        var outcome = Outcome(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            error: isSettled && !usingPartial ? nil : failure ?? Self.noResponse
        )
        if outcome.error == nil, !Task.isCancelled, let heard = await heardWithoutHotwords(insteadOf: outcome.text) {
            outcome.text = heard
        }
        cancel()
        return outcome
    }

    /// Longer recordings hardly ever come out as nothing but hotwords.
    private static let maxSecondListen: TimeInterval = 10

    /// Services lean towards hotwords, so far that a short 为什么为什么 can
    /// become a name from the list. When there is nothing but hotwords, the
    /// recording is recognized again without them; nil when that agrees or
    /// doesn't work.
    private func heardWithoutHotwords(insteadOf text: String) async -> String? {
        guard let setup, connect != nil, canReplay, seconds <= Self.maxSecondListen, !recording.isEmpty else { return nil }
        let hotwords = TranscriptGrounding.hotwordsMakingUp(text, hotwords: setup.options.hotwords)
        guard !hotwords.isEmpty else { return nil }
        var options = setup.options
        options.hotwords = []
        options.boostingTableID = nil
        // Some services allow one connection at a time.
        attempt?.close()
        attempt = nil
        let run = SpeechRun(service: service, limits: .withoutHotwords)
        secondListen = run
        run.start(config: setup.config, options: options)
        recording.forEach(run.send)
        let second = await run.finish()
        guard second.error == nil, !second.text.isEmpty else { return nil }
        // The benefit of the doubt goes to the hotword, which the user added
        // because it is often misheard.
        guard !hotwords.allSatisfy({ TranscriptGrounding.soundsLike($0, in: second.text, minimum: 0.5) }) else { return nil }
        log?(L("识别结果只有热词，不带热词重新识别后读音不同，已用后者", "Only hotwords were recognized, but without them it sounded different, so that was used"))
        return second.text
    }

    func cancel() {
        connect = nil
        secondListen?.cancel()
        onText = nil
        onLikelyEnd = nil
        input.finish()
        intake?.cancel()
        restart?.cancel()
        attempt?.close()
        attempt = nil
        recording = []
        if !isSettled, failure == nil {
            failure = Self.noResponse
            note()
        }
    }

    // MARK: - Audio

    private var canReplay: Bool { dropped == 0 && seconds <= maxReplaySeconds }
    private var seconds: TimeInterval { TimeInterval(bytes) / TimeInterval(KeyboardAudio.sampleRate * 2) }
    /// About -35 dBFS: louder than a quiet room.
    nonisolated static let speechLevel: Float = 0.3

    private func take(_ pcm: Data) {
        recording.append(pcm)
        bytes += pcm.count
        if !hasSpeech { hasSpeech = KeyboardAudio.level(of: pcm) > Self.speechLevel }
        if failure != nil { dropUnusedAudio() }
        attempt?.wake.yield()
    }

    /// After giving up: `finish` tries a streaming service once more, and
    /// nothing else reads it again.
    private func dropUnusedAudio() {
        guard !service.isStreaming || !canReplay else { return }
        dropped += recording.count
        recording = []
    }

    private func chunk(_ index: Int) -> Data? {
        let position = index - dropped
        return recording.indices.contains(position) ? recording[position] : nil
    }

    private func sent(_ count: Int, on attempt: Attempt) {
        guard attempt === self.attempt else { return }
        note()
        guard !canReplay else { return }
        recording.removeFirst(min(count - dropped, recording.count))
        dropped = count
    }

    // MARK: - Connections

    private func begin() {
        guard let connect else { return }
        let attempt = Attempt(client: service.makeClient(), isReplay: replaysAudio || retries > 0)
        self.attempt = attempt
        attempt.wake.yield()
        let client = attempt.client
        attempt.pump = Task { [weak self] in
            do {
                try Task.checkCancellation()
                try await connect(client)
                let events = await client.events
                guard attempt === self?.attempt else { return }
                attempt.isConnected = true
                self?.note()
                self?.read(events, of: attempt)
                // Audio recorded while connecting is waiting here.
                var next = 0
                for await _ in attempt.wakes {
                    while attempt === self?.attempt, let chunk = self?.chunk(next) {
                        try await client.sendAudio(chunk)
                        next += 1
                        self?.sent(next, on: attempt)
                    }
                    if self?.inputEnded ?? true { break }
                }
                guard !Task.isCancelled, attempt === self?.attempt else { return }
                attempt.sentAllAt = .now
                // Batch services upload and transcribe here.
                try await client.endAudio()
                guard attempt === self?.attempt else { return }
                attempt.audioEnded = true
                self?.note()
            } catch {
                self?.broke(
                    attempt, L("识别服务出错：\(error.localizedDescription)", "The speech service failed: \(error.localizedDescription)"),
                    cause: error
                )
            }
        }
    }

    private func read(_ events: AsyncStream<RecognitionEvent>, of attempt: Attempt) {
        guard attempt === self.attempt else { return }
        attempt.reader = Task { [weak self] in
            for await event in events {
                guard let self, attempt === self.attempt, !self.isSettled else { return }
                switch event {
                case .transcript(let latest): self.heard(latest, on: attempt)
                case .error(let error): self.broke(attempt, error.localizedDescription, cause: error)
                case .completed: self.completed(attempt)
                case .ready, .sessionReady: break
                }
            }
            self?.completed(attempt)
        }
    }

    private func heard(_ latest: RecognitionTranscript, on attempt: Attempt) {
        let text = latest.displayText
        guard !ASRRecognitionMode.isBatchRecordingPlaceholder(text) else { return }
        // A blank interim frame keeps the text; a blank final batch result
        // clears it.
        if !text.isEmpty || (!service.isStreaming && latest.isFinal) { attempt.transcript = text }
        // A new connection starts over, so the text on screen waits for it
        // to catch up.
        if !text.isEmpty, text.count >= best.count, text != shown {
            shown = text
            onText?(text)
        }
        // A sentence can already be queued when the pump sends the last chunk.
        let afterEnd = attempt.sentAllAt.map { latest.emitTime >= $0 } ?? false
        attempt.latestIsFinal = latest.isFinal && afterEnd
        if afterEnd, !text.isEmpty || latest.isFinal { attempt.hasNewsSinceEnd = true }
        if attempt.latestIsFinal {
            if service.marksEverySentenceFinal {
                let likely = attempt.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !likely.isEmpty { onLikelyEnd?(likely) }
            } else {
                isSettled = true
            }
        }
        note()
    }

    private func completed(_ attempt: Attempt) {
        guard attempt === self.attempt, !isSettled else { return }
        if attempt.sentAllAt != nil {
            isSettled = true
            note()
        } else {
            // Several clients report a lost connection this way.
            broke(attempt, L("识别服务中途断开", "The speech service disconnected"), cause: nil)
        }
    }

    private func broke(_ attempt: Attempt, _ message: String, cause: Error?) {
        guard attempt === self.attempt, !isSettled else { return }
        if service.isStreaming, attempt.transcript.count > best.count { best = attempt.transcript }
        attempt.close()
        self.attempt = nil
        defer { note() }
        guard canReplay, retriesLeft > 0, service.isStreaming || Self.isQuickNetworkFailure(cause, since: attempt.sentAllAt) else {
            failure = message
            dropUnusedAudio()
            return
        }
        retriesLeft -= 1
        retries += 1
        let wait = [0, 0.5, 2][min(retries - 1, 2)]
        log?(L("\(message)，重新连接并补发录音（第 \(retries) 次）", "\(message); reconnecting and sending the recording again (retry \(retries))"))
        restart = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            self?.begin()
        }
    }

    /// Uploading again is worth it only when the first try can't have cost
    /// the user a long wait.
    private static func isQuickNetworkFailure(_ error: Error?, since start: ContinuousClock.Instant?) -> Bool {
        if let start, ContinuousClock.now - start > .seconds(5) { return false }
        guard let code = (error as? URLError)?.code else { return false }
        return [.networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(code)
    }

    // MARK: - Waiting for the end

    private static var noResponse: String { L("识别服务没有回应", "The speech service didn't respond") }

    private var text: String {
        guard let attempt else { return best }
        if !service.isStreaming { return attempt.latestIsFinal ? attempt.transcript : "" }
        if isSettled, !attempt.transcript.isEmpty { return attempt.transcript }
        return attempt.transcript.count >= best.count ? attempt.transcript : best
    }

    private var patience: TimeInterval {
        guard let attempt else { return limits.connect }
        guard service.isStreaming else { return attempt.audioEnded ? limits.final : limits.audioEnd }
        if attempt.isReplay, !attempt.isConnected { return limits.connect }
        if attempt.latestIsFinal { return attempt.isReplay ? limits.settle * 1.5 : limits.settle }
        if attempt.isReplay { return limits.replay + min(12, seconds / 10) }
        return attempt.audioEnded ? limits.final : limits.audioEnd
    }

    /// Nothing happened for as long as it may take.
    private func stalled() {
        guard let attempt else {
            failure = failure ?? Self.noResponse
            return
        }
        if !attempt.audioEnded, !attempt.latestIsFinal {
            broke(attempt, Self.noResponse, cause: nil)
        } else if !attempt.hasNewsSinceEnd, hasSpeech, service.isStreaming {
            // Not a word since the audio ended: the connection may be dead.
            if retries == 0 {
                broke(attempt, Self.noResponse, cause: nil)
            } else {
                failure = Self.noResponse
            }
        } else if !service.isStreaming {
            failure = Self.noResponse
        } else {
            isSettled = true
        }
    }

    private func note() {
        news += 1
        newsSignal?.yield()
    }

    private func waitForNews(_ limit: TimeInterval) async {
        let (stream, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        newsSignal = signal
        let timer = Task {
            try? await Task.sleep(for: .seconds(limit))
            signal.finish()
        }
        for await _ in stream { break }
        timer.cancel()
        newsSignal = nil
    }
}
