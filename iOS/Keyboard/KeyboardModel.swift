import SwiftUI
import Type4MeCorrectionCore
import Type4MeIntelliSenseCore
import UIKit

/// Keyboard-side state machine. Talks to the app through `DictationChannel`
/// and writes into the host text field through the document proxy.
@MainActor
final class KeyboardModel: ObservableObject {
    /// The app's side of it; with `dictatesHere` the app isn't needed.
    enum Liveness: Equatable {
        case checking
        /// The app answered a ping and its voice session is open.
        case ready
        /// No answer, or the app is running without a session: the mic is
        /// shown hollow and a tap opens the app once.
        case needsApp
    }

    struct KeyboardNotice: Equatable {
        enum Kind { case info, success, error }
        var text: String
        var kind: Kind
    }

    enum Phase: Equatable {
        case idle
        case recording(locked: Bool)
        case processing
    }

    @Published var liveness: Liveness = .checking {
        didSet {
            guard liveness != oldValue else { return }
            diag("连接状态 \(oldValue) → \(liveness)", "Liveness \(oldValue) → \(liveness)")
        }
    }
    /// "Record in Keyboard" is on and the app has left its setup here, so a
    /// dictation needs nothing from the app.
    @Published private(set) var dictatesHere = false
    /// What the mic shows.
    var micState: Liveness { dictatesHere ? .ready : liveness }
    @Published var phase: Phase = .idle {
        didSet { phaseDidChange(from: oldValue) }
    }
    @Published var liveText = "" {
        didSet { liveTranscript.update(liveText) }
    }
    /// Which of `liveText` the service may still change.
    private(set) var liveTranscript = LiveTranscript()
    @Published private(set) var microphone = MicrophoneReadiness()
    /// Recording was asked for, but the microphone doesn't hear yet.
    var isPreparing: Bool {
        if case .recording = phase { return !microphone.isOpen }
        return false
    }
    /// `liveText`, without what a batch service shows before anything was heard.
    var shownText: String { isPreparing && microphone.since == nil ? "" : liveText }
    @Published var level: Float = 0
    @Published var notice: KeyboardNotice?
    /// Dictation, pastes, undo and clear change the text without the typing
    /// layer. True when text went in.
    var onTextEdited: (_ inserted: Bool) -> Void = { _ in }
    /// The language the typing layer is in, nil when it isn't showing one.
    var typingLanguage: () -> InputLanguage? = { nil }
    /// `typingLanguage` when the mic was pressed; the whole run keeps it.
    private var voiceLanguage: InputLanguage?
    /// Read every frame by the orb; deliberately not published.
    let meter = AudioLevelMeter()
    /// How dictation is cleaned up, as set in the app.
    @Published private(set) var mode = SharedSettings.dictationCleanup.mode
    @Published var llmConfigured = SharedSettings.llmConfigured
    @Published var hasFullAccess = false
    @Published var returnKeyTitle = L("换行", "return")
    /// Read on every appearance so a change made in the app shows up the
    /// next time the keyboard opens.
    @Published var language = AppLanguage.current
    /// Full-width marks (，。) rather than ASCII (,.) on the punctuation key.
    @Published private(set) var fullWidthPunctuation = true
    @Published var canUndo = false { didSet { if canUndo != oldValue { refreshAssist() } } }
    /// Set right after an undo, until anything else changes the text.
    @Published var canRedo = false { didSet { if canRedo != oldValue { refreshAssist() } } }
    /// The held finger is where letting go cancels.
    @Published private(set) var isCancelling = false {
        didSet {
            guard isCancelling, !oldValue else { return }
            UIAccessibility.post(notification: .announcement, argument: L("松手取消", "Let go to cancel"))
        }
    }
    /// How far the held finger has slid towards cancel, up to 1. Stepped so a
    /// drag doesn't redraw the keyboard on every point.
    @Published private(set) var cancelPull: CGFloat = 0
    /// The mic was held long enough: what is being said is a command.
    @Published private(set) var isCommand = false
    var voiceMode: VoiceMode { isCommand ? .command : .dictation }
    /// Made anew for every command, so that an agreement given or withdrawn
    /// in the app counts at once.
    @Published private(set) var commander: VoiceCommander?
    /// A command can't be carried out here: something isn't set up or agreed.
    @Published private(set) var lacksCommands = false
    /// The preview, or why there is none, covers the keyboard.
    var showsCommand: Bool { lacksCommands || commander.map { $0.step != .idle } ?? false }

    /// Something in the keyboard failed and the app took over; shown under
    /// the orb for the rest of the run.
    @Published private(set) var captureNotice: String?

    /// What holding the mic corrects instead of dictating.
    enum Correction: Equatable {
        case none
        /// Text is selected in the field.
        case armed(CorrectionRequest)
        /// Just replaced; holding again corrects the word before the cursor.
        case corrected(Corrected)
    }

    struct Corrected: Equatable {
        var replacement: String
        /// Every spelling tried before this one, the original first.
        var rejected: [String]
        var count: Int
        var canRemember: Bool
        var remembered = false
    }

    @Published private(set) var correction: Correction = .none {
        didSet { if correction != oldValue { refreshAssist() } }
    }

    /// The user hasn't been told yet that the mic does something else now.
    @Published private(set) var awaitsChangeNotice = false

    /// What the chips in the bar go by.
    var onAssistChange: (AssistContext) -> Void = { _ in }
    /// Until when a reply to the latest copy is offered. nil once it was
    /// answered, pasted or put away.
    private var copyExpires: Date?
    /// The pasteboard change `replier` was last asked about.
    private var replyCopy: Int?

    /// Words that didn't get into a field, for the user to decide about. nil
    /// where they must not show.
    @Published private(set) var undelivered: UndeliveredText?
    @Published private(set) var undeliveredCount = 0

    /// Text copied a moment ago, offered in the top bar the way the system
    /// keyboard offers it.
    @Published private(set) var clipboardSuggestion: String?
    /// The pasteboard change the suggestion came from.
    private var clipboardSuggestionCount: Int?
    @Published private(set) var quickPhrases: [String] = []
    /// nil until the user has agreed to what the text model gets to see.
    @Published private(set) var rewriter: Rewriter?
    /// Looks over what was typed. nil without Full Access.
    @Published private(set) var proofreader: Proofreader?
    private let proofreadingMemory = ProofreadingMemory(
        record: SharedSettings.keyboardProofreadingRecord.flatMap { try? JSONDecoder().decode(ProofreadingRecord.self, from: $0) } ?? ProofreadingRecord()
    ) { SharedSettings.keyboardProofreadingRecord = try? JSONEncoder().encode($0) }
    /// Something is being composed, or a panel is in front.
    var isTypingBusy: () -> Bool = { false }
    /// The user typed that word like that on purpose.
    var leavesWordAlone: (String) -> Bool = { _ in false }
    /// The field `rewriter` last read.
    private var rewriteDocument: UUID?
    /// nil until the user has agreed to have copied messages sent.
    @Published private(set) var replier: Replier?
    /// The field `replier` drafts for.
    private var replyDocument: UUID?
    /// The field the command was said for.
    private var commandDocument: UUID?
    /// Between `settle` and `disappeared`.
    private var onScreen = false

    private var hasSettled = false

    /// The finger on the mic.
    private var press: MicPress?
    private var holdTimer: Task<Void, Never>?

    private weak var controller: KeyboardViewController?
    private var pendingPing: UUID?
    private var requestID: UUID?
    private var startField = FieldMark()
    private var lastInsertion: TextInsertion?
    private var lastCorrection: CorrectionUndo?
    private var redo: Redo?
    /// What clearing the field took out, so undo can put it back.
    private var lastClear: Cleared?
    /// Set once a clear is undone: redo clears this document again.
    private var clearRedoDocument: UUID?
    /// What each delete took out, newest last, so a clear can put back
    /// what the same press had already deleted before it.
    private var recentDeletions: [String] = []
    /// The correction this recording carries, and whether it re-corrects the
    /// word before the cursor rather than a selection.
    private var correctionInFlight: (request: CorrectionRequest, again: Bool)?
    /// Set while edits land in the field, so their own callbacks are ignored.
    private var applying = false
    private var pendingHotword: String?
    private var foldTask: Task<Void, Never>?

    /// What an undo took out, and where, so redo puts it back only in the
    /// same place.
    private struct Redo {
        let insertion: TextInsertion
        var field: FieldMark
        /// The end of the text before the cursor once the undo is done.
        let anchor: String
    }

    /// Everything a clear took out, and where the cursor was left.
    private struct Cleared {
        let text: String
        var field: FieldMark
        /// The end of the text before the cursor once the clear is done.
        let anchor: String
    }
    private var watchdog: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var contextUpdates: Task<Void, Never>?
    private var observing = false
    /// What the app last reported, so the log only notes changes.
    private var loggedAppPhase: DictationState.Phase?
    private var loggedAppInstance: UUID?
    /// The field changed under a run in flight; logged once per run.
    private var loggedFieldChange = false
    /// In-keyboard recording. nil while the switch is off, and after a
    /// failure until the keyboard next appears.
    private var webCapture: WebAudioCapture?
    private var webCaptureFailed = false
    /// Set while a run's audio comes from `webCapture`.
    private var webAudio: KeyboardAudio.Writer?
    /// The run in flight when the keyboard does all of it.
    private var dictation: KeyboardDictation?
    /// A run the app is recognizing again, with what the keyboard got out of
    /// it in case the app fails too.
    private var handedOver: (dictation: KeyboardDictation, heard: SpeechRun.Outcome, note: String?)?
    /// Outlives the controller, as the process often does.
    private static var waiting = UndeliveredTexts()
    /// The app's run that was still being processed when the keyboard left.
    private static var leftRun: UUID?
    /// The field the words waiting were last shown over.
    private var reviewedDocument: UUID?

    init(controller: KeyboardViewController) {
        self.controller = controller
    }

    /// The text field, for the typing layer.
    var proxy: UITextDocumentProxy? { controller?.proxy }

    // MARK: - Diagnostics

    /// One line in the shared log, tagged with this keyboard instance.
    func diag(_ zh: String, _ en: String) {
        let tag = controller?.instance ?? "?"
        KeyboardDiagnostics.log(L("键盘#\(tag) \(zh)", "Keyboard #\(tag) \(en)"))
    }

    var phaseDescription: String {
        switch phase {
        case .idle: return L("空闲", "idle")
        case .recording(let locked): return locked ? L("录音中", "recording") : L("按着录音中", "recording, held")
        case .processing: return L("处理中", "processing")
        }
    }

    private func phaseDidChange(from old: Phase) {
        guard phase != old else { return }
        let instance = controller?.instance ?? "?"
        switch phase {
        case .recording where old == .idle:
            if let requestID { KeyboardDiagnostics.recordingBegan(instance: instance, requestID: requestID) }
        case .processing:
            KeyboardDiagnostics.phaseChanged(to: "processing")
        case .idle:
            KeyboardDiagnostics.recordingEnded()
            loggedAppPhase = nil
        default:
            break
        }
    }

    /// Called whenever the field may have become known, before anything asks
    /// whether it is still the same.
    func noteField() {
        guard let id = controller?.proxy.documentID else { return }
        startField.found(id)
        lastClear?.field.found(id)
        redo?.field.found(id)
    }

    /// The host field changed while a run is in flight; the result will wait
    /// for review instead, which is worth knowing when it happens.
    func noteFieldChange() {
        guard phase != .idle, !loggedFieldChange, let id = controller?.proxy.documentID,
              id != startField.id else { return }
        loggedFieldChange = true
        diag("录音或处理中输入框变了（\(phaseDescription)）", "The text field changed mid-run (\(phaseDescription))")
    }

    // MARK: - Lifecycle

    /// Only what the first frame shows. iOS gives an extension little time and
    /// memory to come up, and quietly shows another keyboard if it fails.
    func appeared() {
        // Also when the system says so twice without a `disappeared` between.
        hasSettled = false
        language = AppLanguage.current
        fullWidthPunctuation = SharedSettings.fullWidthPunctuation ?? (language == .zh)
        hasFullAccess = controller?.hasFullAccess ?? false
        refreshReturnKey()
        guard hasFullAccess else { return }
        mode = SharedSettings.dictationCleanup.mode
        awaitsChangeNotice = SharedSettings.awaitsSimplifiedNotice
        llmConfigured = SharedSettings.llmConfigured
        if !llmConfigured, mode.usesLLM, !DictationText.tidiesLocally(mode) { mode = .quick }
    }

    /// The rest, once the keys are on screen. True the first time after
    /// `appeared`.
    func settle() -> Bool {
        guard !hasSettled else { return false }
        hasSettled = true
        guard hasFullAccess else { return true }
        SharedSettings.keyboardLastSeen = Date()
        DarwinNotifier.post(DarwinName.keyboardAppeared)
        if !observing {
            observing = true
            DarwinNotifier.shared.observe(DarwinName.state) { [weak self] in
                Task { @MainActor in self?.stateDidChange() }
            }
        }
        // Writes a file for the app, whose silence only changes the mic.
        ping()
        refreshSelection()
        KeyFeedback.reload()
        quickPhrases = SharedSettings.quickPhrases
        LiquidOrbPipeline.shared.warmUp()
        refreshClipboard()
        onScreen = true
        prepareWebCapture()
        dictatesHere = keyboardSetup() != nil
        collectLeftRun()
        refreshUndelivered()
        contextUpdates?.cancel()
        contextUpdates = Task { await ContextSync.shared.keepUpdated() }
        return true
    }

