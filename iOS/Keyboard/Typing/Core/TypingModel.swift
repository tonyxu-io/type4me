import Foundation
import Observation

/// What the typing layer needs from the text field.
@MainActor
protocol TypingTarget: AnyObject {
    var textBefore: String { get }
    var field: TypingField { get }
    /// What typing would replace.
    var selected: String { get }
    func insert(_ text: String)
    func deleteBackward()
    func returnKey()
    func moveCursor(by offset: Int)
}

extension TypingTarget {
    var selected: String { "" }
}

/// The parts of the field's traits the keyboard follows.
struct TypingField: Equatable {
    enum Kind { case text, latin, email, url, numeric }
    enum Capitalization { case none, words, sentences, all }

    /// Tells one field from the next.
    var id: UUID?
    var kind = Kind.text
    var capitalization = Capitalization.sentences
    var returnKey = ReturnKey.standard
    /// The field asks for return to stay off while it is empty.
    var returnNeedsText = false
    var hasText = false
    /// False where the app turned correction off or says the field is for a
    /// name, an address or an account.
    var correctsWords = true
}

extension ReturnKey {
    func title(_ language: InputLanguage) -> String {
        let (chinese, english): (String, String)
        switch self {
        case .standard: (chinese, english) = ("换行", "return")
        case .send: (chinese, english) = ("发送", "send")
        case .search: (chinese, english) = ("搜索", "search")
        case .go: (chinese, english) = ("前往", "go")
        case .join: (chinese, english) = ("加入", "join")
        case .route: (chinese, english) = ("路线", "route")
        case .done: (chinese, english) = ("完成", "done")
        case .emergencyCall: (chinese, english) = ("紧急呼叫", "emergency")
        case .next: (chinese, english) = ("下一项", "next")
        case .proceed: (chinese, english) = ("继续", "continue")
        }
        return language == .chinese ? chinese : english
    }
}

/// What the keyboard remembers. Kept in the extension's own defaults: the
/// App Group can't be relied on without Full Access.
struct TypingMemory {
    var defaults: UserDefaults = .standard

    var surface: TypingModel.Surface? {
        get { defaults.string(forKey: "keyboardSurface").flatMap(TypingModel.Surface.init) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: "keyboardSurface") }
    }

    var language: InputLanguage? {
        get { defaults.string(forKey: "keyboardInputLanguage").flatMap(InputLanguage.init) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: "keyboardInputLanguage") }
    }

    var touchBias: TouchBias {
        get { TouchBias(values: defaults.array(forKey: "keyboardTouchBias") as? [Double] ?? []) }
        nonmutating set { defaults.set(newValue.values, forKey: "keyboardTouchBias") }
    }

    /// `choice` is the app's setting: nil if never chosen or unreadable. The
    /// last one read then still holds, and with none, typing is off. Without
    /// Full Access voice can't work and a keyboard must still type (App Review
    /// 4.4.1), so typing is on whatever was chosen.
    func typingEnabled(choice: Bool?, hasFullAccess: Bool) -> Bool {
        let key = "keyboardTypingChoice"
        if let choice { defaults.set(choice, forKey: key) }
        guard hasFullAccess else { return true }
        return choice ?? defaults.object(forKey: key) as? Bool ?? false
    }

    /// The app's other typing settings, nil and remembered like the one above.
    func options(fuzzy: FuzzyPairs?, correctsKeys: Bool?) -> TypingOptions {
        var options = TypingOptions()
        options.fuzzy = FuzzyPairs(rawValue: remembered(fuzzy?.rawValue, "keyboardFuzzyPairs") ?? options.fuzzy.rawValue)
        options.correctsKeys = remembered(correctsKeys, "keyboardCorrectsKeys") ?? options.correctsKeys
        return options
    }

    private func remembered<Value>(_ value: Value?, _ key: String) -> Value? {
        if let value { defaults.set(value, forKey: key) }
        return value ?? defaults.object(forKey: key) as? Value
    }
}

/// How letters are read, as set in the app.
struct TypingOptions: Equatable {
    var fuzzy: FuzzyPairs = []
    /// Letters meant for a nearby key.
    var correctsKeys = true
    /// Names and terms in English that may stand among pinyin.
    var names = EnglishNames.builtIn
}

/// The user's own picks, and whether those made in this field may be kept.
struct PickLearner {
    let history: PickHistory
    var mayLearn: () -> Bool = { true }
}

/// Everything about typing except drawing: which keys show, what each does,
/// and the composition. Free of UIKit so it can be tested on its own.
@MainActor
@Observable
final class TypingModel {
    /// The two layers of the keyboard.
    enum Surface: String { case voice, typing }
    enum Face { case letters, numbers, symbols, emoji }
    enum Shift { case off, once, locked }
    /// What can cover the keys, one at a time.
    enum Panel { case candidates, assistant, rewrite, proofread, reply, quickPhrases, review }
    /// What the list of all candidates is narrowed down to.
    struct CandidateFilter: Equatable {
        /// Characters one by one rather than words by how common they are.
        var showsSingles = false
        /// Only what this way to read the letters offers.
        var group: PinyinComposition.ReadingGroup?
        /// Only among single characters.
        var stroke: FirstStroke?
    }

    /// See `TypingMemory.typingEnabled`. Off, only the voice panel shows.
    private(set) var isEnabled = false
    private(set) var surface: Surface = .voice
    private(set) var face: Face = .letters
    private(set) var language: InputLanguage = .chinese
    private(set) var shift: Shift = .off
    private(set) var field = TypingField()

    private(set) var reading = ""
    private(set) var candidates: [PinyinComposition.Candidate] = []
    var isComposing: Bool { !candidates.isEmpty }
    /// Set while the list of all candidates shows, and back to everything
    /// once it closes.
    private(set) var filter = CandidateFilter()
    /// The ways to read the letters while the list of all candidates shows,
    /// the one in use first. None if there is only that.
    private(set) var readingGroups: [PinyinComposition.ReadingGroup] = []
    /// The strokes the single characters begin with, while those show.
    private(set) var strokes: Set<FirstStroke> = []
    /// What the filter leaves. nil while that is everything.
    private var filtered: [PinyinComposition.Candidate]?
    /// Those of the bar that the list has under another reading.
    private var elsewhere: Set<Int> = []
    /// What the list of all candidates shows. The bar's stay what they were.
    var listed: [PinyinComposition.Candidate] { filtered ?? inList(candidates) }
    /// An English word that the text model may still correct.
    private(set) var word = WordComposition()
    var isComposingWord: Bool { !word.isEmpty }
    var mayMoveCursor: Bool { !isComposing || isComposingWord }
    /// Phrases to tap before anything is typed, best first.
    private(set) var suggestions: [String] = []
    /// Counts the places suggestions were made for.
    private(set) var suggestionRound = 0
    /// Counts the times the text model added to them.
    private(set) var suggestionRefreshes = 0
    /// A question is on its way to the text model. Only one at a time:
    /// suggestions end where composing begins.
    private(set) var isAskingModel = false
    /// None while composing or behind a panel.
    private(set) var chip: AssistChip?
    /// What the chip goes by, kept up to date by the keyboard.
    @ObservationIgnored var assistContext = AssistContext() {
        didSet {
            if assistContext != oldValue { refreshChip() }
            if assistContext.copyExpires != oldValue.copyExpires { awaitCopyExpiry() }
        }
    }
    private(set) var panel: Panel? {
        didSet {
            guard panel != oldValue else { return }
            if oldValue == .candidates { filter = CandidateFilter() }
            if oldValue == .candidates || panel == .candidates { applyFilter() }
            refreshChip()
        }
    }
    var showsAllCandidates: Bool { panel == .candidates }
    var showsAssistant: Bool { panel == .assistant }
    /// Takes the bar's place while the user decides about one of its words.
    private(set) var learning: LearningPrompt?

    /// False when there is no dictionary: English still works. True while it
    /// is on its way, as the first letter waits for it.
    private(set) var canTypeChinese = false

