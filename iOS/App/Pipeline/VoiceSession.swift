import AVFoundation
import Foundation
import UIKit

/// Owns the voice session and runs every dictation the keyboard asks for.
///
/// Lives on the main actor. Audio buffers arrive on the capture queue and are
/// handed over through an `AsyncStream` so their order is preserved.
@MainActor
final class VoiceSession: ObservableObject {
    enum Status: Equatable {
        case off
        case idle
        case recording
        case processing
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var expiresAt: Date?
    @Published private(set) var liveText = ""
    @Published private(set) var lastError: String?

    let history: HistoryStore
    let log: DiagnosticsLog
    /// Input level for the Home orb; read per frame, never published.
    let meter = AudioLevelMeter()

    private let keeper = AudioSessionKeeper()
    private lazy var microphone = MicrophoneCapture(keeper: keeper)
    private let pip = PiPKeeper()
    private let instanceID = UUID()
    private var state: DictationState
    private var lastActivity = Date()
    private var timeoutTimer: Timer?
    private var current: Run?
    private var lastStateWrite = Date.distantPast
    private var pendingStateWrite = false
    /// The keyboard's own recording took the audio session while the app was
    /// recognizing it.
    private var interruptedByKeyboard = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    /// One dictation from start to delivered text.
    @MainActor
    private final class Run {
        let requestID: UUID
        let mode: DictationMode
        /// The keyboard's language when the mic was pressed.
        let language: InputLanguage?
        let startedAt = Date()
        let historyID = UUID()
        let speech: SpeechRun
        /// Intelli Sense: the field as the keyboard last saw it.
        var field: FieldContext?
        /// Set when this recording corrects a selection instead of dictating.
        var correction: CorrectionRequest?
        /// The mic was held: the keyboard wants the words as they were said
        /// and carries them out itself.
        var isCommand = false
        /// The keyboard records this one (experimental); false again once
        /// the app's microphone has taken over.
        var recordedByKeyboard = false
        /// Set while audio from the keyboard is still expected.
        var keyboardAudio: KeyboardAudio.Reader?
        var lastKeyboardAudioAt = Date()
        var keyboardAudioWatch: Task<Void, Never>?
        /// Shown with the text when the recording was cut short.
        var note: String?
        var maxDurationTask: Task<Void, Never>?
        private(set) lazy var text = EarlyStart { [mode, language, field] raw, log in
            await DictationText(snippets: VocabularyStore.shared.snippets, llm: ConfigStore.llm, log: log)
                .process(raw, mode: mode, language: language, field: field)
        }

        init(requestID: UUID, mode: DictationMode, language: InputLanguage?, speech: SpeechRun) {
            self.speech = speech
            self.requestID = requestID
            self.mode = mode
            self.language = language
        }
    }