    func disappeared() {
        startField.keyboardLeft()
        lastClear?.field.keyboardLeft()
        redo?.field.keyboardLeft()
        onScreen = false
        hasSettled = false
        proofreader?.close()
        contextUpdates?.cancel()
        contextUpdates = nil
        pendingPing = nil
        ClipboardMemory.hiddenAt = Date()
        if case .recording = phase, let requestID {
            diag("键盘消失，取消录音 \(KeyboardDiagnostics.short(requestID))", "Keyboard went away, cancelling \(KeyboardDiagnostics.short(requestID))")
            if dictation == nil { DictationChannel.send(KeyboardCommand(kind: .cancel, requestID: requestID)) }
        }
        if phase == .processing, dictation != nil {
            // Recognition starts once the microphone has closed; this says so.
            webCapture?.tearDown()
            webCapture = nil
            detachDictation()
        } else if phase == .processing, handedOver == nil, !isCommand, correctionInFlight == nil {
            Self.leftRun = requestID
        }
        resetToIdle()
        refreshUndelivered()
        webCapture?.tearDown()
        webCapture = nil
        correction = .none
        replier?.close()
        closeCommand()
        // Not handled: the same copy is offered again while it is recent.
        clipboardSuggestion = nil
        clipboardSuggestionCount = nil
    }

    func refreshReturnKey() {
        switch controller?.proxy.returnKeyType {
        case .send?: returnKeyTitle = L("发送", "send")
        case .search?, .google?, .yahoo?: returnKeyTitle = L("搜索", "search")
        case .go?: returnKeyTitle = L("前往", "go")
        case .done?: returnKeyTitle = L("完成", "done")
        case .next?: returnKeyTitle = L("下一项", "next")
        default: returnKeyTitle = L("换行", "return")
        }
    }

    private func ping() {
        #if DEBUG
        if SharedSettings.keyboardDemo { liveness = .ready; return }
        #endif
        let first = KeyboardCommand(kind: .ping)
        pendingPing = first.id
        if liveness != .ready { liveness = .checking }
        Task {
            await DictationChannel.ping(first)
            try? await Task.sleep(for: .milliseconds(450))
            guard pendingPing == first.id else { return }
            // A busy phone can make the app too slow for the first one.
            let second = KeyboardCommand(kind: .ping)
            pendingPing = second.id
            await DictationChannel.ping(second)
            try? await Task.sleep(for: .milliseconds(450))
            guard pendingPing == second.id else { return }
            // A suspended or killed app never answers.
            diag("App 没回应两次 ping（各 450 ms）", "The app didn't answer two pings of 450 ms each")
            pendingPing = nil
            liveness = .needsApp
        }
    }

    // MARK: - Mode

    var cleanupTitle: String { DictationCleanup(replacing: mode).title }

    func confirmChangeNotice() {
        SharedSettings.confirmSimplifiedNotice()
        awaitsChangeNotice = false
        // A selection made before was read without what is around it.
        refreshSelection()
    }

    // MARK: - AI Assist

    func refreshAssist() {
        onAssistChange(assistContext)
        refreshUndelivered()
    }

    private var assistContext: AssistContext {
        let mayAsk = (rewriter != nil || replier != nil) && suggestionContext() != nil
        var context = AssistContext(
            mayRewrite: mayAsk && rewriter != nil,
            mayReply: mayAsk && replier != nil,
            readsField: SharedSettings.intelliSenseContext,
            copyExpires: copyExpires,
            hasPhrases: !quickPhrases.isEmpty,
            canUndo: canUndo,
            canRedo: canRedo
        )
        if case .armed(let request) = correction { context.selection = request.selected }
        return context
    }

    // MARK: - Intelli Sense

    /// What Intelli Sense gets to see of the field, or nil for other modes.
    private func fieldContext() -> FieldContext? {
        guard mode.kind == .intelliSense, let proxy = controller?.proxy else { return nil }
        let contentType = proxy.textContentType ?? nil
        var field = FieldContext(
            keyboardType: (proxy.keyboardType ?? .default).rawValue,
            returnKeyType: (proxy.returnKeyType ?? .default).rawValue,
            textContentType: contentType?.rawValue
        )
        if isSensitiveField {
            field.isSensitive = true
            return field
        }
        guard SharedSettings.sendsTextAroundCursor else { return field }
        field.before = String((proxy.documentContextBeforeInput ?? "").suffix(FieldContext.beforeLimit))
        field.after = String((proxy.documentContextAfterInput ?? "").prefix(FieldContext.afterLimit))
        return field
    }

    // MARK: - Candidate order

    /// Made along with the rest below.
    private(set) var typingTracer: TypingTracer?

    /// What typing gets from the text model and the user's own phrases, and
    /// what AI Assist needs, which is there without the typing layer too. The
    /// Keychain is read once for all.
    func typingAssistance(isTyping: Bool) -> (ranker: CandidateRanker?, suggester: PhraseSuggester?, picks: PickLearner?, corrections: CorrectionLearner?, typed: TypedTextRecorder?, control: LearningControl?, local: LocalRanker?, isWord: (String) -> Bool) {
        rewriter = nil
        proofreader?.close()
        proofreader = nil
        replier?.close()
        replier = nil
        typingTracer = nil
        let isWord = Self.dictionary(["en_US", "en_GB"])
        guard hasFullAccess else { return (nil, nil, nil, nil, nil, nil, localRanker(nil, nil), isWord) }
        let (config, assist) = KeyboardSetupStore.agreed
        func mayTell(_ addition: TypingConsent.Addition) -> Bool {
            config.map { KeyboardSetupStore.stillAgreed(to: $0, for: .ranking, addition) } ?? false
        }
        func mayAssist(_ addition: TypingConsent.Addition) -> Bool {
            assist.map { KeyboardSetupStore.stillAgreed(to: $0, for: .assist, addition) } ?? false
        }
        typingTracer = makeTypingTracer(config)
        rewriter = mayAssist(.rewriting) ? assist.map(rewriter(for:)) : nil
        defer { refreshAssist() }
        if config == nil, SharedSettings.keyboardRankingConsent != nil {
            TypingAssistanceStatus.note(.noSetup, for: .ranking)
            KeyboardDiagnostics.log(RankingRecord.line(skipped: .noSetup))
        }
        let picks = pickLearner()
        let phrases = SharedSettings.keyboardSuggestions ? SharedContainer.phraseHistoryFile.map { PhraseHistory(file: $0, forgotten: SharedContainer.forgottenPhrasesFile) } : nil
        // Kept for the text model, so only where it may be told.
        let recent = mayTell(.habits) && SharedSettings.keyboardRemembersText ? SharedContainer.typedTextFile.map { TypedTextHistory(file: $0, mayUse: { SharedSettings.keyboardRemembersText }) } : nil
        let corrections = correctionLearner()
        let blocked = SharedContainer.blockedWordsFile.map { BlockedWords(file: $0) }
        let control = blocked.map { LearningControl(blocked: $0, picks: picks?.history, corrections: corrections?.history, phrases: phrases) }
        let habits = PersonalHabits(phrases: phrases, picks: picks?.history, recent: recent, blocked: blocked) { [weak self] in mayTell(.habits) && self?.mayTellHabits ?? false }
        proofreader = makeProofreader(assist, corrections, isWord)
        proofreader?.fieldChanged()
        replier = mayAssist(.replying) ? assist.map { makeReplier(for: $0, habits) } : nil
        guard isTyping else { return (nil, nil, nil, nil, nil, nil, nil, isWord) }
        return (config.map { candidateRanker($0, habits) }, phrases.map { phraseSuggester($0, config, habits, recent) }, picks, corrections, typedTextRecorder(recent) { mayTell(.habits) }, control, localRanker(picks?.history, phrases), isWord)
    }

    /// The app can only show a report with Full Access, which saving it takes.
    private func makeTypingTracer(_ config: LLMEndpointConfig?) -> TypingTracer? {
        guard let file = SharedContainer.typingTracesFile else { return nil }
        let info = Bundle.main.infoDictionary
        let version = [info?["CFBundleShortVersionString"], info?["CFBundleVersion"]].compactMap { $0 as? String }.joined(separator: " / ")
        return TypingTracer(settings: {
            let cloud: TypingTrace.Settings.Cloud = if let config, KeyboardSetupStore.stillAgreed(to: config, for: .ranking) {
                .on(provider: config.provider, model: config.model, english: KeyboardSetupStore.stillAgreed(to: config, for: .ranking, .english))
            } else {
                SharedSettings.keyboardRankingConsent == nil ? .off : .noSetup
            }
            let options = TypingMemory().options(fuzzy: SharedSettings.keyboardFuzzyPairs, correctsKeys: SharedSettings.keyboardCorrectsKeys)
            return .init(
                version: version, system: "iOS \(UIDevice.current.systemVersion)",
                correctsKeys: options.correctsKeys, fuzzyPairs: options.fuzzy.rawValue.nonzeroBitCount,
                ranksHere: SharedSettings.keyboardRanksHere, readsContext: SharedSettings.intelliSenseContext, cloud: cloud
            )
        }, mayTrace: { [weak self] in
            // What is typed into this app is about the report, not for it.
            SharedSettings.recordsTraces && !SharedSettings.appIsInFront && self?.suggestionContext() != nil
        }, isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent) { trace in
            TypingTraces.add(trace, to: file, mayKeep: SharedSettings.keepsTrace)
        }
    }

    /// Needs neither Full Access nor the user's agreement: it all stays here.
    private func localRanker(_ picks: PickHistory?, _ phrases: PhraseHistory?) -> LocalRanker? {
        guard SharedSettings.keyboardRanksHere else { return nil }
        let habits = HabitScorer { (picks?.counts ?? []) + (phrases?.counts ?? []) }
        return LocalRanker(context: { [weak self] in self?.localContext() }) {
            await CandidateModel.load() ?? habits
        }
    }

    /// Not looked through for secrets as `rankingContext` is, as it is neither
    /// kept nor sent.
    private func localContext() -> String? {
        guard SharedSettings.intelliSenseContext, let proxy = controller?.proxy, !isSensitiveField else { return nil }
        return String((proxy.documentContextBeforeInput ?? "").suffix(CandidateModel.contextLimit))
    }

    /// Under the rules for the text before the cursor: not where that is
    /// private, and not with Field Context off.
    private var mayTellHabits: Bool { SharedSettings.intelliSenseContext && suggestionContext() != nil }

    private func typedTextRecorder(_ history: TypedTextHistory?, mayTell: @escaping () -> Bool) -> TypedTextRecorder? {
        let log = SharedSettings.keyboardKeepsHistory ? SharedContainer.typingLogFile.map { TypingLog.ofKeyboard(file: $0, earlierTotals: SharedContainer.typingTotalsFile, mayKeep: { SharedSettings.keyboardKeepsHistory }) } : nil
        guard history != nil || log != nil else { return nil }
        return TypedTextRecorder(
            history: history,
            mayKeep: { [weak self] in SharedSettings.keyboardRemembersText && mayTell() && self?.mayTellHabits ?? false },
            log: log,
            mayLog: { [weak self] in SharedSettings.keyboardKeepsHistory && self?.suggestionContext() != nil },
            isInOwnApp: { SharedSettings.appIsInFront },
            isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent
        )
    }

    private func pickLearner() -> PickLearner? {
        guard SharedSettings.keyboardLearnsPicks, let file = SharedContainer.pickHistoryFile else { return nil }
        return PickLearner(history: PickHistory(file: file)) { [weak self] in self?.suggestionContext() != nil }
    }

    private func correctionLearner() -> CorrectionLearner? {
        guard SharedSettings.keyboardLearnsCorrections, let file = SharedContainer.correctionsFile else { return nil }
        return CorrectionLearner(
            history: CorrectionHistory(file: file),
            mayLearn: { [weak self] in self?.suggestionContext() != nil },
            isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent,
            isWord: Self.dictionary(["en_US"])
        )
    }

    private static func dictionary(_ languages: [String]) -> (String) -> Bool {
        let checker = UITextChecker()
        return EnglishDictionary(languages, others: { UITextChecker.availableLanguages }) { word, language in
            checker.rangeOfMisspelledWord(in: word, range: NSRange(word.startIndex..., in: word), startingAt: 0, wrap: false, language: language).location != NSNotFound
        }.isWord
    }

    /// Kept while the process lives, for one service: another may see things
    /// differently.
    @MainActor
    private struct Answers {
        let config: LLMEndpointConfig
        let ranking = CandidateRanker.makeCache()
        let suggestions = PhraseSuggester.makeCache()

        private static var last: Answers?
        static func from(_ config: LLMEndpointConfig) -> Answers {
            if let last, last.config == config { return last }
            let new = Answers(config: config)
            last = new
            return new
        }
    }

    /// Only a backstop: the ranker and the suggester stop waiting earlier.
    private nonisolated static let assistanceTimeout = TimeInterval(CandidateRanker.Timing.longestTimeout.components.seconds) + 0.5

    private func candidateRanker(_ config: LLMEndpointConfig, _ habits: PersonalHabits) -> CandidateRanker {
        let client = ChatClient.personal(config)
        return CandidateRanker(
            context: { [weak self] in self?.rankingContext() },
            mayAsk: { KeyboardSetupStore.stillAgreed(to: config, for: .ranking) },
            mayAskEnglish: { KeyboardSetupStore.stillAgreed(to: config, for: .ranking, .english) },
            personal: { habits.context(for: $0, before: $1) },
            // Colour is right as well.
            isWord: Self.dictionary(["en_US", "en_GB"]),
            cache: Answers.from(config).ranking,
            report: { TypingAssistanceStatus.note($0, for: .ranking) },
            log: { KeyboardDiagnostics.log($0) }
        ) { system, user in
            try await client.complete(system: system, user: user, timeout: Self.assistanceTimeout)
        }
    }