    @ObservationIgnored private weak var target: TypingTarget?
    @ObservationIgnored private let loadDecoder: () -> PinyinDecoding?
    @ObservationIgnored private let prepareDecoder: (() async -> Void)?
    /// Set until the dictionary is there or known to be missing.
    @ObservationIgnored private var loading: (task: Task<Void, Never>, options: TypingOptions)?
    @ObservationIgnored private var composition: PinyinComposition?
    @ObservationIgnored private var ranker: CandidateRanker?
    @ObservationIgnored private var local: LocalRanker?
    @ObservationIgnored private var suggester: PhraseSuggester?
    @ObservationIgnored private var picks: PickLearner?
    @ObservationIgnored private var typed: TypedTextRecorder?
    @ObservationIgnored private var corrections: CorrectionLearner?
    @ObservationIgnored private var corrector: CorrectionTracker?
    @ObservationIgnored private var edits: SuggestionEdits?
    @ObservationIgnored private var control: LearningControl?
    /// The finger that opened `learning` is still to lift. That isn't a tap.
    @ObservationIgnored private var ignoresTap = false
    /// The word is kept out of the field for the text model, not only for
    /// one of the user's own corrections.
    @ObservationIgnored private var wordAwaitsModel = false
    @ObservationIgnored private var correctsKeys = true
    /// The word that just went in as typed and may be a contraction, until
    /// the next one tells.
    @ObservationIgnored private var openWord: WordComposition.Ambiguous?
    /// What space or a mark just put in place of the typed letters. Delete,
    /// if it comes next, brings them back.
    @ObservationIgnored private var lastCorrection: (text: String, typed: String)?
    /// A word picked in the bar with the space it brought, while that is the
    /// last thing typed. A mark takes the place of that space.
    @ObservationIgnored private var pickedWord: String?
    /// Letters, in lower case, whose correction was taken back. While this
    /// keyboard lives they are not corrected again unless it is asked for.
    @ObservationIgnored private var refused: Set<String> = []
    /// Letters, in lower case, that were picked over the word suggested for
    /// them.
    @ObservationIgnored private var kept: Set<String> = []
    @ObservationIgnored private var lettingGo: Task<Void, Never>?
    /// The last pick, until the next key shows that it was right.
    @ObservationIgnored private var newPick: Pick?
    /// The text before the cursor that `suggestions` are for.
    @ObservationIgnored private var suggestedAfter: String?
    @ObservationIgnored private let memory: TypingMemory
    @ObservationIgnored private let now: () -> Date
    /// Return does nothing until then. "Raw" and "send" share a place, and
    /// a second tap meant for the first must not send the message.
    @ObservationIgnored private var returnBlockedUntil = Date.distantPast
    @ObservationIgnored private var lastShiftTap = Date.distantPast
    @ObservationIgnored private var lastSpace = Date.distantPast
    @ObservationIgnored private var shiftIsAutomatic = false
    /// Shift was tapped off at the start of a sentence; leave it off.
    @ObservationIgnored private var declinedCapital = false
    /// After shift in Chinese, letters go straight in until the word ends.
    @ObservationIgnored private var literalWord = false
    /// A symbol was just typed, so space returns to the letters.
    @ObservationIgnored private var spaceReturnsToLetters = false

    /// Where fingers can be, or the bar still moving after one.
    enum TouchArea { case keys, candidates, scrolling }
    @ObservationIgnored private var touches: Set<TouchArea> = []
    /// Writes down how each input goes. nil where nothing may be kept.
    @ObservationIgnored var tracer: TypingTracer?
    /// A new order that came while a finger was down.
    @ObservationIgnored private var heldChange: (() -> Void)?
    private struct Bar: Equatable {
        var candidates: [PinyinComposition.Candidate] = []
        var suggestions: [String] = []
    }
    /// The bar as it was before the last new order. Until then a tap was
    /// still aimed at it.
    @ObservationIgnored private var earlier: (bar: Bar, until: Date)?
    /// Counts the times `earlier` ran out, so that the views look again.
    private var settledOrders = 0
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// `earlier`, when the last touch was aimed at it.
    @ObservationIgnored private var aimedAt: Bar?
    /// The bar under a finger when a key changed the letters. The tap to come
    /// was not meant for what is there now, unless that is the same.
    @ObservationIgnored private var overtaken: Bar?
    /// The words in the bar were touched and stay as they are until others
    /// take their place.
    @ObservationIgnored private var isFrozen = false
    /// Corrects English words on this phone.
    @ObservationIgnored private var speller: WordSpeller?
    @ObservationIgnored private var completer = WordCompleter()
    /// No finger came down since the letters last changed.
    @ObservationIgnored private var isUntouched = true
    /// The user is looking through all candidates. Not so once the letters
    /// change or some are picked: then the list is another one.
    @ObservationIgnored private var isBrowsing = false
    /// Came while the user was looking through all candidates.
    @ObservationIgnored private var heldAnswer: CandidateRanker.Answer?

    /// When this keyboard last put text in. The proxy may still describe the
    /// field from before that, or never announce the change.
    @ObservationIgnored private var insertedAt: Date?
    @ObservationIgnored private var recheck: Task<Void, Never>?
    /// The text before the cursor after an edit made here. The field shows it
    /// late, and long text only in part.
    @ObservationIgnored private var written: String?
    /// When `chip` came up.
    @ObservationIgnored private var chipAppeared = Date.distantPast
    @ObservationIgnored private var copyExpiry: Task<Void, Never>?

    /// Each is looked up in the dictionary, with every letter.
    private static let maxLandings = 8
    static let reactionTime: TimeInterval = 0.25
    /// How long the proxy may take to show an edit of our own.
    static let proxyDelay: TimeInterval = 0.3
    static let doubleTap: TimeInterval = 0.3
    static let doubleSpace: TimeInterval = 0.5
    static let lettingGoPause: TimeInterval = 0.8
    /// The same for letters that are no word yet, while there are words to
    /// finish them: looking for one takes longer.
    static let completingPause: TimeInterval = 2.5
    static let returnPause: TimeInterval = 0.3

    /// `decoder` is only asked for while typing is enabled. With `prepare` the
    /// keyboard appears without waiting for it.
    init(target: TypingTarget, decoder: @autoclosure @escaping () -> PinyinDecoding?, prepare: (() async -> Void)? = nil, memory: TypingMemory = TypingMemory(), now: @escaping () -> Date = Date.init) {
        self.target = target
        loadDecoder = decoder
        prepareDecoder = prepare
        self.memory = memory
        self.now = now
    }

    // MARK: - Lifecycle

    /// `usedBefore` is true for someone who had the voice-only keyboard: they
    /// see the panel they know first. After that the last layer comes back,
    /// also when typing was disabled in between. Without a `ranker` the
    /// candidates stay in the engine's order; without a `suggester` nothing is
    /// offered before typing. Where voice can't work it starts on the keys, and
    /// the layer last used is kept for when it can.
    func appeared(enabled: Bool, usedBefore: Bool, options: TypingOptions = TypingOptions(), ranker: CandidateRanker? = nil, suggester: PhraseSuggester? = nil, picks: PickLearner? = nil, corrections: CorrectionLearner? = nil, typed: TypedTextRecorder? = nil, control: LearningControl? = nil, local: LocalRanker? = nil, voiceWorks: Bool = true) {
        isEnabled = enabled
        correctsKeys = options.correctsKeys
        completer = WordCompleter(names: options.names)
        use(ranker, suggester, picks, corrections, typed, control, local)
        loadDictionary(enabled: enabled, options: options)
        if enabled, !voiceWorks {
            surface = .typing
        } else if enabled {
            surface = memory.surface ?? (usedBefore ? .voice : .typing)
            memory.surface = surface
        } else {
            surface = .voice
        }
        face = .letters
        shift = .off
        touches = []
        endComposition()
        tracer = nil
        field = TypingField()
        insertedAt = nil
        fieldChanged()
    }

    /// What can wait until the keyboard is on screen.
    func assist(ranker: CandidateRanker?, suggester: PhraseSuggester?, picks: PickLearner? = nil, corrections: CorrectionLearner? = nil, typed: TypedTextRecorder? = nil, control: LearningControl? = nil, local: LocalRanker? = nil, isWord: ((String) -> Bool)? = nil) {
        guard isEnabled else { return }
        speller = isWord.map(WordSpeller.init)
        use(ranker, suggester, picks, corrections, typed, control, local)
        if isComposing {
            isUntouched = false
            askForOrder(ifKnown: changeOrder)
        } else {
            changeOrder { [weak self] in
                guard let self, let target else { return }
                suggest(after: target.textBefore)
            }
        }
    }