    init(history: HistoryStore, log: DiagnosticsLog) {
        self.history = history
        self.log = log
        state = DictationState(instanceID: instanceID, sessionActive: false)
        DarwinNotifier.shared.observe(DarwinName.command) { [weak self] in
            self?.drainCommands()
        }
        DarwinNotifier.shared.observe(DarwinName.audio) { [weak self] in
            self?.receiveKeyboardAudio()
        }
        keeper.onLog = { [weak log] in log?.add($0) }
        pip.onLog = { [weak log] in log?.add($0) }
        keeper.onInterruptionBegan = { [weak self] info in
            guard let self else { return }
            if self.current?.recordedByKeyboard == true {
                // This run doesn't use the app's microphone.
                self.interruptedByKeyboard = true
                self.log.add(L("键盘内录音期间音频会话被打断，识别继续", "Audio session interrupted during in-keyboard recording; recognition goes on"))
                return
            }
            if self.current == nil, SharedSettings.keyboardRecording, self.backgroundTask == .invalid {
                // Most likely the keyboard recording for itself. Stay awake a
                // little, to be there if it needs help and to resume after.
                self.backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                    MainActor.assumeIsolated { self?.endBackgroundTask() }
                }
            }
            let busy = MicrophoneBusy.reason(forInterruption: info)
            self.log.add(L("音频被打断（来电或其他 App 占用）", "Audio interrupted (a call or another app took over)"))
            self.cancelCurrent(reason: busy?.interruptedMessage ?? L("录音被系统打断", "Recording interrupted by the system"))
        }
        keeper.onInterruptionEnded = { [weak self] resumed in
            guard let self else { return }
            if self.interruptedByKeyboard {
                // Otherwise `recoverFromKeyboardRecording` tries again.
                if resumed { self.interruptedByKeyboard = false }
                self.log.add(L("键盘内录音期间的打断结束（恢复\(resumed ? "成功" : "失败")）", "Interruption during in-keyboard recording ended (\(resumed ? "resumed" : "not resumed"))"))
                return
            }
            self.log.add(resumed
                ? L("打断结束，会话已恢复", "Interruption ended; session resumed")
                : L("打断结束，会话没能恢复，需要重新开启", "Interruption ended, but the session couldn't resume and needs to be restarted"))
            if !resumed { self.endSession(reason: L("音频会话被系统收回", "The system took back the audio session")) }
            if self.current == nil { self.endBackgroundTask() }
        }
        // Commands sent while the app was not running are stale.
        _ = DictationChannel.drainCommands()
        KeyboardAudio.removeAll()
        publishState()
    }

    var isActive: Bool { status != .off }

    func appDidBecomeActive() {
        if isActive { pip.ensureRunning() }
    }

    // MARK: - Session