    /// The text model takes part only where it may also order candidates.
    private func phraseSuggester(_ history: PhraseHistory, _ config: LLMEndpointConfig?, _ habits: PersonalHabits, _ recent: TypedTextHistory?) -> PhraseSuggester {
        let client = config.map(ChatClient.personal)
        return PhraseSuggester(
            history: history,
            context: { [weak self] in SharedSettings.keyboardSuggestions ? self?.suggestionContext() : nil },
            mayAsk: { config.map { KeyboardSetupStore.stillAgreed(to: $0, for: .ranking) } ?? false },
            personal: { habits.context(before: $0) },
            typed: { habits.mayTell() ? recent?.offers(before: $0) ?? [] : [] },
            cache: config.map { Answers.from($0).suggestions },
            report: { TypingAssistanceStatus.note($0, for: .suggestions) },
            complete: client.map { client in
                { system, user in try await client.complete(system: system, user: user, timeout: Self.assistanceTimeout) }
            }
        )
    }

    // MARK: - Proofreading

    private nonisolated static let proofreadingTimeout: TimeInterval = 12

    /// Without the user's agreement it only knows misspelled English.
    private func makeProofreader(_ config: LLMEndpointConfig?, _ corrections: CorrectionLearner?, _ isWord: @escaping (String) -> Bool) -> Proofreader {
        let client = config.map(ChatClient.personal)
        return Proofreader(
            service: config.map { URL(string: $0.baseURL)?.host ?? $0.provider } ?? "",
            timing: .init(timeout: .seconds(Self.proofreadingTimeout)),
            memory: proofreadingMemory,
            mode: { SharedSettings.keyboardProofreading },
            read: { [weak self] in self?.proofreadingField() ?? .failure(.init(problem: .nothing)) },
            isBusy: { [weak self] in self.map { $0.phase != .idle || $0.applying || $0.commander != nil || $0.correction != .none || $0.isTypingBusy() } ?? true },
            mayAsk: { [weak self] in self?.hasFullAccess == true && SharedSettings.sendsTextAroundCursor && config.map { KeyboardSetupStore.stillAgreed(to: $0, for: .assist, .proofreading) } ?? false },
            isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent,
            isWord: isWord,
            isKnownName: { SharedSettings.keyboardNames.contains($0) },
            leavesAlone: { [weak self] in self?.leavesWordAlone($0) ?? false },
            replace: { [weak self] in self?.proofread($0, into: $1) },
            learn: { edit in
                guard let corrections, corrections.mayLearn(), ProofreadingPolicy.isLatin(edit.original), ProofreadingPolicy.isLatin(edit.replacement), !(edit.original + edit.replacement).contains(" ") else { return }
                corrections.history.record(word: edit.original, right: edit.replacement)
            }
        ) { system, user in
            guard let client else { throw URLError(.userAuthenticationRequired) }
            return try await client.complete(system: system, user: user, timeout: Self.proofreadingTimeout)
        }
    }

    /// Under the rules for rewriting without a selection. Only plain text is
    /// looked over by itself: not addresses, search words, or where the app
    /// turned correction off.
    private func proofreadingField() -> Result<Proofreader.Field, Proofreader.Failure> {
        guard let proxy = controller?.proxy, let id = proxy.documentID, suggestionContext() != nil else { return .failure(.init(problem: .privateText)) }
        guard SharedSettings.intelliSenseContext else { return .failure(.init(problem: .mayNotRead)) }
        guard (proxy.selectedText ?? "").isEmpty else { return .failure(.init(problem: .nothing)) }
        let field = self.field
        let isSearch = field.returnKey == .search || field.returnKey == .go || (proxy.keyboardType ?? .default) == .webSearch
        return .success(.init(id: id, before: proxy.documentContextBeforeInput ?? "", allowsAutomatic: field.kind == .text && field.correctsWords && !isSearch))
    }

    /// `old` was just found to stand right before the cursor.
    private func proofread(_ old: String, into new: String) {
        guard let proxy = controller?.proxy else { return }
        controller?.fieldEdited()
        applying = true
        for _ in old { proxy.deleteBackward() }
        proxy.insertText(new)
        applying = false
        onTextEdited(true)
        // The undo key takes back what was dictated, with its fixes. They have
        // an undo of their own.
        guard lastClear == nil, lastCorrection == nil, let fixed = lastInsertion?.replacingEnd(old, with: new) else { return invalidateUndo() }
        lastInsertion = fixed
    }

    /// What the user picked out is corrected as a whole.
    var hasSelection: Bool { !(controller?.proxy.selectedText ?? "").isEmpty }

    // MARK: - Rewriting

    private nonisolated static let rewriteTimeout: TimeInterval = 20

    private func rewriter(for config: LLMEndpointConfig) -> Rewriter {
        let client = ChatClient.personal(config)
        return Rewriter(
            target: SharedSettings.translationTarget,
            service: URL(string: config.baseURL)?.host ?? config.provider,
            timeout: .seconds(Self.rewriteTimeout),
            read: { [weak self] in self?.rewriteSource() ?? .failure(.init(problem: .nothing)) },
            isUnchanged: { [weak self] in self?.isStillThere($0) ?? false },
            mayAsk: { KeyboardSetupStore.stillAgreed(to: config, for: .assist, .rewriting) },
            replace: { [weak self] in self?.replace($0, with: $1) }
        ) { system, user in
            try await client.complete(system: system, user: user, timeout: Self.rewriteTimeout)
        }
    }

    /// The selection, or the text before the cursor, under the same rules as
    /// for suggestions. With Field Context off only what the user selected.
    private func rewriteSource() -> Result<RewriteSource, Rewriter.Failure> {
        guard let proxy = controller?.proxy, suggestionContext() != nil else { return .failure(.init(problem: .privateText)) }
        rewriteDocument = proxy.documentID
        let selected = proxy.selectedText ?? ""
        if selected.isEmpty, !SharedSettings.intelliSenseContext { return .failure(.init(problem: .needsSelection)) }
        let source = selected.isEmpty
            ? RewriteSource(proxy.documentContextBeforeInput ?? "", isSelection: false)
            : RewriteSource(selected, isSelection: true)
        if source.text.isEmpty { return .failure(.init(problem: .nothing)) }
        if source.text.count > RewriteSource.maxLength { return .failure(.init(problem: .tooLong)) }
        if IntelliSenseSensitiveTextScanner.containsSensitiveContent(source.text) { return .failure(.init(problem: .privateText)) }
        return .success(source)
    }

    private func isStillThere(_ source: RewriteSource) -> Bool {
        guard let proxy = controller?.proxy, proxy.isIn(rewriteDocument) else { return false }
        return source.isStill(selected: proxy.selectedText ?? "", before: proxy.documentContextBeforeInput ?? "")
    }