    private func use(_ ranker: CandidateRanker?, _ suggester: PhraseSuggester?, _ picks: PickLearner?, _ corrections: CorrectionLearner?, _ typed: TypedTextRecorder?, _ control: LearningControl?, _ local: LocalRanker?) {
        keepPick()
        learning = nil
        self.control = control
        composition?.blocked = control?.blocked
        self.picks = picks
        composition?.picks = picks?.history
        corrector?.reset()
        self.corrections = corrections
        let learner = corrections.map { learner in
            var learner = learner
            let mayLearn = learner.mayLearn
            learner.mayLearn = { [weak self] in self?.field.kind == .text && mayLearn() }
            let isSensitive = learner.isSensitive
            learner.isSensitive = { [weak self] in isSensitive($0) || self?.isBlocked($0) == true }
            return learner
        }
        corrector = learner.map(CorrectionTracker.init)
        edits = learner.map(SuggestionEdits.init)
        composition?.corrections = corrections?.history
        self.ranker?.cancel()
        self.ranker = ranker
        self.local?.cancel()
        self.local = local
        settleSuggestions()
        self.suggester = suggester
        self.typed = typed
        isAskingModel = false
        let onAsking: (Bool) -> Void = { [weak self] in self?.isAskingModel = $0 }
        ranker?.onAsking = onAsking
        let trace: (TypingTrace.Event) -> Void = { [weak self] in self?.tracer?.note($0) }
        ranker?.trace = trace
        local?.trace = trace
        suggester?.onAsking = onAsking
    }

    private func loadDictionary(enabled: Bool, options: TypingOptions) {
        loading?.task.cancel()
        loading = nil
        composition = nil
        canTypeChinese = enabled
        guard enabled else { return }
        guard let prepareDecoder else { return adoptDecoder(options) }
        let task = Task { [weak self] in
            await prepareDecoder()
            guard !Task.isCancelled else { return }
            self?.finishLoading()
        }
        loading = (task, options)
    }

    /// Also called by the first letter if it is quicker, which then waits for
    /// the rest of the loading rather than being lost.
    private func finishLoading() {
        guard let (task, options) = loading else { return }
        task.cancel()
        loading = nil
        adoptDecoder(options)
        guard !canTypeChinese, language == .chinese else {
            // What often follows is in the dictionary too.
            if suggestions.isEmpty, let before = target?.textBefore, !before.isEmpty {
                changeOrder { [weak self] in self?.suggest(after: before) }
            }
            return
        }
        // Not remembered: the next keyboard may find the dictionary.
        language = .english
        hideSuggestions()
        refreshShift(before: target?.textBefore ?? "")
    }

    private func adoptDecoder(_ options: TypingOptions) {
        composition = loadDecoder().map { PinyinComposition(decoder: $0, options: options) }
        composition?.picks = picks?.history
        composition?.corrections = corrections?.history
        composition?.blocked = control?.blocked
        canTypeChinese = composition != nil
    }

    /// The letters go in as typed rather than being lost or guessed at.
    func willDisappear() {
        commitRaw()
        keepPick()
        finishCorrection()
        edits?.finish()
        settleSuggestions()
        isAskingModel = false
        panel = nil
    }

    /// The field, its traits or its text changed.
    func fieldChanged() {
        guard let target else { return }
        let old = field
        var new = target.field
        if new.id != old.id { insertedAt = nil }
        new.hasText = hasText(new, before: target.textBefore)
        field = new
        let isFound = old.id == nil && new.id != nil
        if field.id != old.id || field.kind != old.kind {
            // The proxy already points at the new field, where the letters
            // don't belong. Those typed before any was known were meant for it.
            if field.id != old.id, old.id != nil || field.kind != old.kind {
                corrector?.reset()
                edits?.finish()
                settleSuggestions()
                endComposition()
            }
            literalWord = false
            language = preferredLanguage
            if face != .emoji { face = field.kind == .numeric ? .numbers : .letters }
        }
        let before = target.textBefore
        refreshShift(before: before + word.letters)
        // Emptied by the app's own send button.
        if before.isEmpty {
            // Unless only the cursor went to the start.
            if !field.hasText { edits?.finish() }
            endText()
        }
        refreshChip(before: before)
        // Until the field was known nothing could be asked.
        if !isComposing {
            if isFound || !isSuggested(after: before) { suggest(after: before) }
        } else if isFound {
            isUntouched = false
            askForOrder(ifKnown: changeOrder)
        }
    }

    /// Text went in or out other than by a key here: dictation, a paste, undo.
    func textEdited(inserted: Bool) {
        openWord = nil
        lastCorrection = nil
        pickedWord = nil
        corrector?.interrupt()
        edits?.drop()
        guard inserted else { return noteDeletion() }
        noteInsertion()
        written = nil
        refreshChip()
    }

    private func noteDeletion() {
        insertedAt = nil
        written = nil
        refreshChip()
        checkTextSoon()
    }

    /// Return comes on with the first character. Waiting for the field to
    /// report it left Send off in chats that never do.
    private func noteInsertion() {
        insertedAt = now()
        if !field.hasText { field.hasText = true }
    }

    /// A field that seems empty right after an insertion is an old picture of it.
    private func hasText(_ field: TypingField, before: String) -> Bool {
        if field.hasText || !before.isEmpty { return true }
        guard let insertedAt, now().timeIntervalSince(insertedAt) < Self.proxyDelay else { return false }
        checkTextSoon()
        return true
    }