    /// Must be called while the app is in front; that is the only moment iOS
    /// lets us claim a record-capable audio session.
    func startSession(trigger: String) {
        guard ConfigStore.asr != nil else {
            lastError = L("还没有导入识别服务配置", "No speech service imported yet")
            return
        }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            lastError = L("还没有麦克风权限", "Microphone access hasn't been granted")
            return
        }
        do {
            if !keeper.isActive { try keeper.activate() }
            if status == .off { status = .idle }
            // Active PiP supplies background microphone eligibility;
            // the keeper does not capture audio between dictations.
            pip.prepare()
            lastError = nil
            touch()
            log.add(L("会话开启（\(trigger)）", "Session started (\(trigger))"))
            publishState()
        } catch {
            if let busy = MicrophoneBusy.reason(for: [error], inForeground: true) {
                lastError = busy.message
                log.add(L("开启语音会话失败：\(MicrophoneCapture.describe(error))", "Couldn't start the voice session: \(MicrophoneCapture.describe(error))"))
                endSession(reason: nil)
                return
            }
            lastError = L("开启语音会话失败：\(error.localizedDescription)", "Couldn't start the voice session: \(error.localizedDescription)")
            log.add(lastError!)
            endSession(reason: nil)
        }
    }

    func endSession(reason: String?) {
        cancelCurrent(reason: nil)
        microphone.stopEngine()
        pip.tearDown()
        keeper.deactivate()
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        status = .off
        expiresAt = nil
        if let reason { log.add(L("会话结束：\(reason)", "Session ended: \(reason)")) }
        publishState()
    }

    private func touch() {
        lastActivity = Date()
        let minutes = AppSettings.sessionTimeoutMinutes
        expiresAt = minutes > 0 ? lastActivity.addingTimeInterval(TimeInterval(minutes * 60)) : nil
        if timeoutTimer == nil {
            timeoutTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkTimeout() }
            }
        }
    }

    private func checkTimeout() {
        guard status == .idle, let expiresAt, Date() >= expiresAt else { return }
        endSession(reason: L("闲置超时", "Idle timeout"))
    }

    /// Dictation is over: give the microphone back so the indicator goes off.
    private func releaseMicrophoneIfUnneeded() {
        if current == nil { recoverFromKeyboardRecording() }
        guard current == nil, microphone.isRunning else { return }
        microphone.stopEngine()
        log.add(L("麦克风已关闭", "Microphone closed"))
        pip.logState(L("麦克风关闭后", "after the mic closed"))
    }

    // MARK: - Commands

    private func drainCommands() {
        let drained = DictationChannel.drainCommands()
        if let summary = drained.expiredSummary() { log.add(summary) }
        for command in drained.commands {
            let age = Date().timeIntervalSince(command.sentAt)
            if command.kind == .start || command.kind == .stop || command.kind == .cancel || command.kind == .takeOver || command.kind == .command {
                let id = command.requestID.map { String($0.uuidString.prefix(8)) } ?? "-"
                log.add(L(
                    "收到键盘指令 \(command.kind.rawValue) \(id)（延迟 \(Int(age * 1000)) ms，当前\(status)）",
                    "Keyboard command \(command.kind.rawValue) \(id) (\(Int(age * 1000)) ms late, now \(status))"
                ))
            }
            handle(command)
        }
    }

    private func handle(_ command: KeyboardCommand) {
        switch command.kind {
        case .ping:
            state.pongFor = command.id
            publishState(force: true)
        case .start:
            guard let requestID = command.requestID else { return }
            startDictation(requestID: requestID, mode: command.mode ?? .quick, language: command.language, recordedByKeyboard: command.audioFromKeyboard ?? false, replaysAudio: command.replaysAudio ?? false)
            if let current, current.requestID == requestID {
                current.field = command.field
                current.correction = command.correction
                current.isCommand = command.isCommand ?? false
                warmUpTextModel(for: current)
            }
        case .command:
            guard let current, current.requestID == command.requestID else { return }
            current.isCommand = true
            current.correction = nil
            current.field = nil
        case .stop:
            guard let current, current.requestID == command.requestID else { return }
            if let field = command.field { current.field = field }
            finishDictation(current, includeSpeechTail: true)
        case .cancel:
            guard current?.requestID == command.requestID else { return }
            cancelCurrent(reason: nil)
        case .takeOver:
            guard let current, current.requestID == command.requestID else { return }
            takeOver(current)
        case .delivered:
            if let id = command.requestID, let run = deliveredRuns[id] {
                // What is still pending is reported through the inbox later.
                history.update(id: run, delivery: (command.delivery ?? .inserted).outcome)
                deliveredRuns[id] = nil
            }
        case .rememberHotword:
            guard let word = command.hotword else { return }
            if VocabularyStore.shared.addHotword(word) {
                log.add(L("已从键盘加入 1 个热词", "Added 1 hotword from the keyboard"))
            }
            state.rememberedHotword = word
            publishState(force: true)
        }
    }

    private var deliveredRuns: [UUID: UUID] = [:]

    // MARK: - Dictation

    private func startDictation(requestID: UUID, mode: DictationMode, language: InputLanguage?, recordedByKeyboard: Bool, replaysAudio: Bool) {
        guard status != .off else {
            fail(requestID: requestID, mode: mode, message: L("语音会话没有开启", "The voice session isn't on"), needsForeground: true)
            return
        }
        guard let endpoint = ConfigStore.asr,
              let entry = PhoneASR.entry(for: endpoint.provider),
              let config = PhoneASR.config(for: endpoint, language: language)
        else {
            fail(requestID: requestID, mode: mode, message: L("先在 \(Brand.name) 里导入识别服务配置", "Import a speech service in \(Brand.name) first"), needsForeground: true)
            return
        }
        if current != nil { cancelCurrent(reason: nil) }

        if !recordedByKeyboard, interruptedByKeyboard, keeper.resume() { interruptedByKeyboard = false }
        if !recordedByKeyboard, !microphone.isRunning {
            let inBackground = UIApplication.shared.applicationState != .active
            let where_ = inBackground ? L("后台", "background") : L("前台", "foreground")
            let pipState = pip.isActive ? L("开着", "on") : L("没开", "off")
            let started = Date()
            do {
                try microphone.startEngine()
                log.add(L(
                    "\(where_)开启麦克风成功（\(microphone.lastStartNotes)，画中画\(pipState)），用时 \(Int(Date().timeIntervalSince(started) * 1000)) ms",
                    "Mic started in the \(where_) (\(microphone.lastStartNotes), PiP \(pipState)) in \(Int(Date().timeIntervalSince(started) * 1000)) ms"
                ))
                pip.logState(L("麦克风开启后", "after the mic started"))
            } catch {
                // Never fall back to an always-on microphone by ourselves; the
                // user only wants it on while dictating. Record why iOS said no.
                log.add(L(
                    "\(where_)开启麦克风失败：\(microphone.lastStartNotes)；画中画\(pipState)；\(keeper.diagnostics)",
                    "Mic failed to start in the \(where_): \(microphone.lastStartNotes); PiP \(pipState); \(keeper.diagnostics)"
                ))
                // Another app holding the mic (a call, a recorder) gets a plain
                // explanation, like other keyboards give; the rest stays a
                // pointer to the diagnostics.
                let message: String
                // During a call the input reports 0 Hz rather than a busy code,
                // so an interruption that hasn't ended counts too.
                if let busy = MicrophoneBusy.reason(for: microphone.lastStartErrors, inForeground: !inBackground) ?? keeper.busyInterruption {
                    log.add(L("麦克风被占用：\(busy.message)", "Microphone busy: \(busy.message)"))
                    message = busy.message
                } else if inBackground {
                    message = L("系统没让 \(Brand.name) 在后台开麦克风，原因见诊断记录", "iOS didn't let \(Brand.name) use the mic in the background. See Diagnostics.")
                } else {
                    message = L("麦克风没能开启，原因见诊断记录", "The mic didn't start. See Diagnostics.")
                }
                fail(requestID: requestID, mode: mode, message: message, needsForeground: false)
                return
            }
        }

        let variant = entry.variant(for: config)
        let speech = SpeechRun(service: variant.speechService, replaysAudio: replaysAudio)
        let run = Run(requestID: requestID, mode: mode, language: language, speech: speech)
        // The text model takes the longest, so it doesn't wait for the last
        // word from the speech service.
        speech.onLikelyEnd = { [weak run] raw in
            guard let run, !run.isCommand, run.correction == nil, run.mode.usesLLM, ConfigStore.llm != nil else { return }
            run.text.begin(raw)
        }
        current = run
        status = .recording
        liveText = ""
        touch()
        state.phase = .recording
        state.requestID = requestID
        state.isStreaming = variant.isStreaming
        state.mode = mode
        state.liveText = ""
        state.finalText = nil
        state.spokenText = nil
        state.correction = nil
        state.errorMessage = nil
        state.needsForeground = false
        state.level = 0
        publishState(force: true)

        if recordedByKeyboard {
            expectKeyboardAudio(for: run)
        } else {
            forwardMicrophone(to: speech, requestID: requestID)
        }

        var options = PhoneASR.requestOptions(for: endpoint, language: language)
        options.hotwords = VocabularyStore.shared.hotwordsInUse
        speech.log = { [log] in log.add($0) }
        speech.onText = { [weak self, weak run] text in
            guard let self, let run, self.current === run else { return }
            self.liveText = text
            self.state.liveText = text
            self.publishState()
        }
        speech.start(config: config, options: options)
        if !variant.isStreaming {
            liveText = L("录音中 · 点完成后识别", "Recording · text when you tap Done")
            state.liveText = liveText
        }
        if let limit = variant.maxRecordingDuration?(config) {
            run.maxDurationTask = Task { [weak self, weak run] in
                try? await Task.sleep(for: .seconds(limit))
                guard !Task.isCancelled, let self, let run else { return }
                guard self.current === run, self.status == .recording else { return }
                self.log.add(L(
                    "已达最大录音时长（\(Int(limit)) 秒），自动结束录音",
                    "Reached the \(Int(limit))s recording limit; stopping automatically"
                ))
                self.finishDictation(run)
            }
        }
    }

    private func warmUpTextModel(for run: Run) {
        guard !run.isCommand else { return }
        TextModelWarmUp.shared.prepare(ConfigStore.llm, for: run.mode, isCorrection: run.correction != nil)
    }

    private func forwardMicrophone(to speech: SpeechRun, requestID: UUID) {
        microphone.beginForwarding(
            onChunk: { data in speech.send(data) },
            onLevel: { [weak self] level in
                Task { @MainActor in self?.updateLevel(level, for: requestID) }
            }
        )
    }

    // MARK: - Audio from the keyboard (experimental)

    /// Longer than the keyboard needs to notice a failure and ask for
    /// `takeOver`, so only a keyboard that is gone runs into it.
    private static let keyboardAudioLimit: TimeInterval = 8

    private func expectKeyboardAudio(for run: Run) {
        run.recordedByKeyboard = true
        run.keyboardAudio = KeyboardAudio.Reader(requestID: run.requestID)
        run.lastKeyboardAudioAt = Date()
        log.add(L("键盘内录音，App 只识别", "Recorded in the keyboard; the app only recognizes"))
        // The keyboard's recording may interrupt the silent output that
        // keeps the app running.
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        }
        run.keyboardAudioWatch = Task { [weak self, weak run] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let run, self.current === run, run.keyboardAudio != nil else { return }
                self.receiveKeyboardAudio()
                // Left until the background time is nearly up, so as not to
                // disturb a recording that works.
                if self.interruptedByKeyboard, UIApplication.shared.backgroundTimeRemaining < 10, self.keeper.resume() {
                    self.interruptedByKeyboard = false
                    self.log.add(L("后台时间将尽，已恢复静音输出", "Background time nearly up; silent output resumed"))
                }
                guard Date().timeIntervalSince(run.lastKeyboardAudioAt) > Self.keyboardAudioLimit else { continue }
                self.log.add(L("键盘不再送来录音，已取消", "The keyboard stopped sending audio; cancelled"))
                self.cancelCurrent(reason: L("键盘录音中断", "The keyboard's recording was cut off"))
                return
            }
        }
    }

    private func receiveKeyboardAudio() {
        guard let run = current, run.keyboardAudio != nil else { return }
        var latest: Data?
        run.keyboardAudio?.drain { pcm in
            run.speech.send(pcm)
            latest = pcm
        }
        guard let latest else { return }
        run.lastKeyboardAudioAt = Date()
        updateLevel(KeyboardAudio.level(of: latest), for: run.requestID)
    }

    /// Reads what is left and stops expecting more. Returns how many chunks
    /// the keyboard sent in all.
    @discardableResult
    private func closeKeyboardAudio(_ run: Run) -> Int {
        guard run.keyboardAudio != nil else { return 0 }
        receiveKeyboardAudio()
        let count = run.keyboardAudio?.count ?? 0
        run.keyboardAudioWatch?.cancel()
        run.keyboardAudioWatch = nil
        run.keyboardAudio?.remove()
        run.keyboardAudio = nil
        log.add(L("键盘内录音结束，收到 \(count) 段", "In-keyboard recording ended, \(count) chunks received"))
        return count
    }

    /// The keyboard's recording broke off: carry the same run on with the
    /// app's microphone. WebKit may take a moment to let go of the audio
    /// session, hence the retries.
    private func takeOver(_ run: Run) {
        guard status == .recording, run.keyboardAudio != nil else { return }
        let received = closeKeyboardAudio(run)
        Task { [weak self] in
            for attempt in 1...4 {
                guard let self, self.current === run, self.status == .recording else { return }
                if self.interruptedByKeyboard, self.keeper.resume() { self.interruptedByKeyboard = false }
                do {
                    try self.microphone.startEngine()
                    run.recordedByKeyboard = false
                    self.interruptedByKeyboard = false
                    self.forwardMicrophone(to: run.speech, requestID: run.requestID)
                    self.log.add(L(
                        "已接替键盘录音（第 \(attempt) 次，\(self.microphone.lastStartNotes)）",
                        "Took over from the keyboard (attempt \(attempt), \(self.microphone.lastStartNotes))"
                    ))
                    return
                } catch {
                    self.log.add(L(
                        "接替键盘录音失败（第 \(attempt) 次）：\(self.microphone.lastStartNotes)；\(self.keeper.diagnostics)",
                        "Couldn't take over from the keyboard (attempt \(attempt)): \(self.microphone.lastStartNotes); \(self.keeper.diagnostics)"
                    ))
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let self, self.current === run, self.status == .recording else { return }
            if received > 0 {
                run.note = L("录音中断，只识别了前面的内容", "Recording was cut off, so only the first part was used")
                self.finishDictation(run)
            } else {
                let inForeground = UIApplication.shared.applicationState == .active
                let busy = MicrophoneBusy.reason(for: self.microphone.lastStartErrors, inForeground: inForeground) ?? self.keeper.busyInterruption
                self.cancelCurrent(reason: busy?.message
                    ?? L("键盘和 App 都没能打开麦克风，原因见诊断记录", "Neither the keyboard nor the app could open the mic. See Diagnostics."))
            }
        }
    }

    /// Gets the silent output going again once WebKit has let go of the
    /// audio session; without it iOS would suspend the app.
    private func recoverFromKeyboardRecording() {
        guard interruptedByKeyboard || backgroundTask != .invalid else { return }
        Task { [weak self] in
            for _ in 0..<10 {
                guard let self, self.interruptedByKeyboard, self.status != .off, self.current == nil else { break }
                if self.keeper.resume() {
                    self.interruptedByKeyboard = false
                    self.log.add(L("键盘内录音后会话已恢复", "Session resumed after in-keyboard recording"))
                    break
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            // The next run does this again when it ends.
            guard let self, self.current == nil else { return }
            if self.interruptedByKeyboard {
                self.interruptedByKeyboard = false
                if self.status != .off { self.endSession(reason: L("音频会话被系统收回", "The system took back the audio session")) }
            }
            self.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func updateLevel(_ level: Float, for requestID: UUID) {
        guard current?.requestID == requestID, status == .recording else { return }
        state.level = level
        meter.current = level
        publishState()
    }

    private func finishDictation(_ run: Run, includeSpeechTail: Bool = false) {
        guard current === run, status == .recording else { return }
        run.maxDurationTask?.cancel()
        run.maxDurationTask = nil
        let stoppedAt = Date()
        closeKeyboardAudio(run)
        // Only a user stop can wait for the last word, never a service limit.
        let waitForTail = includeSpeechTail && microphone.isSpeaking
        if !waitForTail { endForwarding(to: run) }
        status = .processing
        state.phase = .processing
        state.level = 0
        meter.current = 0
        publishState(force: true)
        warmUpTextModel(for: run)

        Task { [weak self] in
            // The last word is often still being said when Done is tapped,
            // and what the input holds back comes in after it.
            if waitForTail { try? await Task.sleep(for: MicrophoneCapture.tail) }
            guard let self, self.current === run else { return }
            if waitForTail { self.endForwarding(to: run) }
            let heard = await run.speech.finish()
            if heard.error != nil { run.text.cancel() }
            await self.complete(run, heard: heard, stoppedAt: stoppedAt)
        }
    }

    private func endForwarding(to run: Run) {
        let tail = microphone.endForwarding()
        if !tail.isEmpty { run.speech.send(tail) }
    }

    private func complete(_ run: Run, heard: SpeechRun.Outcome, stoppedAt: Date) async {
        guard current === run else { return }
        let raw = heard.text
        let heardAt = Date()

        if raw.isEmpty {
            let message = heard.error ?? L("没有听到内容", "Didn't hear anything")
            log.add(L("识别结束：\(message)", "Recognition ended: \(message)"))
            finish(run, text: nil, raw: raw, error: message)
            return
        }

        if run.isCommand {
            finish(run, text: raw, raw: raw, error: run.note)
            return
        }

        if let correction = run.correction {
            let result = await CorrectionRunner.run(
                spoken: raw, request: correction, llm: ConfigStore.llm,
                log: { [log] in log.add($0) }
            )
            guard current === run else { return }
            switch result {
            case .replace(var outcome):
                outcome.isHotword = VocabularyStore.shared.isInUse(outcome.replacement)
                finishCorrection(run, outcome: outcome, error: nil)
            case .failed(let message): finishCorrection(run, outcome: nil, error: message)
            }
            return
        }

        let result = await run.text.finish(raw) { [log] in log.add($0) }
        guard current === run else { return }
        log.add(DictationTiming(stoppedAt: stoppedAt, heardAt: heardAt).summary())
        let partial = heard.error != nil ? L("识别中断，可能不完整", "Recognition broke off, so this may be incomplete") : nil
        finish(run, text: result.text, spoken: result.spoken, raw: raw, error: partial ?? result.note ?? run.note)
    }

    private func finish(_ run: Run, text: String?, spoken: String? = nil, raw: String, error: String?) {
        // A command isn't text that was written, and what comes of it is only
        // known in the keyboard.
        if let text, !run.isCommand {
            history.add(HistoryEntry(
                id: run.historyID, mode: run.mode, rawText: raw, finalText: text,
                delivered: .inserted, note: error
            ))
            deliveredRuns[run.requestID] = run.historyID
        }
        state.phase = text == nil ? .failed : .done
        state.finalText = text
        state.spokenText = spoken
        state.historyID = text == nil || run.isCommand ? nil : run.historyID
        state.errorMessage = error
        state.liveText = ""
        publishState(force: true)
        current = nil
        status = keeper.isActive ? .idle : .off
        liveText = ""
        touch()
        releaseMicrophoneIfUnneeded()
    }

    /// Corrections stay out of history: they fix text that is already there.
    private func finishCorrection(_ run: Run, outcome: CorrectionOutcome?, error: String?) {
        state.phase = outcome == nil ? .failed : .done
        state.finalText = nil
        state.spokenText = nil
        state.historyID = nil
        state.correction = outcome
        state.errorMessage = error
        state.liveText = ""
        publishState(force: true)
        current = nil
        status = keeper.isActive ? .idle : .off
        liveText = ""
        touch()
        releaseMicrophoneIfUnneeded()
    }

    private func fail(requestID: UUID, mode: DictationMode, message: String, needsForeground: Bool) {
        state.phase = .failed
        state.requestID = requestID
        state.mode = mode
        state.errorMessage = message
        state.needsForeground = needsForeground
        state.finalText = nil
        state.spokenText = nil
        state.correction = nil
        publishState(force: true)
    }

    private func cancelCurrent(reason: String?) {
        guard let run = current else { return }
        closeKeyboardAudio(run)
        _ = microphone.endForwarding()
        run.maxDurationTask?.cancel()
        run.maxDurationTask = nil
        run.speech.cancel()
        run.text.cancel()
        current = nil
        status = keeper.isActive ? .idle : .off
        liveText = ""
        state.phase = reason == nil ? .idle : .failed
        state.spokenText = nil
        state.errorMessage = reason
        state.liveText = ""
        state.level = 0
        publishState(force: true)
        releaseMicrophoneIfUnneeded()
    }

    // MARK: - State

    /// Writes are throttled to ~12 per second; level and live text change faster.
    private func publishState(force: Bool = false) {
        state.sessionActive = status != .off
        state.sessionExpiresAt = expiresAt
        let now = Date()
        if force || now.timeIntervalSince(lastStateWrite) > 0.08 {
            state.updatedAt = now
            DictationChannel.write(state)
            lastStateWrite = now
            state.pongFor = nil
            pendingStateWrite = false
        } else if !pendingStateWrite {
            pendingStateWrite = true
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(90))
                await MainActor.run { self?.publishState(force: true) }
            }
        }
    }
}