    /// Only after the user has seen `text` and `source` was found unchanged.
    private func replace(_ source: RewriteSource, with text: String) {
        guard let proxy = controller?.proxy else { return }
        controller?.fieldEdited()
        applying = true
        if !source.isSelection {
            for _ in 0..<source.original.count { proxy.deleteBackward() }
        }
        proxy.insertText(text)
        applying = false
        recordInsertion(text, replacing: source.original)
        leaveCorrection()
        dropClipboardSuggestion()
        show(L("已替换 · 可撤销", "Replaced · Undo available"), kind: .success, duration: 1.5)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// The field stays as it is. The copy is the user's own words, so it is
    /// offered neither for pasting nor for a reply.
    func copyCorrection(_ text: String) {
        UIPasteboard.general.string = text
        let count = UIPasteboard.general.changeCount
        ClipboardMemory.handledCount = count
        ClipboardMemory.answeredCount = count
        refreshClipboard()
        show(L("已复制，原文没动", "Copied. Your text is unchanged"), kind: .success, duration: 1.5)
    }

    // MARK: - Replying

    private nonisolated static let screenshotTimeout: TimeInterval = 30

    private func makeReplier(for config: LLMEndpointConfig, _ habits: PersonalHabits) -> Replier {
        let client = ChatClient.personal(config)
        return Replier(
            service: URL(string: config.baseURL)?.host ?? config.provider,
            timeout: .seconds(Self.rewriteTimeout),
            screenshotTimeout: .seconds(Self.screenshotTimeout),
            peek: { [weak self] in self?.replyPreview() ?? ReplyPreview(kind: .nothing) },
            read: { [weak self] in self?.replySource(habits, mayReadPicture: KeyboardSetupStore.stillAgreed(to: config, for: .assist, .replyingToScreenshots)) ?? .failure(.init(problem: .privateField)) },
            habits: { habits.context(before: $0) },
            isSameField: { [weak self] in self?.isInReplyField ?? false },
            mayAsk: { [weak self] in self?.hasFullAccess == true && KeyboardSetupStore.stillAgreed(to: config, for: .assist, .replying) },
            insert: { [weak self] in self?.insertReply($0) },
            screenshots: ScreenshotSteps(
                prepare: ScreenshotReader.prepare,
                isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent,
                view: { system, user, jpeg in
                    try await client.complete(system: system, user: user, jpeg: jpeg, timeout: Self.screenshotTimeout)
                }
            )
        ) { system, user in
            try await client.complete(system: system, user: user, timeout: Self.rewriteTimeout)
        }
    }

    /// The field is looked at first: in a private one the clipboard isn't
    /// even read.
    private func replySource(_ habits: PersonalHabits, mayReadPicture: Bool) -> Result<ReplySource, Replier.Failure> {
        guard let proxy = controller?.proxy, let typed = suggestionContext() else { return .failure(.init(problem: .privateField)) }
        replyDocument = proxy.documentID
        replyCopy = UIPasteboard.general.changeCount
        var copied = ""
        var picture: Data?
        switch readCopied(mayReadPicture: mayReadPicture) {
        case .text(let text): copied = text
        case .picture(let data): picture = data
        case .unagreedPicture: return .failure(.init(problem: .pictureNotAgreed))
        case .concealed: return .failure(.init(problem: .privateCopy))
        case .none: return .failure(.init(problem: .nothingCopied))
        }
        let personal = habits.context(before: typed)
        let source = ReplySource(message: copied, typed: typed, recent: personal.recent, phrases: personal.phrases, picture: picture)
        // What a picture says is checked once it has been read.
        if picture != nil { return .success(source) }
        if source.message.isEmpty { return .failure(.init(problem: .nothingCopied)) }
        if source.message.count > ReplySource.maxLength { return .failure(.init(problem: .tooLong)) }
        if IntelliSenseSensitiveTextScanner.containsSensitiveContent(source.message) { return .failure(.init(problem: .privateCopy)) }
        return .success(source)
    }

    private var isInReplyField: Bool {
        guard let proxy = controller?.proxy else { return false }
        return proxy.isIn(replyDocument)
    }

    /// Inserted at the cursor like a paste. Return is never pressed.
    private func insertReply(_ draft: String) {
        guard let proxy = controller?.proxy else { return }
        let replaced = proxy.selectedText
        let text = ReplyRequest.joined(draft, after: proxy.documentContextBeforeInput ?? "")
        controller?.fieldEdited()
        proxy.insertText(text)
        recordInsertion(text, replacing: replaced)
        leaveCorrection()
        putCopyAway()
        show(L("已插入，还没发送 · 可撤销", "Inserted, not sent · Undo available"), kind: .success, duration: 1.5)
    }

    /// Fields that say what they are for hold names, addresses and accounts,
    /// not talk: nothing there is remembered or sent.
    private func suggestionContext() -> String? {
        privacy == .ordinary ? rankingContext() : nil
    }

    /// What the text model may see before the cursor, or nil where it may
    /// not even see what is being typed.
    private func rankingContext() -> String? {
        guard let proxy = controller?.proxy, !isSensitiveField else { return nil }
        let before = String((proxy.documentContextBeforeInput ?? "").suffix(FieldContext.beforeLimit))
        guard !IntelliSenseSensitiveTextScanner.containsSensitiveContent(before) else { return nil }
        return SharedSettings.intelliSenseContext ? before : ""
    }

    private var isSensitiveField: Bool { privacy == .secret }

    private var privacy: FieldPrivacy {
        guard let proxy = controller?.proxy else { return .secret }
        let contentType = proxy.textContentType ?? nil
        // Card numbers, codes and amounts often come without a content
        // type, only a digit pad. Nothing typed there needs context.
        let isDigitPad = (proxy.keyboardType ?? nil).map(Self.digitPads.contains) ?? false
        return FieldPrivacy(
            isKnown: proxy.documentID != nil,
            isSecret: isDigitPad || contentType.map(Self.sensitiveContentTypes.contains) ?? false,
            hasPurpose: contentType != nil
        )
    }

    /// Fields whose text must never leave the phone. Secure fields don't
    /// even get a third-party keyboard; these are the rest.
    private static let sensitiveContentTypes: Set<UITextContentType> = [
        .password, .newPassword, .oneTimeCode,
        .creditCardNumber, .creditCardSecurityCode, .creditCardExpiration,
    ]

    /// Phone pads never get a third-party keyboard, so they aren't here.
    private static let digitPads: Set<UIKeyboardType> = [.numberPad, .decimalPad, .asciiCapableNumberPad]

    // MARK: - Commands

    /// From here on what is said is a command. Whatever keeps it from being
    /// carried out is said now, not after the user has talked.
    private func becomeCommand() {
        guard phase == .recording(locked: false), let requestID else { return }
        commander = makeCommander()
        lacksCommands = commander == nil
        guard let commander, commander.mayStart() else {
            diag("不能用命令，取消录音", "Commands aren't available, cancelling")
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            cancelFromKey()
            return
        }
        diag("按住进入命令 \(KeyboardDiagnostics.short(requestID))", "Held, so \(KeyboardDiagnostics.short(requestID)) is a command")
        isCommand = true
        correctionInFlight = nil
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        #if DEBUG
        if SharedSettings.keyboardDemo { return }
        #endif
        if let dictation {
            dictation.isCommand = true
        } else {
            var command = KeyboardCommand(kind: .command, requestID: requestID)
            // Commands are read in order of their time in milliseconds, and
            // VoiceOver sends the start in the same one.
            command.sentAt = Date().addingTimeInterval(0.002)
            DictationChannel.send(command)
        }
    }

    private func makeCommander() -> VoiceCommander? {
        commander?.close()
        #if DEBUG
        if SharedSettings.keyboardDemo { return demoCommander() }
        #endif
        guard let config = KeyboardSetupStore.agreed.assist, KeyboardSetupStore.stillAgreed(to: config, for: .assist, .commanding) else { return nil }
        let client = ChatClient.personal(config)
        return commandRunner(
            service: URL(string: config.baseURL)?.host ?? config.provider,
            mayAsk: { [weak self] in self?.hasFullAccess == true && KeyboardSetupStore.stillAgreed(to: config, for: .assist, .commanding) }
        ) { system, user in
            try await client.complete(system: system, user: user, timeout: Self.rewriteTimeout)
        }
    }

    private func commandRunner(service: String, mayAsk: @escaping () -> Bool, complete: @escaping ModelQuestions.Complete) -> VoiceCommander {
        VoiceCommander(
            service: service,
            timeout: .seconds(Self.rewriteTimeout),
            mayAsk: mayAsk,
            isPrivate: { [weak self] in self?.suggestionContext() == nil },
            read: { [weak self] in self?.commandSource(for: $0) ?? .failure(.init(problem: .privateField)) },
            isSameField: { [weak self] in
                guard let self, let proxy = self.controller?.proxy else { return false }
                return proxy.isIn(self.commandDocument)
            },
            isUnchanged: { [weak self] in
                guard let proxy = self?.controller?.proxy else { return false }
                return $0.isStill(selected: proxy.selectedText ?? "", before: proxy.documentContextBeforeInput ?? "")
            },
            insert: { [weak self] in self?.insert($0) },
            complete: complete
        )
    }

    /// The field is looked at first: in a private one the clipboard isn't
    /// even read, nor for a command that has no use for it.
    private func commandSource(for instruction: String) -> Result<CommandSource, VoiceCommander.Failure> {
        guard let proxy = controller?.proxy, let context = suggestionContext() else { return .failure(.init(problem: .privateField)) }
        let isSensitive = IntelliSenseSensitiveTextScanner.containsSensitiveContent
        guard !isSensitive(instruction) else { return .failure(.init(problem: .privateText)) }
        var source = CommandSource(selection: proxy.selectedText ?? "", before: context, allowsLineBreaks: !field.returnKey.submits)
        guard source.selection.count <= CommandSource.maxLength else { return .failure(.init(problem: .tooLong)) }
        guard !isSensitive(source.selection) else { return .failure(.init(problem: .privateText)) }
        if source.selection.isEmpty, SharedSettings.intelliSenseContext {
            // All of it, where it is short enough to be changed.
            let whole = proxy.documentContextBeforeInput ?? ""
            if whole.count <= RewriteSource.maxLength, !isSensitive(whole) {
                source.before = whole
                source.canReplaceBefore = !whole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            source.lastSentence = CommandRequest.correctedSentence(instruction, in: source.before)
        }
        guard CommandRequest.usesCopied(instruction) else { return .success(source) }
        switch readCopied(mayReadPicture: false) {
        case .text(let text):
            let copied = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard copied.count <= ReplySource.maxLength else { return .failure(.init(problem: .tooLong)) }
            guard !isSensitive(copied) else { return .failure(.init(problem: .privateText)) }
            if !copied.isEmpty { source.copied = copied }
        case .concealed: return .failure(.init(problem: .privateText))
        case .picture, .unagreedPicture, .none: break
        }
        // "回复二姨说我周末到" says enough by itself.
        if source.copied == nil, CommandRequest.needsCopied(instruction) { return .failure(.init(problem: .nothingCopied)) }
        return .success(source)
    }

    /// The words of a command have been recognized. The field it was said for
    /// is the one where the recording began.
    private func carryOut(_ spoken: String) {
        noteField()
        commandDocument = startField.id
        resetToIdle()
        commander?.run(spoken)
    }

    /// Only after the user has seen it and tapped. Return is never pressed.
    private func insert(_ result: CommandResult) {
        guard let proxy = controller?.proxy else { return }
        var text = result.text
        var replaced = result.placement.replaced
        controller?.fieldEdited()
        applying = true
        switch result.placement {
        case .atCursor:
            text = ReplyRequest.joined(text, after: proxy.documentContextBeforeInput ?? "")
        case .overSelection(let selection):
            text = RewriteSource(selection, isSelection: true).replacement(with: text)
        case .overBefore(let source):
            text = source.replacement(with: text)
            replaced = source.original
            for _ in 0..<source.original.count { proxy.deleteBackward() }
        }
        proxy.insertText(text)
        applying = false
        recordInsertion(text, replacing: replaced)
        leaveCorrection()
        dropClipboardSuggestion()
        show(L("已插入，还没发送 · 可撤销", "Inserted, not sent · Undo available"), kind: .success, duration: 1.5)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    func closeCommand() {
        commander?.close()
        commander = nil
        lacksCommands = false
    }

    // MARK: - Mic

    func micPressed() {
        guard hasFullAccess else { return }
        diag("按下麦克风（\(phaseDescription)，\(liveness)）", "Mic pressed (\(phaseDescription), \(liveness))")
        switch phase {
        case .idle:
            let setup = setupForNewRun()
            // While still checking, recording starts at once: an app that is
            // gone doesn't confirm it, and is opened then.
            if setup != nil || liveness != .needsApp {
                // A new dictation replaces whatever an undo took out.
                redo = nil
                clearRedoDocument = nil
                canRedo = false
                closeCommand()
                startRecording(setup: setup)
                if phase == .recording(locked: false) { beginPress() }
            } else {
                openApp(reason: L("会话未就绪", "session not ready"))
            }
        case .recording(locked: true):
            stopRecording()
        default:
            break
        }
    }

    func micMoved(by dx: CGFloat) {
        guard var press, phase == .recording(locked: false) else { return }
        let crossed = press.move(by: dx)
        self.press = press
        if crossed {
            KeyFeedback.playCrossing(entering: press.isCancelling)
            isCancelling = press.isCancelling
        }
        let pull = (max(0, min(1, -dx / MicPress.cancelDistance)) * 10).rounded() / 10
        if pull != cancelPull { cancelPull = pull }
    }

    /// Recording goes on without the finger unless it slid to cancel, or the
    /// system took the touch away.
    func micReleased(after held: TimeInterval, cancelled: Bool = false) {
        endPress()
        guard phase == .recording(locked: false), var press else { return }
        let release = press.release(after: held)
        self.press = nil
        guard !cancelled, case .record(let voiceMode) = release else {
            diag("松开麦克风（取消）", "Mic released (cancel)")
            cancelFromKey()
            return
        }
        if voiceMode == .command, !isCommand {
            becomeCommand()
            guard phase == .recording(locked: false) else { return }
        }
        diag("松开麦克风（\(isCommand ? "命令" : "听写")，继续录音）", "Mic released (\(isCommand ? "command" : "dictation"), still recording)")
        phase = .recording(locked: true)
    }

    /// Without a finger: for VoiceOver, and to say a command again.
    func startCommand() {
        guard phase == .idle else { return }
        closeCommand()
        micPressed()
        guard phase == .recording(locked: false) else { return }
        micReleased(after: MicPress.holdTime)
    }

    private func beginPress() {
        press = MicPress()
        holdTimer?.cancel()
        holdTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MicPress.holdTime))
            guard !Task.isCancelled, let self, var press = self.press, self.phase == .recording(locked: false) else { return }
            guard press.hold(for: MicPress.holdTime) else { return }
            self.press = press
            self.becomeCommand()
        }
    }

    private func endPress() {
        holdTimer?.cancel()
        holdTimer = nil
        isCancelling = false
        cancelPull = 0
    }

    #if DEBUG
    private var demoTask: Task<Void, Never>?