    private func checkTextSoon() {
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.proxyDelay))
            guard !Task.isCancelled, let self, let target else { return }
            let hasText = target.field.hasText || !target.textBefore.isEmpty
            if field.hasText != hasText { field.hasText = hasText }
            refreshChip()
        }
    }

    // MARK: - What can be done with the text

    /// A tap on `chip`: opens its panel if it has one, and true when it may go
    /// ahead. Just after it appeared the tap was still meant for what was
    /// there, and this one may send text.
    func choose(_ chip: AssistChip) -> Bool {
        guard !ignoresTap, chip == self.chip, now().timeIntervalSince(chipAppeared) >= Self.reactionTime else { return false }
        // The timer may be late, after the phone was locked for one.
        if chip == .reply, !assistContext.hasNewCopy(at: now()) {
            refreshChip()
            return false
        }
        switch chip {
        case .correct, .translate, .rewrite: open(.rewrite)
        case .reply: open(.reply)
        case .quickPhrases: open(.quickPhrases)
        case .undo, .redo: break
        }
        return true
    }

    /// Nothing else happens in the field when the copy gets old.
    private func awaitCopyExpiry() {
        copyExpiry?.cancel()
        guard assistContext.copyExpires != nil else { return }
        copyExpiry = Task { [weak self] in
            while let left = self?.copyTimeLeft, left > 0 {
                try? await Task.sleep(for: .seconds(left))
                guard !Task.isCancelled else { return }
            }
            self?.refreshChip()
        }
    }

    private var copyTimeLeft: TimeInterval? { assistContext.copyExpires?.timeIntervalSince(now()) }

    private func wrote(_ text: String) {
        written = text
        refreshChip()
    }

    private func refreshChip(before shown: String? = nil) {
        var new: AssistChip?
        if !isComposing, panel == nil, let target {
            let shown = shown ?? target.textBefore
            if let known = written {
                let isLate = insertedAt.map { now().timeIntervalSince($0) < Self.proxyDelay } ?? false
                if !isLate, shown.isEmpty || !known.hasSuffix(shown) { written = nil }
            }
            new = assistContext.chip(kind: field.kind, before: written ?? shown, isEmpty: !field.hasText, isTyping: surface == .typing, at: now())
        }
        guard new != chip else { return }
        chipAppeared = now()
        chip = new
    }

    /// The language to dictate in, or nil where no language key says so: on
    /// the voice layer, and without the dictionary.
    var voiceLanguage: InputLanguage? {
        isEnabled && surface == .typing && canTypeChinese ? language : nil
    }

    private var preferredLanguage: InputLanguage {
        guard canTypeChinese, !fieldIsLatin else { return .english }
        return memory.language ?? .chinese
    }

    private var fieldIsLatin: Bool {
        switch field.kind {
        case .latin, .email, .url: return true
        case .text, .numeric: return false
        }
    }

    func show(_ newSurface: Surface) {
        guard isEnabled else { return }
        commitRaw()
        panel = nil
        surface = newSurface
        memory.surface = newSurface
        refreshChip()
        suggest(after: target?.textBefore ?? "")
    }

    /// Dictation lands at the cursor, so typing has to be settled first.
    func willRecord() {
        commitRaw()
        finishCorrection()
        settleSuggestions()
        panel = nil
    }

    /// A word being typed stays as it is.
    func toggleAssistant() {
        panel = showsAssistant ? nil : .assistant
        useHeldAnswer()
    }

    func toggleAllCandidates() {
        panel = showsAllCandidates ? nil : .candidates
        isBrowsing = showsAllCandidates
        useHeldAnswer()
    }

    /// For a panel that works on the text, so the word being typed goes in.
    func open(_ newPanel: Panel) {
        commitRaw()
        finishCorrection()
        endText()
        panel = newPanel
    }

    /// The user wants this word the way it is.
    func leavesAlone(_ word: String) -> Bool {
        let word = word.lowercased()
        return refused.contains(word) || kept.contains(word)
    }

    /// The list of all candidates was scrolled.
    func browsed() { isBrowsing = showsAllCandidates }

    // MARK: - Narrowing down all candidates

    /// English has neither syllables nor strokes.
    var canFilter: Bool { showsAllCandidates && isComposing && !isComposingWord }

    func showSingles(_ isOn: Bool) {
        changeFilter {
            $0.showsSingles = isOn
            if !isOn { $0.stroke = nil }
        }
    }

    /// nil for the one in use, whose words the list has to begin with.
    func show(_ group: PinyinComposition.ReadingGroup?) {
        changeFilter { $0.group = group == readingGroups.first ? nil : group }
    }

    /// The one already chosen goes back to the one in use.
    func toggle(_ group: PinyinComposition.ReadingGroup) {
        show(filter.group == group ? nil : group)
    }

    /// The reading whose words are listed.
    var shownGroup: PinyinComposition.ReadingGroup? { filter.group ?? readingGroups.first }

    /// What the words listed are for, spelled out: the rail only has what
    /// tells the readings apart.
    var listedReading: String {
        guard let composition, !reading.isEmpty else { return reading }
        return shownGroup.map(composition.reading) ?? composition.correctedReading
    }

    /// `bar` without what another reading offers. What comes first stays, as
    /// space takes it.
    private func inList(_ bar: [PinyinComposition.Candidate]) -> [PinyinComposition.Candidate] {
        guard canFilter, !elsewhere.isEmpty else { return bar }
        let kept = [bar.first?.id, spaceCandidate?.id]
        return bar.filter { !elsewhere.contains($0.id) || kept.contains($0.id) }
    }

    /// The one already chosen goes back to all of them.
    func toggle(_ stroke: FirstStroke) {
        guard filter.showsSingles else { return }
        changeFilter { $0.stroke = $0.stroke == stroke ? nil : stroke }
    }

    private func changeFilter(_ change: (inout CandidateFilter) -> Void) {
        guard canFilter else { return }
        change(&filter)
        applyFilter()
        browsed()
    }

    private func applyFilter() {
        readingGroups = canFilter ? composition?.readingGroups ?? [] : []
        elsewhere = canFilter ? composition?.offeredElsewhere ?? [] : []
        if let group = filter.group, !readingGroups.contains(group) { filter.group = nil }
        guard canFilter, filter != CandidateFilter(), let composition else {
            filtered = nil
            strokes = []
            return
        }
        var found = composition.allCandidates(in: filter.group)
        if filter.group == nil { found = inList(found) }
        if filter.showsSingles {
            found = found.filter { $0.id != PinyinComposition.Candidate.rawID && $0.text.count == 1 && PhraseHistory.isChinese($0.text) }
            strokes = Set(found.compactMap { HanCharacters.firstStroke($0.text) })
            if let stroke = filter.stroke {
                if strokes.contains(stroke) {
                    found = found.filter { HanCharacters.firstStroke($0.text) == stroke }
                } else {
                    filter.stroke = nil
                }
            }
        } else {
            strokes = []
        }
        filtered = found
    }

    /// Space takes the bar's first, which another reading may not even have.
    var highlighted: PinyinComposition.Candidate? { filter.group == nil ? spaceCandidate : nil }

    /// A tap in the list of all candidates.
    func choose(listed candidate: PinyinComposition.Candidate) {
        guard let filtered else { return choose(candidate) }
        defer { overtaken = nil }
        // After a key, the finger was on something else.
        guard !ignoresTap, overtaken == nil, filtered.contains(candidate) else { return }
        control?.beginRound()
        accept(candidate, in: filter.group)
    }

    @discardableResult
    func longPressed(listed candidate: PinyinComposition.Candidate, isTouch: Bool = true) -> Bool {
        guard let filtered else { return longPressed(candidate, isTouch: isTouch) }
        guard filtered.contains(candidate) else { return false }
        return ask(about: candidate.text, isText: true, isTouch: isTouch)
    }

    func closePanel() {
        panel = nil
        useHeldAnswer()
    }

    private func useHeldAnswer() {
        guard !showsAllCandidates else { return }
        isBrowsing = false
        guard let answer = heldAnswer else { return }
        heldAnswer = nil
        // The bar comes back from behind the list, and is new to the eye.
        isFrozen = false
        changeOrder { [weak self] in self?.use(answer) }
    }

    // MARK: - Keys

    /// `slips` are the letters the finger may have meant instead.
    func tap(_ key: Key, slips: [KeySlip] = []) {
        guard let target else { return }
        learning = nil
        ignoresTap = false
        control?.beginRound()
        if key != .shift { lastShiftTap = .distantPast }
        if key != .space { lastSpace = .distantPast }
        if key != .delete { keepPick() }
        if !goesOnWithWord(key) { openWord = nil }
        if key != .delete { lastCorrection = nil }
        if endsPick(key) { pickedWord = nil }
        switch key {
        case .character(let character): type(character, slips: slips, into: target)
        case .shift: isComposing && !isComposingWord ? compose("'") : tapShift()
        case .delete: delete(in: target)
        case .numbers: face = .numbers; spaceReturnsToLetters = false
        case .symbols: face = .symbols
        case .letters: face = .letters
        case .language: toggleLanguage()
        case .emoji: commitRaw(); face = .emoji
        case .space: tapSpace(in: target)
        case .enter: tapReturn(in: target)
        // Handled where the touches are: they need more than a tap.
        case .globe, .mic, .cancelRecording, .finishRecording: break
        }
    }

    /// Marks and space look at the pick first, and marks are on another face.
    private func endsPick(_ key: Key) -> Bool {
        switch key {
        case .character(let text): text.allSatisfy { $0.isASCII && $0.isLetter }
        case .space, .shift, .numbers, .symbols, .letters: false
        default: true
        }
    }

    /// Whether what follows can still be the next word.
    private func goesOnWithWord(_ key: Key) -> Bool {
        switch key {
        case .character(let text): text.allSatisfy { $0.isASCII && $0.isLetter }
        case .shift: true
        case .delete: isComposingWord
        default: false
        }
    }

    func insertEmoji(_ emoji: String) {
        guard let target else { return }
        openWord = nil
        lastCorrection = nil
        pickedWord = nil
        learning = nil
        control?.beginRound()
        let before = target.textBefore
        corrector?.inserted(emoji, after: before, replacing: target.selected)
        followEdit(emoji, into: target, after: before)
        typed?.willInsert(after: before)
        target.insert(emoji)
        noteInsertion()
        wrote(before + emoji)
        typed?.inserted(emoji)
    }

    func moveCursor(by offset: Int) {
        if isComposingWord { commitRaw() }
        guard !isComposing else { return }
        openWord = nil
        lastCorrection = nil
        pickedWord = nil
        finishCorrection()
        endText()
        target?.moveCursor(by: offset)
        written = nil
        refreshChip()
    }

    private func type(_ character: String, slips: [KeySlip], into target: TypingTarget) {
        guard let letter = character.first, letter.isASCII, letter.isLetter else {
            // What goes before an apostrophe is I as well: i'm.
            let takesFirst = WordComposition.isEnded(by: character) && !EnglishCapitals.isAbbreviation(word.letters, then: character, after: target.textBefore)
                || word.letters == "i" && "'’".contains(character) && expectedFirst?.text == "I"
            let correction = isComposingWord && takesFirst ? correction(then: character) : nil
            if isComposingWord, !takesFirst { commitRaw() } else { commitFirst() }
            literalWord = false
            spaceReturnsToLetters = !(character.first?.isNumber ?? false)
            insert(character, into: target, before: takePickedSpace(for: character, in: target))
            lastCorrection = correction
            if Self.sentenceMarks.contains(character) { returnToLetters() }
            return
        }
        if language == .chinese { finishLoading() }
        if language == .chinese, !literalWord, shift == .off || isComposing {
            compose(letter, slips: slips)
            return
        }
        if language == .chinese { literalWord = true }
        let text = shift == .off ? character : character.uppercased()
        if shift == .once { shift = .off }
        if word.letters.count >= WordComposition.maxLetters { commitRaw() }
        if isComposingWord || mayCorrectWord(after: target.textBefore) {
            traceKey(text, slips, isFirst: !isComposing)
            word.append(text, slips: correctsKeys ? slips : [])
            readWord()
            if !wordAwaitsModel, !mayBeSettledHere {
                commitRaw()
            } else {
                publish()
                letGoSoon()
            }
            return
        }
        insert(text, into: target)
    }

    /// Such a word is kept back only as long as there is a model to ask, a
    /// contraction it may become or a correction to recall.
    private func mayCorrectWord(after before: String) -> Bool {
        guard language == .english, field.kind == .text, field.correctsWords, WordComposition.canBegin(after: before) else { return false }
        wordAwaitsModel = ranker?.isReadyForEnglish == true
        return true
    }

    /// The app's own send button takes only what is in the field. So a word
    /// with nothing to offer, and no model to wait for, goes in by itself
    /// once the typing stops.
    private func letGoSoon() {
        guard !wordAwaitsModel, let settled = word.settled else { return }
        let isUnfinished = word.hasCompletions && !CommonWords.isKnown(word.letters.lowercased()) && !isWord(word.letters)
        lettingGo = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isUnfinished ? Self.completingPause : Self.lettingGoPause))
            guard !Task.isCancelled, let self, isComposingWord, !showsAllCandidates, touches.isDisjoint(with: [.candidates, .scrolling]) else { return }
            let typed = word.letters
            guard settled != typed, let first = candidates.first, first.text == settled else { return commitRaw() }
            accept(first)
            lastCorrection = (settled, typed)
        }
    }

    private var mayBeSettledHere: Bool {
        speller != nil && (correctsKeys || word.hasCompletions || EnglishCapitals.canBegin(with: word.letters)) || openWord != nil || ([word.letters] + word.landings).contains(where: Contractions.canBegin) || corrections?.history.hasWord(beginning: word.letters) == true
    }

    /// What is known about the word without asking.
    private func readWord() {
        guard isComposingWord, let target else { return }
        word.recall(ownWord(for: word.letters))
        let before = target.textBefore
        word.contract(Contractions.reading(of: word.letters, after: before).flatMap { isBlocked($0.text) ? nil : $0 })
        if let openWord, let start = Self.start(of: openWord.typed + " ", endingIn: before) { word.join(openWord, after: start) }
        word.capitalize(as: EnglishCapitals.text(for: word.letters).flatMap { isBlocked($0) ? nil : $0 })
        // They come with the dictionary, once the keyboard is on screen.
        if speller != nil { word.complete(with: completer.completions(of: word.letters) { !isBlocked($0) }) }
        if EnglishCapitals.text(for: word.letters) != nil {
            word.land(on: nil)
        } else if correctsKeys, let speller {
            let found = spelled(by: speller, after: before)
            word.land(on: found?.text, leads: found?.leads ?? true)
        } else {
            word.land(on: landing(after: before))
        }
        word.refuse(word: refused.contains(word.letters.lowercased()), pair: word.joinedLetters.map { refused.contains($0.lowercased()) } ?? false)
    }

    /// The word that was meant where a finger was at the very edge of one
    /// key. Never in place of a word, and not for ABC or iPhone.
    private func landing(after before: String) -> String? {
        let letters = word.letters
        guard letters.count > 2, letters.dropFirst().allSatisfy(\.isLowercase), !isWord(letters), Contractions.reading(of: letters, after: before) == nil else { return nil }
        for text in word.landings.prefix(Self.maxLandings) {
            let found = Contractions.reading(of: text, after: before).flatMap { $0.leads ? $0.text : nil } ?? EnglishCapitals.text(for: text) ?? (isWord(text) ? text : nil)
            if let found, !isBlocked(found) { return found }
        }
        return nil
    }

    /// What was meant by letters that are no word, slips undone. Leads if it
    /// is likelier than a name or a new word. Not for ABC or iPhone.
    private func spelled(by speller: WordSpeller, after before: String) -> (text: String, leads: Bool)? {
        let letters = word.letters
        guard letters.count > 2, letters.dropFirst().allSatisfy(\.isLowercase), Contractions.reading(of: letters, after: before) == nil else { return nil }
        let correction = speller.correction(of: letters, slips: word.slips) { text in
            let text = Contractions.reading(of: text, after: before).flatMap { $0.leads ? $0.text : nil } ?? EnglishCapitals.applied(to: text)
            return isBlocked(text) ? nil : text
        }
        guard let correction else { return nil }
        let isCapital = letters.first?.isUppercase == true && before.last { !$0.isWhitespace }.map { !Self.sentenceMarks.contains(String($0)) } == true
        return (correction.text, correction.isLikely && !isCapital)
    }

    private func isWord(_ text: String) -> Bool { (speller?.isWord ?? ranker?.isWord ?? corrections?.isWord)?(text) == true }

    /// What stands before `text` at the end of `all`, where it is no part of
    /// a longer word.
    private static func start(of text: String, endingIn all: String) -> String? {
        guard all.hasSuffix(text) else { return nil }
        let before = String(all.dropLast(text.count))
        return WordComposition.canBegin(after: before) ? before : nil
    }

    private func isBlocked(_ text: String) -> Bool { control?.blocked.phrases.contains(text) == true }

    private func ownWord(for letters: String) -> (text: String, leads: Bool)? {
        corrections?.word(for: letters).flatMap { isBlocked($0.text) ? nil : $0 }
    }

    private func compose(_ letter: Character, slips: [KeySlip] = []) {
        guard let composition else { return }
        traceKey(String(letter), slips, isFirst: !isComposing)
        composition.append(letter, slips: slips)
        publish()
    }

    private func traceKey(_ letter: String, _ slips: [KeySlip], isFirst: Bool) {
        guard field.kind == .text else { return }
        tracer?.key(letter, nearby: slips.map { String($0.letter) }, isFirst: isFirst, before: target?.textBefore ?? "")
    }

    /// The word before it is text that was there already.
    private func traced(_ candidate: PinyinComposition.Candidate) -> String { isComposingWord ? word.own(candidate) : candidate.text }

    private func traceReading() {
        guard isComposing, tracer?.isFollowing == true else { return }
        let top = candidates.prefix(RankingRequest.maxCandidates).map(traced)
        if isComposingWord {
            tracer?.note(.read(letters: word.letters, reading: word.letters, corrected: nil, candidates: top))
        } else if let composition {
            let corrected = composition.correctedReading
            tracer?.note(.read(letters: composition.unchosenLetters, reading: composition.reading, corrected: corrected == composition.reading ? nil : corrected, candidates: top))
        }
    }

    private func delete(in target: TypingTarget) {
        if isComposing {
            tracer?.note(.deleted)
            if isComposingWord {
                word.deleteBackward()
                readWord()
                refreshShift(before: target.textBefore + word.letters)
            } else {
                composition?.deleteBackward()
            }
            publish()
            if isComposingWord { letGoSoon() }
            if !isComposing { suggest(after: target.textBefore) }
            return
        }
        if takeBackCorrection(in: target) { return }
        newPick = nil
        corrector?.deleted(after: target.textBefore, selected: target.selected)
        edits?.deleted(after: target.textBefore, selected: target.selected)
        let left = String(target.textBefore.dropLast())
        target.deleteBackward()
        noteDeletion()
        if !(left.last.map { $0.isASCII && $0.isLetter } ?? false) { literalWord = false }
        declinedCapital = false
        refreshShift(before: left)
        suggester?.deleted()
        typed?.deleted()
        suggest(after: left, afterDelete: true)
    }

    /// What the first candidate and `ending` are about to put in place of the
    /// letters, or nil where those go in as typed.
    private func correction(then ending: String) -> (text: String, typed: String)? {
        guard let first = expectedFirst, first.id != PinyinComposition.Candidate.rawID else { return nil }
        return (first.text + ending, WordComposition.isPair(first) ? word.joinedLetters ?? word.letters : word.letters)
    }

    /// The letters as typed come back, without the space or mark, so that
    /// the word can be gone on with. The next delete is an ordinary one.
    private func takeBackCorrection(in target: TypingTarget) -> Bool {
        guard let (text, typed) = lastCorrection else { return false }
        lastCorrection = nil
        guard target.selected.isEmpty, target.textBefore.hasSuffix(text) else { return false }
        let before = String(target.textBefore.dropLast(text.count))
        refused.insert(typed.lowercased())
        takeOut(text, after: before, in: target)
        insert(typed, into: target, before: before)
        return true
    }

    private func tapSpace(in target: TypingTarget) {
        if let first = expectedFirst {
            if isComposingWord {
                lastSpace = now()
                let correction = correction(then: " ")
                let open = first.id == PinyinComposition.Candidate.rawID ? word.ambiguous : nil
                accept(first, then: " ")
                openWord = open
                lastCorrection = correction
            } else {
                accept(first)
            }
            return
        }
        literalWord = false
        // The space is there already. Another one makes a full stop.
        if endsWithPick(target) {
            pickedWord = nil
            lastSpace = now()
            return
        }
        let before = target.textBefore
        let isDouble = now().timeIntervalSince(lastSpace) < Self.doubleSpace
        lastSpace = now()
        if isDouble, before.hasSuffix(" "), let last = before.dropLast().last, last.isLetter || last.isNumber || ")）\"”'".contains(last) {
            target.deleteBackward()
            typed?.deleted()
            insert(language == .chinese ? "。" : ". ", into: target, before: String(before.dropLast()))
            lastSpace = .distantPast
        } else {
            insert(" ", into: target)
        }
        if face == .numbers || face == .symbols, spaceReturnsToLetters {
            face = .letters
        }
        spaceReturnsToLetters = false
    }

    private func endsWithPick(_ target: TypingTarget) -> Bool {
        guard let pickedWord else { return false }
        return target.selected.isEmpty && target.textBefore.hasSuffix(pickedWord)
    }

    /// Deletes the space a pick brought, if `mark` belongs right behind the
    /// word. Returns the text that is left, or nil where nothing changes. A
    /// straight quote may as well open the next word.
    private func takePickedSpace(for mark: String, in target: TypingTarget) -> String? {
        guard mark != "\"", WordComposition.isEnded(by: mark), endsWithPick(target) else { return nil }
        let before = target.textBefore
        target.deleteBackward()
        typed?.deleted()
        return String(before.dropLast())
    }

    /// After these the next thing typed is nearly always a word.
    private static let sentenceMarks: Set<String> = [",", ".", "?", "!", ";", ":", "，", "。", "？", "！", "；", "："]

    /// A number field starts on the numbers, and 3.14 or 12:30 goes on there.
    private func returnToLetters() {
        guard face == .numbers || face == .symbols, field.kind != .numeric else { return }
        face = .letters
        spaceReturnsToLetters = false
    }

    private func tapReturn(in target: TypingTarget) {
        if isComposing {
            let isWord = isComposingWord
            commitRaw()
            guard isWord else { return }
        }
        guard now() >= returnBlockedUntil, isReturnEnabled else { return }
        literalWord = false
        let before = target.textBefore
        corrector?.finish(before)
        edits?.finish()
        target.returnKey()
        // It may have sent the text or added a line.
        noteDeletion()
        declinedCapital = false
        refreshShift(before: before + "\n")
        endText()
        suggest(after: before + "\n")
    }

    private func toggleLanguage() {
        guard canTypeChinese else { return }
        commitRaw()
        literalWord = false
        language = language == .chinese ? .english : .chinese
        // An address field asks for English once; it isn't a preference.
        if !fieldIsLatin { memory.language = language }
        shift = .off
        declinedCapital = false
        let before = target?.textBefore ?? ""
        refreshShift(before: before)
        suggest(after: before)
    }

    private func insert(_ text: String, into target: TypingTarget, before: String? = nil, from source: CorrectionTracker.Source? = nil) {
        // The proxy may not show an edit until later, so what the text will
        // be is worked out from what it was.
        let before = before ?? target.textBefore
        openWord = nil
        pickedWord = nil
        corrector?.inserted(text, from: source, after: before, replacing: target.selected)
        followEdit(text, into: target, after: before)
        typed?.willInsert(after: before)
        target.insert(text)
        noteInsertion()
        declinedCapital = false
        refreshShift(before: before + text)
        suggester?.inserted(text, after: before, field: field)
        typed?.inserted(text, from: source)
        wrote(before + text)
        suggest(after: before + text)
    }

    private func followEdit(_ text: String, into target: TypingTarget, after before: String) {
        // Sent before the field could tell: this is the next message.
        if before.isEmpty, !target.field.hasText { edits?.finish() }
        edits?.inserted(text, after: before, replacing: target.selected)
    }

    // MARK: - Shift

    private func tapShift() {
        let isDouble = now().timeIntervalSince(lastShiftTap) < Self.doubleTap
        lastShiftTap = isDouble ? .distantPast : now()
        if isDouble {
            shift = .locked
        } else {
            declinedCapital = shift == .once && shiftIsAutomatic
            shift = shift == .off ? .once : .off
        }
        shiftIsAutomatic = false
        if language == .chinese, shift == .off { literalWord = false }
    }

    private func refreshShift(before: String) {
        guard shift != .locked, shift == .off || shiftIsAutomatic else { return }
        let wanted = language == .english && !declinedCapital && Self.startsCapital(after: before, field.capitalization)
        shift = wanted ? .once : .off
        shiftIsAutomatic = wanted
    }

    static func startsCapital(after before: String, _ rule: TypingField.Capitalization) -> Bool {
        switch rule {
        case .none: return false
        case .all: return true
        case .words: return before.last?.isWhitespace ?? true
        case .sentences:
            let spaces = before.reversed().prefix { $0 == " " }.count
            guard let last = before.dropLast(spaces).last else { return true }
            if last.isNewline || "。！？".contains(last) { return true }
            return spaces > 0 && ".!?".contains(last)
        }
    }

    // MARK: - Composition

    /// A tap in the bar. Just after a new order it means what was there before.
    func choose(_ candidate: PinyinComposition.Candidate) {
        defer { overtaken = nil }
        guard !ignoresTap else { return }
        control?.beginRound()
        // The places the finger saw.
        guard let place = inList(candidates).firstIndex(of: candidate) else {
            // Only a new order may have taken it away. After a key it no
            // longer stands for these letters.
            if (aimedAt ?? recentlyShown)?.candidates.contains(candidate) == true { pick(candidate) }
            return
        }
        if let aimed = aimedAt.map({ inList($0.candidates) }), aimed.indices.contains(place) {
            pick(aimed[place])
        } else if overtaken.map({ inList($0.candidates).dropFirst(place).first?.text == candidate.text }) ?? true {
            pick(candidate)
        }
    }

    private func pick(_ candidate: PinyinComposition.Candidate) {
        guard isComposingWord else { return accept(candidate) }
        accept(candidate, then: " ")
        if !isComposing { pickedWord = candidate.text + " " }
    }

    /// `ending` follows an English word, in one go with it.
    private func accept(_ candidate: PinyinComposition.Candidate, then ending: String = "", in group: PinyinComposition.ReadingGroup? = nil) {
        guard let target else { return }
        keepPick()
        tracer?.note(.picked(traced(candidate), place: candidates.firstIndex(of: candidate), first: candidates.first.map(traced) ?? ""))
        if isComposingWord {
            if let typed = word.pickFirst(candidate) {
                let before = target.textBefore
                tracer?.note(.inserted(candidate.text + " "))
                readWord()
                publish(afterPick: true)
                insert(candidate.text + " ", into: target, before: before, from: .word(typed))
                // The rest is already begun.
                refreshShift(before: before + candidate.text + " " + word.letters)
                return
            }
            let letters = word.letters, joined = word.joined, own = word.own(candidate)
            if candidate.id == PinyinComposition.Candidate.rawID, let offered = spaceCandidate, offered.id != candidate.id { kept.insert(letters.lowercased()) }
            // Picked from the bar, it is wanted after all.
            if candidate.id != PinyinComposition.Candidate.rawID {
                refused.remove(((WordComposition.isPair(candidate) ? word.joinedLetters : nil) ?? letters).lowercased())
            }
            word = WordComposition()
            tracer?.note(.inserted(own))
            publish()
            if WordComposition.isPair(candidate), let joined { return accept(candidate.text + ending, for: joined, letters, in: target) }
            // The start of a word is no way to misspell it.
            insert(candidate.text + ending, into: target, from: .word(WordComposition.isCompletion(candidate) ? candidate.text : letters))
            return
        }
        guard let composition else { return }
        let text = if let group { composition.choose(candidate, in: group) } else { composition.choose(candidate) }
        if text != nil, picks?.mayLearn() == true { newPick = composition.lastPick }
        if let text { tracer?.note(.inserted(text)) }
        publish(afterPick: true)
        if let text { insert(text, into: target, from: composition.lastPick.map { .pinyin($0) }) }
        if !isComposing { blockReturn() }
    }

    /// it's raining takes the place of its as well. That is the only text
    /// here ever changed after it went in, and the bar showed it first.
    private func accept(_ text: String, for joined: WordComposition.Joined, _ letters: String, in target: TypingTarget) {
        let old = joined.word.typed + " ", new = joined.word.contraction + " "
        guard let before = Self.start(of: old, endingIn: target.textBefore) else {
            return insert(String(text.dropFirst(new.count)), into: target, from: .word(letters))
        }
        takeOut(old, after: before, in: target)
        insert(new, into: target, before: before, from: .word(joined.word.typed))
        insert(String(text.dropFirst(new.count)), into: target, before: before + new, from: .word(letters))
    }

    /// Deletes `text`, which stands right before the cursor.
    private func takeOut(_ text: String, after before: String, in target: TypingTarget) {
        corrector?.takenOut(text, after: before)
        for _ in text {
            target.deleteBackward()
            typed?.deleted()
        }
    }

    /// Taken back at once, a pick was a slip; anything else confirms it.
    private func keepPick() {
        guard let newPick else { return }
        self.newPick = nil
        // Put together from its characters, it is still blocked.
        guard !isBlocked(newPick.phrase) else { return }
        picks?.history.record(newPick)
    }

    private func finishCorrection() {
        if let target { corrector?.finish(target.textBefore) }
    }

    func loadMoreCandidates() {
        // A filtered list is complete.
        guard filtered == nil, let composition, composition.loadMore() else { return }
        candidates = composition.candidates
    }

    /// Throws the letters away: the "start over" key.
    func discardComposition() {
        guard isComposing else { return }
        endComposition()
        blockReturn()
        suggest(after: target?.textBefore ?? "")
    }

    /// A mark typed after pinyin accepts the best guess: 你好，
    private func commitFirst() {
        guard let first = expectedFirst else { return }
        accept(first)
        commitRaw()
    }

    private func commitRaw() {
        if isComposingWord {
            let text = word.letters
            word = WordComposition()
            tracer?.note(.insertedLetters(text))
            publish()
            if let target { insert(text, into: target) }
            return
        }
        guard isComposing, let composition else { return }
        let text = composition.takeRaw()
        tracer?.note(.insertedLetters(text))
        publish()
        blockReturn()
        if let target { insert(text, into: target) }
    }

    private func endComposition() {
        if isComposing { tracer?.note(.discarded) }
        composition?.clear()
        word = WordComposition()
        openWord = nil
        lastCorrection = nil
        pickedWord = nil
        publish()
    }

    /// After a pick the rest is a new question, and no letter is on its way.
    private func publish(afterPick: Bool = false, sameLetters: Bool = false) {
        overtaken = touches.contains(.candidates) && isComposing ? overtaken ?? aimedAt ?? Bar(candidates: candidates) : nil
        heldChange = nil
        heldAnswer = nil
        learning = nil
        earlier = nil
        aimedAt = nil
        isUntouched = true
        isFrozen = false
        candidates = isComposingWord ? word.candidates : composition?.candidates ?? []
        reading = isComposing && !isComposingWord ? (composition?.reading ?? "") : ""
        if !isComposing {
            if showsAllCandidates { panel = nil }
            // The bar goes away, and may not hear of the finger lifting.
            touches.subtract([.candidates, .scrolling])
        }
        if !sameLetters {
            filter.group = nil
            filter.stroke = nil
        }
        applyFilter()
        // Whoever narrowed the list down is still looking through it.
        isBrowsing = filtered != nil
        ranker?.cancel()
        local?.cancel()
        lettingGo?.cancel()
        traceReading()
        if !isComposing { tracer?.finish() }
        if isComposing {
            hideSuggestions()
            // Known already, it is simply how these candidates come.
            askForOrder(afterPick: afterPick) { $0() }
        }
        refreshChip()
    }

    private func askForOrder(afterPick: Bool = false, ifKnown applyNow: (@escaping () -> Void) -> Void) {
        guard let ranker else { return rankHere() }
        if isComposingWord {
            let word = word
            // Most words end soon after a pause, if there is one at all.
            let known = ranker.start(letters: word.question, isFull: true) { word.request(before: $0) } apply: { [weak self] answer in
                self?.receive(answer)
            }
            if let known { applyNow { [weak self] in self?.use(known) } }
        } else if let composition {
            let known = ranker.start(letters: composition.unchosenLetters, isFull: afterPick || composition.isWorthAskingSoon) { [weak self] in
                self?.local?.settles(composition.nature) ?? false
            } request: {
                composition.rankingRequest(before: $0)
            } apply: { [weak self] answer in
                self?.receive(answer)
            }
            if let known { applyNow { [weak self] in self?.use(known) } }
            if !isDecision(known) { rankHere() }
        }
    }

    /// Needs no pause and no agreement: nothing leaves the phone.
    private func rankHere() {
        guard let local, !isComposingWord, let composition else { return }
        local.start { composition.localQuestion(before: $0) } apply: { [weak self] winner in
            self?.changeUnseen {
                composition.use(RankingAnswer(correction: winner, order: []), isLocal: true)
                self?.candidates = composition.candidates
                self?.tracer?.note(.localApplied(first: composition.candidates.first?.text ?? ""))
            }
        }
    }

    /// What it decides is better than what the model on the phone does. With
    /// nothing from it, or nothing in time, that one goes on.
    private func receive(_ answer: @escaping CandidateRanker.Answer) {
        let isTooLate = isFrozen && !isBrowsing
        if isTooLate { ranker?.landed(.touched) } else if isDecision(answer) { local?.cancel() }
        changeOrder { [weak self] in self?.use(answer) }
    }

    /// A sentence that may be shown, or an order.
    private func isDecision(_ answer: CandidateRanker.Answer?) -> Bool {
        guard let answer = answer?() else { return false }
        if answer.isOrdered { return true }
        guard let sentence = answer.correction else { return false }
        return control?.blocked.phrases.contains(sentence) != true
    }

    private func use(_ held: @escaping CandidateRanker.Answer) {
        // Not while the user is looking through all of them.
        guard !isBrowsing else {
            heldAnswer = held
            ranker?.isHeldBack = true
            return
        }
        guard let answer = held() else {
            ranker?.landed(.withdrawn)
            return
        }
        if isComposingWord {
            word.keep()
            if let correction = answer.correction { word.offer(correction, isWord: ranker?.isWord(word.letters) == true, except: control?.blocked.phrases ?? []) }
            candidates = word.candidates
        } else if let composition {
            composition.use(answer)
            candidates = composition.candidates
        }
        tracer?.note(.cloudApplied(first: candidates.first.map(traced) ?? ""))
        if let correction = answer.correction {
            let place = candidates.firstIndex { $0.text == correction }
            ranker?.landed(place == 0 ? .led : place == nil ? .unlisted : .behind)
        }
    }

    // MARK: - Before typing

    /// A tap in the bar. Just after a change it means what was there before,
    /// and nothing if that was something else.
    func choose(suggestion: String) {
        guard !ignoresTap, let target, let place = suggestions.firstIndex(of: suggestion) else { return }
        let shown = (aimedAt ?? recentlyShown)?.suggestions ?? suggestions
        guard shown.indices.contains(place) else { return }
        let text = shown[place], before = target.textBefore
        if suggester?.isOutdated == true {
            // Something was turned off since: only what is still offered.
            suggest(after: before)
            guard suggestions.contains(text) else { return }
        }
        let isWhole = PhraseContext(before: before, returnKey: field.returnKey).place != .middle
        if isWhole { edits?.finish() }
        insert(text, into: target)
        if isWhole { edits?.began(text, after: before) }
    }

    private func suggest(after before: String, afterDelete: Bool = false) {
        guard !isComposing else { return }
        hideSuggestions()
        guard let suggester, !literalWord else { return }
        guard surface == .typing else { return suggester.skip(.onVoicePanel) }
        guard language == .chinese else { return suggester.skip(.notTypingChinese) }
        suggestedAfter = before
        suggestionRound += 1
        let blocked = control?.blocked.phrases ?? []
        // In the middle of a sentence it is only the rest of one.
        let isWhole = PhraseContext(before: before, returnKey: field.returnKey).place != .middle
        let edited: ([String]) -> [String] = { [corrections] texts in
            (isWhole ? PhraseSuggester.rests(of: corrections?.edited(texts, before: before, except: blocked) ?? texts, after: before) : texts).filter { !blocked.contains($0) }
        }
        let associations = (composition?.associations(after: before) ?? []).filter { !blocked.contains($0) }
        suggestions = edited(suggester.suggestions(before: before, field: field, associations: associations, afterDelete: afterDelete) { [weak self] texts in
            self?.changeOrder {
                self?.suggestionRefreshes += 1
                self?.suggestions = edited(texts())
            }
        })
        // What the bar shows follows from the last key or tap. Another one
        // right after it wasn't meant for these.
        if !suggestions.isEmpty { earlier = (Bar(), now().addingTimeInterval(Self.reactionTime)) }
    }

    /// The field may show only the end of what it held.
    private func isSuggested(after before: String) -> Bool {
        guard let suggestedAfter else { return false }
        return before == suggestedAfter || (!before.isEmpty && suggestedAfter.hasSuffix(before))
    }

    private func hideSuggestions() {
        suggester?.cancel()
        learning = nil
        heldChange = nil
        aimedAt = nil
        isFrozen = false
        suggestedAfter = nil
        if !suggestions.isEmpty { suggestions = [] }
    }

    /// What was typed so far stands: it was sent, or the user moved on.
    private func endText() {
        suggester?.endPhrase()
        typed?.finish()
    }

    private func settleSuggestions() {
        hideSuggestions()
        endText()
    }

    // MARK: - What was learned

    var mayDecide: Bool { control != nil }

    /// False when there is nothing to decide about it: without Full Access
    /// nothing is learned, and the letters as typed can't be left out.
    /// `isTouch` when a finger did it, which is still down.
    @discardableResult
    func longPressed(_ candidate: PinyinComposition.Candidate, isTouch: Bool = true) -> Bool {
        guard let place = candidates.firstIndex(of: candidate) else { return false }
        let aimed = aimedAt?.candidates.dropFirst(place).first ?? candidate
        return ask(about: aimed.text, isText: aimed.id != PinyinComposition.Candidate.rawID, isTouch: isTouch)
    }

    @discardableResult
    func longPressed(suggestion: String, isTouch: Bool = true) -> Bool {
        guard suggestions.contains(suggestion) else { return false }
        return ask(about: suggestion, isText: true, isTouch: isTouch)
    }

    private func ask(about phrase: String, isText: Bool, isTouch: Bool) -> Bool {
        guard let control else { return false }
        // What was picked just before may be the very thing to undo.
        control.beginRound()
        keepPick()
        let actions = control.actions(for: phrase, isText: isText)
        guard !actions.isEmpty else { return false }
        ignoresTap = isTouch
        learning = LearningPrompt(phrase: phrase, step: .choosing(actions))
        return true
    }

    func perform(_ action: LearningAction) {
        guard let prompt = learning, case let .choosing(actions) = prompt.step, actions.contains(action), let control else { return }
        let isDone = control.perform(action, on: prompt.phrase)
        if isDone, case .undo = action {} else if isDone { corrector?.forget(prompt.phrase) }
        showWords()
        learning = LearningPrompt(phrase: prompt.phrase, step: isDone ? .done(action) : .failed)
    }

    /// Everything as before `perform`.
    func revertLearning() {
        guard let prompt = learning, case let .done(action) = prompt.step, let control else { return }
        let isDone = control.revert(action, on: prompt.phrase)
        showWords()
        if !isDone { learning = LearningPrompt(phrase: prompt.phrase, step: .failed) }
    }

    func closeLearning() { learning = nil }

    /// The bar as it is now that the user's words changed.
    private func showWords() {
        if isComposingWord {
            word.forgetOffers()
            readWord()
            publish()
        } else if isComposing {
            composition?.reload()
            publish(sameLetters: true)
        } else {
            suggest(after: suggestedAfter ?? target?.textBefore ?? "")
        }
    }

    // MARK: - Touches and a changing order

    /// Call for every touch that begins, and once none is left in `area`.
    func touched(_ area: TouchArea, isDown: Bool) {
        guard isDown else {
            touches.remove(area)
            if area == .keys, aimedAt != nil { settledOrders += 1 }
            if touches.isEmpty, let change = heldChange {
                heldChange = nil
                apply(change)
            }
            return
        }
        touches.insert(area)
        isUntouched = false
        if area == .candidates {
            overtaken = nil
            ignoresTap = false
        }
        if area != .keys, !(candidates.isEmpty && suggestions.isEmpty) {
            if !isFrozen, isComposing { tracer?.note(.frozen) }
            isFrozen = true
            if !isBrowsing, heldChange != nil {
                heldChange = nil
                ranker?.landed(.touched)
            }
        }
        // Kept after the finger lifts: the tap may be reported later.
        if area != .scrolling { aimedAt = recentlyShown }
    }

    /// Nothing moves under a finger, nor once the user reached for the bar:
    /// what comes too late for these words is dropped.
    private func changeOrder(_ change: @escaping () -> Void) {
        guard !isFrozen || isBrowsing else { return }
        if touches.isEmpty { apply(change) } else { heldChange = change }
    }

    /// For a change right behind the key it follows from: nobody can have read
    /// the bar in between, so it is simply how these candidates come. Lifting
    /// the finger from that key doesn't matter, but any new touch does.
    private func changeUnseen(_ change: @escaping () -> Void) {
        guard !isBrowsing else { return }
        if isUntouched, touches.isDisjoint(with: [.candidates, .scrolling]) { change() } else { changeOrder(change) }
    }

    private func apply(_ change: () -> Void) {
        let before = Bar(candidates: candidates, suggestions: suggestions)
        change()
        guard Bar(candidates: candidates, suggestions: suggestions) != before else { return }
        earlier = (before, now().addingTimeInterval(Self.reactionTime))
        guard candidates.first != before.candidates.first else { return }
        settling?.cancel()
        settling = Task { [weak self] in
            // Just after it, not just before.
            try? await Task.sleep(for: .seconds(Self.reactionTime + 0.01))
            if !Task.isCancelled { self?.settledOrders += 1 }
        }
    }

    private var recentlyShown: Bar? {
        earlier.flatMap { now() < $0.until ? $0.bar : nil }
    }

    /// The first candidate as far as the user can know.
    private var expectedFirst: PinyinComposition.Candidate? {
        ((aimedAt ?? recentlyShown)?.candidates ?? candidates).first
    }

    /// What space puts in if it is pressed now: the one that is highlighted.
    /// Behind a new order that is still the old one for a moment.
    var spaceCandidate: PinyinComposition.Candidate? {
        _ = settledOrders
        let aimed = touches.contains(.keys) ? aimedAt : nil
        return ((aimed ?? recentlyShown)?.candidates ?? candidates).first
    }

    private func blockReturn() {
        returnBlockedUntil = now().addingTimeInterval(Self.returnPause)
    }

    var isReturnEnabled: Bool { isComposing || !field.returnNeedsText || field.hasText }
}