    /// A scripted dictation: syllable-shaped levels and a growing transcript.
    private func startDemo() {
        let sentence = L(
            "明天下午三点的会改到四点，记得通知设计组，顺便把新版本的发布计划也同步一下",
            "Move tomorrow's 3 PM meeting to 4 and let the design team know, and share the release plan too"
        )
        requestID = UUID()
        startField = FieldMark(controller?.proxy.documentID)
        liveText = ""
        notice = nil
        microphone.begin(.app)
        phase = .recording(locked: false)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        demoTask?.cancel()
        demoTask = Task {
            let started = Date()
            while !Task.isCancelled, case .recording = phase {
                let t = Date().timeIntervalSince(started)
                let speaking = t > 0.8
                if t > 0.5, isPreparing { microphone.appRecords(level: 0) }
                let syllable = abs(sin(t * 9)) * (0.55 + 0.35 * sin(t * 1.7))
                level = speaking ? Float(0.25 + syllable * 0.6) : 0.05
                meter.current = level
                if speaking {
                    let count = min(sentence.count, Int((t - 0.8) * 5.5))
                    liveText = String(sentence.prefix(count))
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    /// Answers like a text model would, without one.
    private func demoCommander() -> VoiceCommander {
        commandRunner(service: "demo.type4me.app", mayAsk: { true }) { _, _ in
            try await Task.sleep(for: .seconds(1.2))
            let text = L("妈，我周末回来吃饭，周六中午到。", "Mom, I'm coming home for dinner this weekend. I'll be there Saturday noon.")
            return String(decoding: try JSONEncoder().encode(["intent": "write", "text": text]), as: UTF8.self)
        }
    }

    private func stopDemo() {
        demoTask?.cancel()
        phase = .processing
        level = 0
        meter.current = 0
        let text = liveText
        demoTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            if isCommand {
                carryOut(text)
                return
            }
            if !text.isEmpty {
                let ending = L("。", ".")
                controller?.fieldEdited()
                controller?.proxy.insertText(text + ending)
                recordInsertion(text + ending)
                show(L("已完成", "Done"), kind: .success, duration: 1.1)
            }
            resetToIdle()
        }
    }
    #endif

    /// The done key beside the mic, once the finger is off it.
    func finishFromKey() {
        guard phase == .recording(locked: true) else { return }
        diag("点了完成键", "Done key tapped")
        stopRecording()
    }

    /// The cancel key that replaces undo while recording.
    func cancelFromKey() {
        guard case .recording = phase else { return }
        diag("点了取消键", "Cancel key tapped")
        #if DEBUG
        if SharedSettings.keyboardDemo { demoTask?.cancel(); resetToIdle(); return }
        #endif
        cancelRecording()
    }

    private func startRecording(setup: KeyboardSetup?) {
        dropClipboardSuggestion()
        #if DEBUG
        if SharedSettings.keyboardDemo { startDemo(); return }
        #endif
        guard let controller else { return }
        let id = UUID()
        requestID = id
        startField = FieldMark(controller.proxy.documentID)
        correctionInFlight = pendingCorrection()
        voiceLanguage = typingLanguage()
        liveText = ""
        level = 0
        notice = nil
        loggedFieldChange = false
        diag(
            "开始录音 \(KeyboardDiagnostics.short(id))（\(mode.rawValue)，\(voiceLanguage?.rawValue ?? "auto")\(correctionInFlight == nil ? "" : "，纠正")）",
            "Recording \(KeyboardDiagnostics.short(id)) (\(mode.rawValue), \(voiceLanguage?.rawValue ?? "auto")\(correctionInFlight == nil ? "" : ", correction"))"
        )
        microphone.begin(.app)
        phase = .recording(locked: false)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let recordsHere = startWebCapture(for: id)
        if recordsHere, let setup, startDictation(id, setup: setup) { return }
        sendStart(id, audioFromKeyboard: recordsHere)
    }

    private func sendStart(_ id: UUID, audioFromKeyboard: Bool) {
        DictationChannel.send(KeyboardCommand(
            kind: .start, requestID: id, mode: mode, language: voiceLanguage,
            field: correctionInFlight == nil && !isCommand ? fieldContext() : nil,
            correction: correctionInFlight?.request,
            isCommand: isCommand ? true : nil,
            audioFromKeyboard: audioFromKeyboard ? true : nil
        ))
        // If the app does not acknowledge, it is gone: fall back to opening it.
        watchdog?.cancel()
        watchdog = Task {
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled, requestID == id, case .recording = phase, !acknowledged else { return }
            giveUpOnApp(id)
        }
        acknowledged = false
    }

    /// The app never confirmed the recording. Withdrawn, so that it doesn't
    /// start recording once it is open.
    private func giveUpOnApp(_ id: UUID) {
        diag("App 1.2 秒内没确认录音 \(KeyboardDiagnostics.short(id))", "The app didn't confirm \(KeyboardDiagnostics.short(id)) within 1.2 s")
        DictationChannel.send(KeyboardCommand(kind: .cancel, requestID: id))
        resetToIdle()
        liveness = .needsApp
        openApp(reason: L("App 没确认录音", "the app didn't confirm"))
    }

    private var acknowledged = false
    private var appStreamsAudio = true

    private func stopRecording() {
        #if DEBUG
        if SharedSettings.keyboardDemo { stopDemo(); return }
        #endif
        if let dictation {
            finishHere(dictation)
            return
        }
        guard let requestID else { return }
        diag("结束录音 \(KeyboardDiagnostics.short(requestID))，等结果", "Stopped \(KeyboardDiagnostics.short(requestID)), waiting for the result")
        phase = .processing
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Read again on release, as the Mac refreshes before processing.
        let stop = KeyboardCommand(kind: .stop, requestID: requestID, field: isCommand ? nil : fieldContext())
        if webAudio != nil, let webCapture {
            // The app stops listening on this command, so the last audio
            // has to be there first.
            webCapture.stop {
                var stop = stop
                stop.sentAt = Date()
                DictationChannel.send(stop)
            }
        } else {
            DictationChannel.send(stop)
        }
        watchdog?.cancel()
        watchdog = Task {
            if !acknowledged {
                try? await Task.sleep(for: .milliseconds(1_200))
                guard !Task.isCancelled, self.requestID == requestID else { return }
                if !acknowledged { return giveUpOnApp(requestID) }
            }
            try? await Task.sleep(for: .seconds(SpeechRun.Limits.resultLimit(isStreaming: appStreamsAudio)))
            guard !Task.isCancelled, self.requestID == requestID else { return }
            diag("等结果超时 \(KeyboardDiagnostics.short(requestID))", "Timed out waiting for \(KeyboardDiagnostics.short(requestID))")
            resetToIdle()
            show(L("处理超时，没有拿到结果", "Timed out waiting for the result"), kind: .error)
        }
    }

    private func cancelRecording() {
        guard let requestID else { return }
        diag("取消录音 \(KeyboardDiagnostics.short(requestID))", "Cancelled \(KeyboardDiagnostics.short(requestID))")
        if dictation == nil { DictationChannel.send(KeyboardCommand(kind: .cancel, requestID: requestID)) }
        // Like the Mac bar: cancelling simply puts the keyboard back.
        resetToIdle()
    }

    // MARK: - In-keyboard recording (experimental)

    /// The hidden page is the largest thing here that can be made again: the
    /// next press does.
    func freeMemory() {
        CandidateModel.unload()
        guard phase == .idle else { return }
        webCapture?.tearDown()
        webCapture = nil
    }

    /// Loads the hidden page ahead of the first press. The microphone stays
    /// closed until then.
    private func prepareWebCapture() {
        guard webCapture == nil, SharedSettings.keyboardRecording, let view = controller?.view else { return }
        #if DEBUG
        if SharedSettings.keyboardDemo { return }
        #endif
        webCaptureFailed = false
        let capture = WebAudioCapture(in: view)
        capture.onStarted = { [weak self] rate in
            self?.microphone.keyboardOpened()
            self?.diag("键盘内录音已开麦（\(Int(rate)) Hz，\(SharedLog.memorySummary)）", "In-keyboard mic open (\(Int(rate)) Hz, \(SharedLog.memorySummary))")
        }
        capture.onAudio = { [weak self] pcm in self?.sendWebAudio(pcm) }
        capture.onFailure = { [weak self] reason in self?.webCaptureDidFail(reason) }
        webCapture = capture
        diag("键盘内录音已准备（\(SharedLog.memorySummary)）", "In-keyboard recording prepared (\(SharedLog.memorySummary))")
    }

    /// False when the app's microphone should record this run.
    private func startWebCapture(for id: UUID) -> Bool {
        // Gone after a memory warning.
        if !webCaptureFailed { prepareWebCapture() }
        guard let webCapture,
              KeyboardCapturePolicy.recordsInKeyboard(enabled: SharedSettings.keyboardRecording, failed: webCaptureFailed)
        else { return false }
        KeyboardAudio.removeAll()
        guard let writer = KeyboardAudio.Writer(requestID: id) else {
            diag("键盘内录音建不了音频目录，改用 App 录音", "Couldn't create the folder for in-keyboard audio; using the app's mic")
            captureNotice = Self.captureNotice(midway: false)
            return false
        }
        webAudio = writer
        microphone.begin(.keyboard)
        webCapture.start()
        diag("键盘内录音启动 \(KeyboardDiagnostics.short(id))", "Starting in-keyboard recording \(KeyboardDiagnostics.short(id))")
        return true
    }

    private func sendWebAudio(_ pcm: Data) {
        if let dictation {
            recognizeHere(pcm, in: dictation)
            return
        }
        guard webAudio != nil else { return }
        do {
            try webAudio?.append(pcm)
            DarwinNotifier.post(DarwinName.audio)
        } catch {
            webCaptureDidFail("write-failed: \(error.localizedDescription)")
        }
    }

    /// The app carries the same run on with its own microphone, so what was
    /// already said is kept.
    private func webCaptureDidFail(_ reason: String) {
        let chunks = dictation?.chunks ?? webAudio?.count ?? 0
        webCaptureFailed = true
        webAudio = nil
        // Whatever went wrong, no web view means no open microphone.
        webCapture?.tearDown()
        webCapture = nil
        diag(
            "键盘内录音失败：\(reason)（\(phaseDescription)，已发 \(chunks) 段）",
            "In-keyboard recording failed: \(reason) (\(phaseDescription), \(chunks) chunks sent)"
        )
        guard case .recording = phase, let requestID else { return }
        if let dictation {
            captureFailed(in: dictation)
            return
        }
        captureNotice = Self.captureNotice(midway: chunks > 0)
        microphone.begin(.takeOver)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        DictationChannel.send(KeyboardCommand(kind: .takeOver, requestID: requestID))
    }

    private static func captureNotice(midway: Bool) -> String {
        midway
            ? L("键盘录音中断，已改用 App 录音", "Keyboard mic cut out; using the app's")
            : L("键盘录音没启动，已改用 App 录音", "Keyboard mic didn't start; using the app's")
    }

    /// Closes the microphone and drops audio the app no longer wants.
    private func endWebCapture() {
        captureNotice = nil
        guard webAudio != nil else { return }
        webAudio = nil
        webCapture?.stop()
        KeyboardAudio.removeAll()
    }

    private func resetToIdle() {
        watchdog?.cancel()
        endWebCapture()
        if dictation != nil || handedOver != nil {
            dictation?.cancel()
            dictation = nil
            handedOver = nil
            KeyboardAudio.removeAll()
        }
        endPress()
        press = nil
        requestID = nil
        correctionInFlight = nil
        isCommand = false
        phase = .idle
        liveText = ""
        level = 0
        meter.current = 0
    }

    // MARK: - Dictating without the app (experimental)

    /// The copy of the app's setup, nil while the switch is off.
    private func keyboardSetup() -> KeyboardSetup? {
        guard SharedSettings.keyboardRecording else { return nil }
        #if DEBUG
        if SharedSettings.keyboardDemo { return nil }
        #endif
        guard let setup = KeyboardSetupStore.dictation.load(), PhoneASR.config(for: setup.asr) != nil else { return nil }
        return setup
    }

    /// Read for every run, so a service changed or an agreement withdrawn in
    /// the app counts at once. nil leaves the run to the app.
    private func setupForNewRun() -> KeyboardSetup? {
        let setup = keyboardSetup()
        dictatesHere = setup != nil
        // After a failed recording the app's microphone does the next run if
        // it can; otherwise trying again here beats opening the app.
        guard let setup, !webCaptureFailed || liveness != .ready else { return nil }
        prepareWebCapture()
        return webCapture == nil ? nil : setup
    }

    private func startDictation(_ id: UUID, setup: KeyboardSetup) -> Bool {
        // Not in the stored copy, so words taken out of the file go away.
        var setup = setup
        setup.hotwords = UserContext.merged(own: setup.hotwords, synced: ContextSync.shared.hotwords)
        guard let run = KeyboardDictation(
            requestID: id, mode: mode, language: voiceLanguage,
            field: correctionInFlight == nil ? fieldContext() : nil,
            correction: correctionInFlight?.request,
            setup: setup,
            log: { [weak self] in self?.diag($0, $0) },
            onText: { [weak self] in
                guard let self, self.dictation?.requestID == id else { return }
                self.liveText = $0
            }
        ) else { return false }
        dictation = run
        if !run.isStreaming { liveText = L("录音中 · 点完成后识别", "Recording · text when you tap Done") }
        if let limit = run.recordingLimit {
            run.limitTask = Task { [weak self, weak run] in
                try? await Task.sleep(for: .seconds(limit))
                guard !Task.isCancelled, let self, let run else { return }
                self.finishHere(run, note: L("到了单次录音的时长上限，已自动结束", "Reached the recording limit, so recording stopped"))
            }
        }
        diag("在键盘内识别（\(run.service)，\(run.isStreaming ? "实时" : "整段")）", "Recognizing in the keyboard (\(run.service), \(run.isStreaming ? "streaming" : "batch"))")
        return true
    }

    private func recognizeHere(_ pcm: Data, in run: KeyboardDictation) {
        run.send(pcm)
        do {
            try webAudio?.append(pcm)
        } catch {
            // Only costs the second chance in the app.
            run.isSaved = false
        }
        guard case .recording = phase else { return }
        level = KeyboardAudio.level(of: pcm)
        meter.current = level
        if run.chunks.isMultiple(of: 10), KeyboardRunPolicy.isLowOnMemory(availableMB: SharedLog.availableMB) {
            diag("内存不够了，提前结束（\(SharedLog.memorySummary)）", "Low on memory, stopping early (\(SharedLog.memorySummary))")
            finishHere(run, note: L("内存不足，录音提前结束", "Low on memory, so recording stopped early"))
        }
    }

    private func captureFailed(in run: KeyboardDictation) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        switch KeyboardRunPolicy.afterCaptureFailure(chunks: run.chunks, appReady: liveness == .ready) {
        case .finish:
            finishHere(run, note: L("录音中断，只识别了前面的内容", "Recording was cut off, so only the first part was used"))
        case .useApp:
            run.cancel()
            dictation = nil
            liveText = ""
            captureNotice = Self.captureNotice(midway: false)
            microphone.begin(.app)
            sendStart(run.requestID, audioFromKeyboard: false)
        case .fail:
            resetToIdle()
            show(L("键盘录音没启动，请再按一次", "Keyboard mic didn't start. Try again"), kind: .error)
        }
    }

    private func finishHere(_ run: KeyboardDictation, note: String? = nil) {
        guard dictation === run, case .recording = phase else { return }
        diag("结束录音 \(KeyboardDiagnostics.short(run.requestID))，在键盘内识别（\(SharedLog.memorySummary)）", "Stopped \(KeyboardDiagnostics.short(run.requestID)), recognizing in the keyboard (\(SharedLog.memorySummary))")
        run.limitTask?.cancel()
        if !run.isCommand, let field = fieldContext() { run.field = field }
        phase = .processing
        level = 0
        meter.current = 0
        if !run.isStreaming { liveText = "" }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Holds on to the model: the text has to end up somewhere even when
        // the keyboard is gone by then.
        let stoppedAt = Date()
        let recognize = {
            run.task = Task {
                let heard = await run.recognize()
                await self.settle(run, heard: heard, note: note, canHandOver: true, timing: DictationTiming(stoppedAt: stoppedAt, heardAt: Date()))
            }
        }
        if let webCapture { webCapture.stop(then: recognize) } else { recognize() }
    }

    /// `heard` is final: use it, or let the app try, or say what went wrong.
    private func settle(_ run: KeyboardDictation, heard: SpeechRun.Outcome, note: String?, canHandOver: Bool, timing: DictationTiming? = nil) async {
        guard run.isDetached || dictation === run else { return }
        diag(
            "键盘内识别结束：\(heard.text.count) 字\(heard.error.map { "，\($0)" } ?? "")（\(SharedLog.memorySummary)）",
            "Recognition in the keyboard ended: \(heard.text.count) characters\(heard.error.map { ", \($0)" } ?? "") (\(SharedLog.memorySummary))"
        )
        let step = KeyboardRunPolicy.next(
            text: heard.text, error: heard.error,
            canHandOver: canHandOver && !run.isDetached && run.isSaved && run.chunks > 0 && liveness == .ready
        )
        var note = note
        switch step {
        case .handOver:
            handOver(run, heard: heard, note: note)
            return
        case .fail:
            if run.isDetached { return }
            resetToIdle()
            show(heard.error ?? L("没有听到内容", "Didn't hear anything"), kind: .error)
            return
        case .use(let isPartial):
            if isPartial { note = L("识别中断，可能不完整", "Recognition broke off, so this may be incomplete") }
        }

        if run.isCommand {
            carryOut(heard.text)
            return
        }

        if let request = run.correction {
            let result = await run.correct(request, spoken: heard.text)
            guard dictation === run else { return }
            switch result {
            case .replace(let outcome):
                let again = correctionInFlight?.again ?? false
                correctionInFlight = nil
                await applyCorrection(outcome, request: request, again: again)
                resetToIdle()
            case .failed(let message):
                resetToIdle()
                show(message, kind: .error)
            }
            return
        }

        let result = await run.process(heard.text)
        guard run.isDetached || dictation === run else { return }
        note = note ?? result.note
        if let summary = timing?.summary() { diag(summary, summary) }
        let entryID = UUID()
        var delivered = HistoryEntry.Delivery.failed
        if run.isDetached {
            hold(UndeliveredText(id: entryID, text: result.text, spoken: result.spoken, reason: .keyboardClosed, record: .history(entryID)))
        } else if deliver(result.text, spoken: result.spoken, note: note, record: .history(entryID), tellsApp: false) == .inserted {
            delivered = .inserted
        }
        KeyboardInbox.add(KeyboardInbox.Item(entry: HistoryEntry(
            id: entryID, mode: run.mode, rawText: heard.text, finalText: result.text, delivered: delivered, note: note
        )))
        DarwinNotifier.post(DarwinName.inbox)
        if !run.isDetached { resetToIdle() }
    }

    /// The service failed here but the app's session is on: it recognizes
    /// the saved recording as if it had just come in.
    private func handOver(_ run: KeyboardDictation, heard: SpeechRun.Outcome, note: String?) {
        diag("键盘内识别失败，交给 App \(KeyboardDiagnostics.short(run.requestID))", "Recognition failed here, handing \(KeyboardDiagnostics.short(run.requestID)) to the app")
        dictation = nil
        handedOver = (run, heard, note)
        captureNotice = L("键盘内识别失败，已改用 App 识别", "Recognition failed in the keyboard; the app did it")
        acknowledged = false
        let id = run.requestID
        let start = KeyboardCommand(
            kind: .start, requestID: id, mode: run.mode, language: run.language,
            field: run.isCommand ? nil : run.field, correction: run.isCommand ? nil : run.correction,
            isCommand: run.isCommand ? true : nil,
            audioFromKeyboard: true, replaysAudio: true
        )
        var stop = KeyboardCommand(kind: .stop, requestID: id)
        // Commands are read in order of their time in milliseconds.
        stop.sentAt = start.sentAt.addingTimeInterval(0.002)
        DictationChannel.send(start, notify: false)
        DictationChannel.send(stop)
        watchdog?.cancel()
        watchdog = Task {
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled, requestID == id else { return }
            if !acknowledged {
                liveness = .needsApp
                takeBack(reason: "no answer")
                return
            }
            try? await Task.sleep(for: .seconds(SpeechRun.Limits.resultLimit(isStreaming: appStreamsAudio, replaysAudio: true)))
            guard !Task.isCancelled, requestID == id else { return }
            takeBack(reason: "timed out")
        }
    }

    /// The app couldn't do it either: settle for what the keyboard heard.
    @discardableResult
    private func takeBack(reason: String) -> Bool {
        guard let (run, heard, note) = handedOver else { return false }
        diag("App 也没能识别：\(reason)", "The app couldn't recognize it either: \(reason)")
        handedOver = nil
        watchdog?.cancel()
        captureNotice = nil
        DictationChannel.send(KeyboardCommand(kind: .cancel, requestID: run.requestID))
        dictation = run
        run.task = Task { await self.settle(run, heard: heard, note: note, canHandOver: false) }
        return true
    }

    /// The keyboard is going away with a result on its way. Let it finish,
    /// for the history, instead of dropping what was said.
    private func detachDictation() {
        guard let run = dictation else { return }
        dictation = nil
        // A correction or a command only makes sense in the field it was made in.
        guard run.correction == nil, !run.isCommand else {
            run.cancel()
            return
        }
        run.isDetached = true
        let task = run.task
        let done = DispatchSemaphore(value: 0)
        Task {
            await task?.value
            done.signal()
        }
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Finish the dictation") { expired in
            if expired { done.signal() } else { done.wait() }
        }
    }

    // MARK: - Words that went nowhere

    /// Keeps the words for the user to review. They stay out of the notice,
    /// which anyone looking at the screen could read.
    private func hold(_ item: UndeliveredText) {
        guard Self.waiting.add(item) else { return }
        diag("\(item.text.count) 字没有插入，等待查看", "\(item.text.count) characters not inserted, waiting for review")
        refreshUndelivered()
        if onScreen {
            UIAccessibility.post(notification: .announcement, argument: L("尚未插入，可在键盘上方查看", "Not inserted. Review it at the top of the keyboard"))
        }
    }

    /// The app may have finished while the keyboard was away.
    private func collectLeftRun() {
        guard let id = Self.leftRun, let state = DictationChannel.readState(), state.requestID == id else { return }
        switch state.phase {
        case .recording, .processing: return
        case .done:
            if state.correction == nil, let text = state.finalText {
                hold(UndeliveredText(id: id, text: text, spoken: state.spokenText, reason: .keyboardClosed, record: record(of: state, id)))
                report(.pending, for: .app(id))
            }
        case .idle, .failed: break
        }
        Self.leftRun = nil
    }

    /// Also whenever the field changes: a private one shows nothing of it.
    func refreshUndelivered() {
        Self.waiting.dropExpired()
        let latest = onScreen && hasFullAccess && !isSensitiveField ? Self.waiting.latest : nil
        let count = latest == nil ? 0 : Self.waiting.waiting.count
        if undelivered != latest { undelivered = latest }
        if undeliveredCount != count { undeliveredCount = count }
    }

    /// The field the review is over is where Insert Here means.
    func reviewUndelivered() { reviewedDocument = controller?.proxy.documentID }

    /// True once the words are in the field.
    @discardableResult
    func insertUndelivered(_ id: UUID) -> Bool {
        refreshUndelivered()
        guard phase == .idle, !applying, undelivered?.id == id, let controller else { return false }
        guard let document = controller.proxy.documentID else {
            show(L("输入框还没准备好，再试一次", "The text field isn't ready. Try again"), kind: .error)
            return false
        }
        guard document == reviewedDocument else {
            reviewedDocument = document
            show(L("输入框换了，再点一次插入到这里", "The text field changed. Tap again to insert here"), kind: .error)
            return false
        }
        guard let item = Self.waiting.take(id) else { return false }
        let replaced = controller.proxy.selectedText
        controller.fieldEdited()
        controller.proxy.insertText(item.text)
        recordInsertion(item.text, replacing: replaced, spoken: item.spoken)
        report(.inserted, for: item.record)
        refreshUndelivered()
        show(L("已插入", "Inserted"), kind: .success, duration: 1.1)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return true
    }

    func copyUndelivered(_ id: UUID) {
        guard undelivered?.id == id, let item = Self.waiting.take(id) else { return }
        UIPasteboard.general.string = item.text
        ClipboardMemory.handledCount = UIPasteboard.general.changeCount
        report(.copied, for: item.record)
        refreshUndelivered()
        show(L("已复制", "Copied"), kind: .success, duration: 1.1)
    }

    /// The history keeps it, as not inserted.
    func discardUndelivered(_ id: UUID) {
        _ = Self.waiting.take(id)
        refreshUndelivered()
    }

    /// By its entry where the app named it: the app may have been restarted
    /// by the time the user decides.
    private func record(of state: DictationState, _ run: UUID) -> UndeliveredText.Record {
        state.historyID.map(UndeliveredText.Record.history) ?? .app(run)
    }

    private func report(_ delivery: KeyboardCommand.Delivery, for record: UndeliveredText.Record?) {
        switch record {
        case .app(let run):
            DictationChannel.send(KeyboardCommand(kind: .delivered, requestID: run, mode: mode, delivery: delivery))
        case .history(let entry):
            KeyboardInbox.add(KeyboardInbox.Item(delivery: .init(entryID: entry, outcome: delivery.outcome)))
            DarwinNotifier.post(DarwinName.inbox)
        case nil: break
        }
    }

    /// Adds the word to the keyboard's copy now and to the app's vocabulary
    /// when the app next runs.
    private func rememberHere(_ word: String) -> Bool {
        guard var setup = keyboardSetup(), KeyboardInbox.add(KeyboardInbox.Item(hotword: word)) else { return false }
        DarwinNotifier.post(DarwinName.inbox)
        if !setup.containsHotword(word) {
            setup.hotwords.insert(word, at: 0)
            KeyboardSetupStore.dictation.save(setup)
        }
        if case .corrected(var done) = correction, done.replacement == word {
            done.remembered = true
            correction = .corrected(done)
        }
        return true
    }

    private func openApp(reason: String) {
        diag("跳转到 App：\(reason)", "Opening the app: \(reason)")
        openContainingApp(SharedContainer.Link.startSession)
    }

    private func openContainingApp(_ url: URL) {
        controller?.openContainingApp(url) { [weak self] in
            self?.diag("系统没能打开 App", "iOS didn't open the app")
            self?.show(L("没能打开 \(Brand.name)，请手动打开一次", "Couldn't open \(Brand.name). Open it yourself once"), kind: .error, duration: 3.5)
        }
    }

    // MARK: - State from the app

    private func stateDidChange() {
        guard let state = DictationChannel.readState() else { return }
        if state.instanceID != loggedAppInstance {
            if loggedAppInstance != nil {
                diag("App 重新启动过（会话\(state.sessionActive ? "开" : "关")）", "The app restarted (session \(state.sessionActive ? "on" : "off"))")
            }
            loggedAppInstance = state.instanceID
        }
        if let requestID, state.requestID == requestID, state.phase != loggedAppPhase {
            loggedAppPhase = state.phase
            var extra = ""
            if state.phase == .done { extra = L("，\(state.finalText?.count ?? 0) 字", ", \(state.finalText?.count ?? 0) characters") }
            if state.needsForeground { extra += L("，需要前台", ", needs the foreground") }
            if state.errorMessage != nil { extra += L("，带错误信息", ", with an error message") }
            diag(
                "App 报告 \(KeyboardDiagnostics.short(requestID))：\(state.phase.rawValue)\(extra)",
                "App reports \(KeyboardDiagnostics.short(requestID)): \(state.phase.rawValue)\(extra)"
            )
        }
        if let ping = pendingPing, state.pongFor == ping {
            pendingPing = nil
        }
        // Taking up a recording answers the question as well.
        if let requestID, state.requestID == requestID { pendingPing = nil }
        if pendingPing == nil {
            liveness = state.sessionActive ? .ready : .needsApp
        }
        if let word = pendingHotword, state.rememberedHotword == word {
            pendingHotword = nil
            if case .corrected(var done) = correction, done.replacement == word {
                done.remembered = true
                correction = .corrected(done)
            }
        }

        if onScreen { collectLeftRun() }
        guard let requestID, state.requestID == requestID else { return }
        acknowledged = true
        appStreamsAudio = state.isStreaming ?? true
        switch state.phase {
        case .recording:
            if isPreparing { microphone.appRecords(level: state.level) }
            liveText = state.liveText
            level = state.level
            meter.current = state.level
        case .processing:
            liveText = state.liveText
            if phase != .processing {
                // The app ended it by itself, at a service's length limit.
                if webAudio != nil { webCapture?.stop() }
                phase = .processing
            }
        case .done:
            if isCommand {
                carryOut(state.finalText ?? "")
                return
            }
            if let outcome = state.correction, let inFlight = correctionInFlight {
                // Stays "processing" until every edit has landed.
                watchdog?.cancel()
                correctionInFlight = nil
                Task {
                    await applyCorrection(outcome, request: inFlight.request, again: inFlight.again)
                    resetToIdle()
                }
                return
            }
            if let text = state.finalText { deliver(text, spoken: state.spokenText, note: state.errorMessage, record: record(of: state, requestID), tellsApp: true) }
            resetToIdle()
        case .failed:
            if takeBack(reason: state.errorMessage ?? state.phase.rawValue) { return }
            resetToIdle()
            if state.needsForeground {
                liveness = .needsApp
                openApp(reason: L("App 需要回到前台", "the app needs the foreground"))
            } else if let message = state.errorMessage {
                show(message, kind: .error)
            }
        case .idle:
            break
        }
    }

    @discardableResult
    private func deliver(_ text: String, spoken: String?, note: String?, record: UndeliveredText.Record, tellsApp: Bool) -> KeyboardCommand.Delivery? {
        guard let controller, let requestID else { return nil }
        noteField()
        let sameField = controller.proxy.isIn(startField.id), isKnown = controller.proxy.documentID != nil
        diag(
            "交付 \(KeyboardDiagnostics.short(requestID))：\(text.count) 字，\(sameField ? "插入" : isKnown ? "输入框已变，待查看" : "还没有文档，待查看")",
            "Delivering \(KeyboardDiagnostics.short(requestID)): \(text.count) characters, \(sameField ? "inserted" : isKnown ? "field changed, held" : "no document yet, held")"
        )
        if sameField {
            // Inserting types over a selection; read it right before, as
            // that is exactly what gets replaced.
            let replaced = controller.proxy.selectedText
            controller.fieldEdited()
            controller.proxy.insertText(text)
            recordInsertion(text, replacing: replaced, spoken: spoken)
            proofreader?.dictated(text)
            if tellsApp { report(.inserted, for: .app(requestID)) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if let note = note ?? captureNotice { show(note) } else { show(L("已完成", "Done"), kind: .success, duration: 1.1) }
        } else {
            // The user switched fields while we were processing, or may have;
            // never type into a place they did not dictate into, and leave the
            // clipboard alone.
            if tellsApp { report(.pending, for: .app(requestID)) }
            hold(UndeliveredText(id: requestID, text: text, spoken: spoken, reason: isKnown ? .fieldChanged : .fieldNotReady, record: record))
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        return sameField ? .inserted : .pending
    }

    // MARK: - Correction

    /// Called whenever the host's text or selection changes: a selection
    /// turns the mic into a correction, and moving off a fresh correction
    /// turns it back.
    func refreshSelection() {
        guard hasFullAccess, phase == .idle, !applying, let proxy = controller?.proxy else { return }
        let selected = proxy.selectedText ?? ""
        if !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard !isSensitiveField else {
                if correction != .none { correction = .none }
                return
            }
            let request = CorrectionRequest(
                selected: selected,
                textBefore: proxy.documentContextBeforeInput ?? "",
                textAfter: proxy.documentContextAfterInput ?? ""
            )
            if correction != .armed(request) { correction = .armed(request) }
            return
        }
        if case .corrected(let done) = correction, (proxy.documentContextBeforeInput ?? "").hasSuffix(done.replacement) {
            return
        }
        if correction != .none { correction = .none }
    }

    func exitCorrection() {
        foldTask?.cancel()
        correction = .none
    }

    var isCorrecting: Bool {
        correction != .none || correctionInFlight != nil
    }

    /// The caption under the orb while the request is processed.
    var processingLabel: String {
        if isCommand { return L("正在听懂命令…", "Making out your command…") }
        return correctionInFlight != nil ? L("正在纠正…", "Correcting…") : mode.processingLabel
    }

    private func pendingCorrection() -> (request: CorrectionRequest, again: Bool)? {
        switch correction {
        case .none:
            return nil
        case .armed(let request):
            return (request, false)
        case .corrected(let done):
            guard let proxy = controller?.proxy else { return nil }
            let before = proxy.documentContextBeforeInput ?? ""
            guard before.hasSuffix(done.replacement) else { return nil }
            return (CorrectionRequest(
                selected: done.replacement,
                textBefore: String(before.dropLast(done.replacement.count)),
                textAfter: proxy.documentContextAfterInput ?? "",
                attempts: done.rejected
            ), true)
        }
    }

    /// Positions below are characters from where the corrected word starts
    /// in the text as it was sent; edits further on never move earlier
    /// text, so every pass works from the end backwards.
    private func applyCorrection(_ outcome: CorrectionOutcome, request: CorrectionRequest, again: Bool) async {
        guard let proxy = controller?.proxy else { return }
        let old = request.selected
        let new = outcome.replacement
        let inPlace = again
            ? (proxy.selectedText ?? "").isEmpty && (proxy.documentContextBeforeInput ?? "").hasSuffix(old)
            : proxy.selectedText == old
        noteField()
        guard proxy.isIn(startField.id), inPlace else {
            hold(UndeliveredText(id: UUID(), text: new, reason: .selectionMoved))
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            correction = .none
            return
        }

        controller?.fieldEdited()
        applying = true
        defer { applying = false }
        if again {
            for _ in 0..<old.count { proxy.deleteBackward() }
        }
        proxy.insertText(new)

        // The same mistake elsewhere: after the word first, then before it.
        let delta = new.count - old.count
        var cursor = new.count
        var changed = [0]
        let others = CorrectionOccurrences.find(before: request.before, after: request.after, matching: old)
            .filter { outcome.also.contains($0.number) }
            .sorted { $0.offset > $1.offset }
        for other in others {
            let start = other.offset > 0 ? other.offset + delta : other.offset
            guard await swap(old, for: new, endingAt: start + old.count, cursor: &cursor) else { break }
            changed.append(other.offset)
        }
        let end = new.count + delta * changed.filter { $0 < 0 }.count
        proxy.adjustTextPosition(byCharacterOffset: end - cursor)

        lastInsertion = nil
        lastClear = nil
        redo = nil
        clearRedoDocument = nil
        canRedo = false
        lastCorrection = CorrectionUndo(old: old, new: new, starts: changed)
        canUndo = true
        correction = .corrected(Corrected(
            replacement: new,
            rejected: request.attempts + [old],
            count: changed.count,
            canRemember: !outcome.isHotword && Self.isHotwordSized(new)
        ))
        let message = changed.count > 1
            ? L("已改为「\(new)」· 共 \(changed.count) 处", "Changed to “\(new)” · \(changed.count) places")
            : L("已改为「\(new)」", "Changed to “\(new)”")
        show(message, kind: .success, duration: 1.1)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        foldCorrectionLater()
    }

    /// The result bar folds back into the dial after a few quiet seconds;
    /// selecting the word again brings correction back.
    private func foldCorrectionLater() {
        foldTask?.cancel()
        foldTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, phase == .idle, case .corrected = correction else { return }
            correction = .none
        }
    }

    /// Hotwords are words: up to five Chinese characters or two English
    /// words, without punctuation.
    static func isHotwordSized(_ text: String) -> Bool {
        guard !text.contains(where: { $0.isPunctuation || $0.isNewline }) else { return false }
        if text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
            return text.filter { !$0.isWhitespace }.count <= 5
        }
        return text.split(whereSeparator: \.isWhitespace).count <= 2
    }

    /// One correction, enough to put every place back.
    private struct CorrectionUndo {
        let old: String
        let new: String
        /// Where each changed place started before the change, the
        /// corrected word itself at 0.
        let starts: [Int]
    }

    private func undoCorrection(_ undo: CorrectionUndo) async {
        guard let proxy = controller?.proxy else { return }
        let delta = undo.new.count - undo.old.count
        // Where each place starts now that the earlier ones changed length.
        let now = undo.starts.map { start in start + delta * undo.starts.filter { $0 < start }.count }
        let mainStart = delta * undo.starts.filter { $0 < 0 }.count
        guard (proxy.documentContextBeforeInput ?? "").hasSuffix(undo.new) else {
            show(L("光标位置变了，没法撤销", "The cursor moved, so this can't be undone"), kind: .error)
            return
        }
        applying = true
        defer { applying = false }
        var cursor = mainStart + undo.new.count
        for start in now.sorted(by: >) {
            guard await swap(undo.new, for: undo.old, endingAt: start + undo.new.count, cursor: &cursor) else { break }
        }
        proxy.adjustTextPosition(byCharacterOffset: undo.old.count - cursor)
        correction = .none
        show(L("已撤销", "Undone"))
    }

    /// Moves to the end of `old` and swaps it for `new`, if `old` is really there.
    private func swap(_ old: String, for new: String, endingAt end: Int, cursor: inout Int) async -> Bool {
        guard let proxy = controller?.proxy else { return false }
        if end != cursor {
            proxy.adjustTextPosition(byCharacterOffset: end - cursor)
            cursor = end
        }
        // The proxy's context catches up a moment after the cursor moves.
        var found = false
        for _ in 0..<15 {
            if (proxy.documentContextBeforeInput ?? "").hasSuffix(old) { found = true; break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard found else { return false }
        controller?.fieldEdited()
        for _ in 0..<old.count { proxy.deleteBackward() }
        proxy.insertText(new)
        cursor = end - old.count + new.count
        return true
    }

    func rememberCorrection() {
        guard case .corrected(let done) = correction, !done.remembered else { return }
        let word = done.replacement
        foldCorrectionLater()
        if liveness != .ready, rememberHere(word) { return }
        pendingHotword = word
        DictationChannel.send(KeyboardCommand(kind: .rememberHotword, hotword: word))
        Task {
            try? await Task.sleep(for: .milliseconds(1_200))
            guard pendingHotword == word else { return }
            pendingHotword = nil
            if rememberHere(word) { return }
            show(L("没能记住，打开 \(Brand.name) 再试", "Couldn't remember it. Open \(Brand.name) and try again"), kind: .error)
        }
    }

    // MARK: - Keys

    func undoLastInsertion() {
        if let cleared = lastClear {
            guard isFieldReady() else { return }
            lastClear = nil
            canUndo = false
            restoreCleared(cleared)
            return
        }
        if let undo = lastCorrection {
            lastCorrection = nil
            canUndo = false
            Task { await undoCorrection(undo) }
            return
        }
        guard let controller, let insertion = lastInsertion else { return }
        let text = insertion.text
        let before = controller.proxy.documentContextBeforeInput ?? ""
        guard TextBeforeCursor.ends(before, with: text) else {
            show(L("光标位置变了，没法撤销", "The cursor moved, so this can't be undone"), kind: .error)
            invalidateUndo()
            return
        }
        controller.fieldEdited()
        for _ in 0..<text.count { controller.proxy.deleteBackward() }
        let (restored, next) = insertion.undone
        if !restored.isEmpty { controller.proxy.insertText(restored) }
        onTextEdited(!restored.isEmpty)
        lastInsertion = next
        if next != nil {
            show(L("已换回你说的原话 · 再撤销一次全部收回", "Back to what you said · Undo again to take it all back"))
            return
        }
        canUndo = false
        // The proxy's context updates after the edits land, so the anchor
        // comes from the text read before them.
        redo = Redo(
            insertion: insertion,
            field: FieldMark(controller.proxy.documentID),
            anchor: String((before.dropLast(text.count) + restored).suffix(Self.anchorLength))
        )
        canRedo = true
        show(L("已撤销 · 可重做", "Undone · Redo available"))
    }

    func redoUndoneInsertion() {
        guard isFieldReady() else { return }
        if let document = clearRedoDocument {
            clearRedoDocument = nil
            canRedo = false
            guard controller?.proxy.isIn(document) == true else {
                show(L("输入框换了，没法重做", "The text field changed, so this can't be redone"), kind: .error)
                return
            }
            Task { await clearField() }
            return
        }
        guard let controller, let redo else { return }
        let before = controller.proxy.documentContextBeforeInput ?? ""
        let replaced = redo.insertion.replaced ?? ""
        guard controller.proxy.isIn(redo.field.id),
              String(before.suffix(Self.anchorLength)) == redo.anchor,
              TextBeforeCursor.ends(before, with: replaced)
        else {
            show(L("光标位置变了，没法重做", "The cursor moved, so this can't be redone"), kind: .error)
            invalidateUndo()
            return
        }
        // Undo put the original selection back; take it out again.
        controller.fieldEdited()
        for _ in 0..<replaced.count { controller.proxy.deleteBackward() }
        controller.proxy.insertText(redo.insertion.text)
        recordInsertion(redo.insertion.text, replacing: redo.insertion.replaced)
        show(L("已重做", "Redone"))
    }

    /// Until the field is known nothing says that it is still the same one.
    /// The user can try again then.
    private func isFieldReady() -> Bool {
        noteField()
        guard controller?.proxy.documentID == nil else { return true }
        show(L("输入框还没准备好，请稍后再试", "The text field isn't ready yet. Try again in a moment"), kind: .error)
        return false
    }

    /// Enough of the text before the cursor to tell that it hasn't moved;
    /// the proxy only ever shows a window of it anyway.
    private static let anchorLength = 24

    /// Dictated text that the undo key can take back out.
    private func recordInsertion(_ text: String, replacing replaced: String? = nil, spoken: String? = nil) {
        onTextEdited(true)
        lastCorrection = nil
        lastClear = nil
        lastInsertion = TextInsertion(text: text, replaced: replaced, spoken: spoken)
        canUndo = true
        redo = nil
        clearRedoDocument = nil
        canRedo = false
    }

    // MARK: - Clear

    /// Swiping up on delete empties the field. The press already deleted
    /// something on touch-down, so that goes back in first and undo
    /// restores the field whole.
    func clearAll(afterDeleting deletes: Int) {
        guard !applying else { return }
        let pressed = recentDeletions.suffix(deletes).reversed().joined()
        recentDeletions.removeAll()
        Task { await clearField(puttingBack: pressed) }
    }

    /// The proxy only shows a window of text either side of the cursor, so
    /// the cursor goes to the end first and the text before it is deleted a
    /// window at a time.
    private func clearField(puttingBack pressed: String = "") async {
        guard let proxy = controller?.proxy else { return }
        applying = true
        defer { applying = false }
        let field = FieldMark(proxy.documentID)

        if !pressed.isEmpty {
            controller?.fieldEdited()
            proxy.insertText(pressed)
            _ = await settled { (proxy.documentContextBeforeInput ?? "").hasSuffix(pressed) }
        }
        for _ in 0..<Self.clearWindowLimit {
            let after = proxy.documentContextAfterInput ?? ""
            guard !after.isEmpty else { break }
            // Going past the end is harmless; stopping short is not.
            proxy.adjustTextPosition(byCharacterOffset: after.utf16.count)
            guard await settled({ (proxy.documentContextAfterInput ?? "") != after }) else { break }
        }
        var cleared = ""
        for _ in 0..<Self.clearWindowLimit {
            let before = proxy.documentContextBeforeInput ?? ""
            guard !before.isEmpty else { break }
            controller?.fieldEdited()
            for _ in 0..<before.count { proxy.deleteBackward() }
            cleared = before + cleared
            guard await settled({ (proxy.documentContextBeforeInput ?? "") != before }) else { break }
        }
        guard !cleared.isEmpty else { return }

        onTextEdited(false)
        invalidateUndo()
        lastClear = Cleared(
            text: cleared,
            field: field,
            anchor: String((proxy.documentContextBeforeInput ?? "").suffix(Self.anchorLength))
        )
        canUndo = true
        show(L("已清空 · 可撤销", "Cleared · Undo available"))
    }

    private func restoreCleared(_ cleared: Cleared) {
        guard let proxy = controller?.proxy else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        guard proxy.isIn(cleared.field.id),
              String(before.suffix(Self.anchorLength)) == cleared.anchor
        else {
            show(L("光标位置变了，没法撤销", "The cursor moved, so this can't be undone"), kind: .error)
            invalidateUndo()
            return
        }
        controller?.fieldEdited()
        proxy.insertText(cleared.text)
        onTextEdited(true)
        clearRedoDocument = cleared.field.id
        canRedo = true
        show(L("已撤销 · 可重做", "Undone · Redo available"))
    }

    /// Waits for the proxy's context to catch up, which it does a moment
    /// after an edit or a cursor move.
    private func settled(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<15 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// Enough for any field a keyboard is used in; a huge document stops
    /// here instead of tying the keyboard up.
    private static let clearWindowLimit = 500
    private static let deletionMemory = 200

    func insert(_ text: String) {
        controller?.fieldEdited()
        controller?.proxy.insertText(text)
        invalidateUndo()
        dropClipboardSuggestion()
        proofreader?.typed(text)
    }

    /// The punctuation key's mark, then what a long press offers.
    var punctuation: (main: String, more: [String]) {
        fullWidthPunctuation ? ("，", ["。", "？", "！", "、"]) : (",", [".", "?", "!", "'"])
    }

    func togglePunctuationWidth() {
        fullWidthPunctuation.toggle()
        SharedSettings.fullWidthPunctuation = fullWidthPunctuation
    }

    /// The space-bar trackpad. Undo checks the text before the cursor
    /// itself, so moving away and back keeps it.
    func moveCursor(by offset: Int) {
        controller?.proxy.adjustTextPosition(byCharacterOffset: offset)
        proofreader?.cursorMoved()
    }

    func deleteBackward() {
        guard let proxy = controller?.proxy else { return }
        let selected = proxy.selectedText ?? ""
        recentDeletions.append(selected.isEmpty ? (proxy.documentContextBeforeInput?.last.map(String.init) ?? "") : selected)
        if recentDeletions.count > Self.deletionMemory { recentDeletions.removeFirst() }
        controller?.fieldEdited()
        proxy.deleteBackward()
        invalidateUndo()
        leaveCorrection()
        dropClipboardSuggestion()
        proofreader?.typed("")
    }

    func returnKey() {
        controller?.fieldEdited()
        controller?.proxy.insertText("\n")
        invalidateUndo()
        leaveCorrection()
        dropClipboardSuggestion()
        proofreader?.typed("\n")
    }

    // MARK: - Clipboard

    /// Only the change count is read until there is a new copy to offer:
    /// it reads no content, so it never brings up the paste prompt.
    func refreshClipboard() {
        // The field's first callbacks come before the keyboard is up.
        guard hasSettled else { return }
        guard hasFullAccess, phase == .idle else {
            clipboardSuggestion = nil
            clipboardSuggestionCount = nil
            return
        }
        let pasteboard = UIPasteboard.general
        let count = pasteboard.changeCount
        let isRecent = isRecentCopy(count)
        let isNew = isRecent && ClipboardMemory.answeredCount != count && mayBeAnswered(count)
        let expires = isNew ? ClipboardMemory.seenAt?.addingTimeInterval(Self.clipboardFreshness) : nil
        if expires != copyExpires {
            copyExpires = expires
            refreshAssist()
        }
        guard SharedSettings.keyboardClipboard else {
            clipboardSuggestion = nil
            clipboardSuggestionCount = nil
            return
        }
        guard count != clipboardSuggestionCount else { return }
        clipboardSuggestion = nil
        clipboardSuggestionCount = nil
        guard isRecent, count != ClipboardMemory.handledCount, !isSensitiveField else { return }
        let text: String
        if let cached = Self.clipboardCache, cached.count == count {
            text = cached.text
        } else {
            // Each read may bring up the paste prompt, so a copy is read
            // once; if the extension was relaunched since, it is let go.
            guard ClipboardMemory.readCount != count, pasteboard.hasStrings,
                  !pasteboard.types.contains(Self.concealedType)
            else { return }
            ClipboardMemory.readCount = count
            guard let read = pasteboard.string else { return }
            Self.clipboardCache = (count, read)
            text = read
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        clipboardSuggestion = text
        clipboardSuggestionCount = count
    }

    /// iOS doesn't say when something was copied, only that the clipboard
    /// changed. Copied while the keyboard was up, or since it was put away a
    /// moment ago, is recent; after a longer absence it may be old, and is
    /// let go.
    private func isRecentCopy(_ count: Int) -> Bool {
        if ClipboardMemory.seenCount == count {
            return ClipboardMemory.seenAt.map { Date().timeIntervalSince($0) < Self.clipboardFreshness } ?? false
        }
        guard let handled = ClipboardMemory.handledCount else {
            // First run: whatever is already on the clipboard is old.
            ClipboardMemory.handledCount = count
            return false
        }
        guard count != handled else { return false }
        guard onScreen || ClipboardMemory.hiddenAt.map({ Date().timeIntervalSince($0) < Self.clipboardFreshness }) ?? false else {
            ClipboardMemory.handledCount = count
            return false
        }
        ClipboardMemory.seenCount = count
        ClipboardMemory.seenAt = Date()
        return true
    }

    /// Goes by what kind of thing it is. What it says isn't read.
    private func mayBeAnswered(_ count: Int) -> Bool {
        if let known = Self.copyKind, known.count == count { return known.mayBeAnswered }
        let pasteboard = UIPasteboard.general
        let mayBe = !pasteboard.types.contains(Self.concealedType) && (pasteboard.hasStrings || pasteboard.hasImages)
        Self.copyKind = (count, mayBe)
        return mayBe
    }

    private enum Copied { case text(String), picture(Data), unagreedPicture, concealed, none }

    /// For a tap that asks for it, so however old the copy is, and whether or
    /// not copies are offered in the bar. May bring up the paste prompt.
    /// Text comes first; a picture isn't read before the user agreed to that.
    private func readCopied(mayReadPicture: Bool) -> Copied {
        guard hasFullAccess else { return .none }
        let pasteboard = UIPasteboard.general
        let count = pasteboard.changeCount
        if let cached = Self.clipboardCache, cached.count == count { return .text(cached.text) }
        guard !pasteboard.types.contains(Self.concealedType) else { return .concealed }
        guard pasteboard.hasStrings else {
            guard pasteboard.hasImages else { return .none }
            guard mayReadPicture else { return .unagreedPicture }
            // As it is, so that the full picture isn't decoded here.
            let data = Self.pictureTypes.lazy.compactMap { pasteboard.data(forPasteboardType: $0) }.first
            return (data ?? pasteboard.image?.pngData()).map(Copied.picture) ?? Copied.none
        }
        // Counts as the one read `refreshClipboard` allows itself.
        ClipboardMemory.readCount = count
        guard let text = pasteboard.string else { return .none }
        Self.clipboardCache = (count, text)
        return .text(text)
    }

    func pasteClipboardSuggestion() {
        guard let text = clipboardSuggestion, let proxy = controller?.proxy else { return }
        let replaced = proxy.selectedText
        putCopyAway()
        controller?.fieldEdited()
        proxy.insertText(text)
        recordInsertion(text, replacing: replaced)
        leaveCorrection()
    }

    // MARK: - Quick phrases

    /// `phrase` as it would go in now. nil while it needs an address.
    func filled(_ phrase: String) -> String? {
        QuickPhrase.fill(phrase, with: .init(address: SharedSettings.quickPhraseAddress))
    }

    /// As the list shows it: the keyboard may be open where others look on.
    func masked(_ phrase: String) -> String {
        QuickPhrase.masked(phrase, with: .init(address: SharedSettings.quickPhraseAddress))
    }

    /// Filled in again: the panel may have been open for a while.
    func insertQuickPhrase(_ phrase: String) -> Bool {
        guard let text = filled(phrase), let proxy = controller?.proxy else { return false }
        let replaced = proxy.selectedText
        controller?.fieldEdited()
        proxy.insertText(text)
        recordInsertion(text, replacing: replaced)
        leaveCorrection()
        return true
    }

    /// Pasted, answered or closed: nothing is offered for this copy again.
    func putCopyAway() {
        dropClipboardSuggestion()
        ClipboardMemory.answeredCount = UIPasteboard.general.changeCount
        guard copyExpires != nil else { return }
        copyExpires = nil
        refreshAssist()
    }

    /// What a tap on Reply does. The drafts are for the field as it is once
    /// the word being typed is in.
    func previewReply() {
        replyCopy = UIPasteboard.general.changeCount
        replier?.open()
    }

    /// The kind of copy, which brings up no paste prompt. Its text is shown
    /// only if it was read before, to be offered for pasting.
    private func replyPreview() -> ReplyPreview {
        let pasteboard = UIPasteboard.general
        var preview = ReplyPreview(copy: pasteboard.changeCount)
        if pasteboard.hasStrings {
            if suggestionContext() != nil, let cached = Self.clipboardCache, cached.count == preview.copy { preview.excerpt = cached.text }
        } else {
            preview.kind = pasteboard.hasImages ? .picture : .nothing
        }
        return preview
    }

    /// The drafts were closed: Reply isn't offered for that copy again, but it
    /// can still be pasted. Something copied since is another matter.
    func dismissReply() {
        guard let replyCopy, replyCopy == UIPasteboard.general.changeCount else { return }
        ClipboardMemory.answeredCount = replyCopy
        copyExpires = nil
        refreshAssist()
    }

    /// Typing or dictating means that it won't be pasted. It may still be the
    /// message that what was typed is an answer to.
    func dropClipboardSuggestion() {
        guard let count = clipboardSuggestionCount else { return }
        ClipboardMemory.handledCount = count
        Self.clipboardCache = nil
        clipboardSuggestion = nil
        clipboardSuggestionCount = nil
    }

    private static let pictureTypes = ["public.png", "public.jpeg", "public.heic"]

    /// Password managers mark what they copy.
    private static let concealedType = "org.nspasteboard.ConcealedType"

    /// Like the system keyboard, only a recent copy is offered.
    private static let clipboardFreshness: TimeInterval = 180

    /// The copy as last read, kept in memory only, for as long as the
    /// extension's process lives.
    private static var clipboardCache: (count: Int, text: String)?
    private static var copyKind: (count: Int, mayBeAnswered: Bool)?

    /// Survives the extension being relaunched each time it appears.
    private enum ClipboardMemory {
        private static let handledKey = "keyboardClipboardHandled"
        private static let answeredKey = "keyboardClipboardAnswered"
        private static let seenCountKey = "keyboardClipboardSeenCount"
        private static let seenAtKey = "keyboardClipboardSeenAt"
        private static let readCountKey = "keyboardClipboardReadCount"
        private static let hiddenAtKey = "keyboardClipboardHiddenAt"

        /// The last change already pasted, put away or written by us.
        static var handledCount: Int? {
            get { SharedContainer.defaults?.object(forKey: handledKey) as? Int }
            set { SharedContainer.defaults?.set(newValue, forKey: handledKey) }
        }

        /// The last change Reply isn't offered for any more.
        static var answeredCount: Int? {
            get { SharedContainer.defaults?.object(forKey: answeredKey) as? Int }
            set { SharedContainer.defaults?.set(newValue, forKey: answeredKey) }
        }

        static var seenCount: Int? {
            get { SharedContainer.defaults?.object(forKey: seenCountKey) as? Int }
            set { SharedContainer.defaults?.set(newValue, forKey: seenCountKey) }
        }

        /// The last change whose text was read; never the text itself.
        static var readCount: Int? {
            get { SharedContainer.defaults?.object(forKey: readCountKey) as? Int }
            set { SharedContainer.defaults?.set(newValue, forKey: readCountKey) }
        }

        /// When the keyboard was last put away.
        static var hiddenAt: Date? {
            get { SharedContainer.defaults?.object(forKey: hiddenAtKey) as? Date }
            set { SharedContainer.defaults?.set(newValue, forKey: hiddenAtKey) }
        }

        /// When the keyboard first noticed `seenCount`.
        static var seenAt: Date? {
            get { SharedContainer.defaults?.object(forKey: seenAtKey) as? Date }
            set { SharedContainer.defaults?.set(newValue, forKey: seenAtKey) }
        }
    }

    /// The keyboard's own edits don't reliably reach `textDidChange`, so an
    /// edit made here drops the correction itself: speaking next inserts at
    /// the cursor instead of correcting a selection that is gone.
    private func leaveCorrection() {
        guard correctionInFlight == nil, correction != .none else { return }
        exitCorrection()
    }

    /// Where AI Assist and what may be sent are agreed to.
    func reviewAssist() {
        diag("从键盘打开 AI 辅助设置", "AI Assist settings opened from the keyboard")
        openContainingApp(SharedContainer.Link.assist)
    }

    /// Settings live in the app.
    func openSettings() {
        diag("从键盘打开设置", "Settings opened from the keyboard")
        openContainingApp(SharedContainer.Link.settings)
    }

    /// The mic was pressed without Full Access; typing doesn't need it.
    func explainFullAccess() {
        show(L("语音要在系统设置里打开“允许完全访问”", "Turn on Allow Full Access in Settings to use voice"), duration: 3.5)
    }

    func dismissKeyboard() {
        diag("点了收起键盘", "Hide keyboard tapped")
        controller?.dismissKeyboard()
    }

    func nextKeyboard() {
        diag("点了地球键，切换到下一个键盘（\(phaseDescription)）", "Globe key tapped, switching keyboards (\(phaseDescription))")
        controller?.advanceToNextInputMode()
    }

    var needsGlobeKey: Bool { controller?.needsInputModeSwitchKey ?? true }

    private func invalidateUndo() {
        lastCorrection = nil
        lastInsertion = nil
        lastClear = nil
        canUndo = false
        redo = nil
        clearRedoDocument = nil
        canRedo = false
    }

    private func show(_ message: String, kind: KeyboardNotice.Kind = .info, duration: Double = 2.5) {
        notice = KeyboardNotice(text: message, kind: kind)
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
}
