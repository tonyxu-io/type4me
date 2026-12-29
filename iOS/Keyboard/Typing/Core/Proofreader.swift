import Foundation
import Observation

/// What the user made of earlier edits. Outlives the keyboard being closed
/// and opened, and keeps no text once the process ends.
final class ProofreadingMemory {
    /// With a little of what came before it: elsewhere it may be wrong.
    fileprivate var ignored: Set<String> = []
    /// Put back after it was fixed, so it is meant like that anywhere.
    fileprivate var restored: Set<String> = []
    fileprivate(set) var record: ProofreadingRecord { didSet { save(record) } }
    private let save: (ProofreadingRecord) -> Void

    init(record: ProofreadingRecord = ProofreadingRecord(), save: @escaping (ProofreadingRecord) -> Void = { _ in }) {
        self.record = record
        self.save = save
    }
}

/// Looks over what has been typed or dictated, quietly: it says nothing while
/// it works or when all is well. Text still being composed is none of its
/// business.
///
/// `text` is what stood before the cursor when it last looked, and every edit
/// has its place in there. Before anything else happens that is compared with
/// the field as it is now: what was typed on leaves the edits before it where
/// they are, and an edit whose text changed is gone. So nothing newer is ever
/// overwritten.
@MainActor
@Observable
final class Proofreader {
    struct Timing {
        /// Without a key.
        var pause = Duration.milliseconds(500)
        /// After a mark or dictation, only until the field shows it.
        var mark = Duration.milliseconds(120)
        /// How long the field may take to show an edit made here.
        var settle = Duration.milliseconds(300)
        /// While something is being composed, or a panel is open.
        var busy = Duration.milliseconds(800)
        var done = Duration.seconds(4)
        var timeout = Duration.seconds(12)
    }

    /// The text before the cursor of one field.
    struct Field: Equatable {
        let id: UUID
        let before: String
        /// Off where the field asks not to be corrected. It can still be
        /// looked over by hand.
        var allowsAutomatic = true
    }

    enum Problem: Equatable {
        case nothing
        /// Read Field Context is off.
        case mayNotRead
        case privateText
        case notAgreed
        case failed(TypingAssistanceOutcome)
    }

    struct Failure: Error { let problem: Problem }

    /// What was just fixed. `edits` would take it back.
    struct Done: Equatable {
        fileprivate(set) var edits: [ProofreadingEdit]
        let isAutomatic: Bool
        fileprivate let id: Int
        var count: Int { edits.count }
    }

    /// A check the user asked for.
    enum Manual: Equatable {
        /// What would be sent.
        case choosing(String)
        case asking
        case clean
        case stopped(Problem)
    }

    /// What there is to decide about, in order.
    private(set) var edits: [ProofreadingEdit] = []
    /// Typing on puts it away. What is still open then only shows as a number
    /// on the assistant's button.
    private(set) var showsInBar = false
    private(set) var done: Done?
    private(set) var manual: Manual?
    private(set) var scope = ProofreadingScope.lastSentence
    /// Those that Fix All takes.
    var fixable: [ProofreadingEdit] { edits.filter { $0.action != .confirm && obstacle(to: $0) == nil } }

    /// Why an edit can only be shown. The rest of the text up to the cursor
    /// would have to be typed anew for it.
    enum Obstacle: Equatable {
        case tooFar
        /// A mention, an attachment or a line break is in the way.
        case formatting
    }

    func obstacle(to edit: ProofreadingEdit) -> Obstacle? { Self.obstacle(in: text, from: edit.start) }

    /// What was just fixed can still be taken back.
    var canUndo: Bool { done?.edits.first.map { Self.obstacle(in: text, from: $0.start) == nil } ?? false }

    private static func obstacle(in text: [Character], from start: Int) -> Obstacle? {
        guard start < text.count else { return nil }
        if text.count - start > reach { return .tooFar }
        let retyped = String(text[start...])
        return retyped.contains(where: \.isNewline) || PlainText.losesContent(retyped) ? .formatting : nil
    }
    /// The bar has something to show.
    var isInBar: Bool { done != nil || showsInBar && !edits.isEmpty }

    /// Where the text goes, named before it is sent by hand.
    let service: String

    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let memory: ProofreadingMemory
    @ObservationIgnored private let mode: () -> ProofreadingMode
    @ObservationIgnored private let read: () -> Result<Field, Failure>
    @ObservationIgnored private let isBusy: () -> Bool
    @ObservationIgnored private let mayAsk: () -> Bool
    @ObservationIgnored private let isSensitive: (String) -> Bool
    @ObservationIgnored private let isWord: (String) -> Bool
    @ObservationIgnored private let isKnownName: (String) -> Bool
    @ObservationIgnored private let leavesAlone: (String) -> Bool
    @ObservationIgnored private let replace: (_ old: String, _ new: String) -> Void
    @ObservationIgnored private let learn: (ProofreadingEdit) -> Void
    @ObservationIgnored private let questions: ModelQuestions
    @ObservationIgnored private let manualQuestions: ModelQuestions
    @ObservationIgnored private let outcome: Outcome
    private final class Outcome { var last: TypingAssistanceOutcome? }

    @ObservationIgnored private var field: UUID?
    @ObservationIgnored private var text: [Character] = []
    /// How much of `text` has been looked at.
    @ObservationIgnored private var covered = 0
    /// Something was typed that hasn't been.
    @ObservationIgnored private var isDirty = false
    /// Dictated, so the last word is complete, and all of it is checked.
    @ObservationIgnored private var isDictated = false

    private struct Question {
        let id: Int
        var start: Int
        let count: Int
        let isManual: Bool
        let isFinished: Bool
        let key: String
        var end: Int { start + count }
    }
    @ObservationIgnored private var question: Question?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The answer to `question`, while there is no time for it.
    @ObservationIgnored private var arrived: [ProofreadingFinding]??
    /// What the model said about sentences that weren't changed since.
    @ObservationIgnored private var answers: [String: [ProofreadingFinding]] = [:]

    /// Until it fires the field may still show the text from before.
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// What the text should end with by then.
    @ObservationIgnored private var expected = ""
    @ObservationIgnored private var tries = 0
    /// Taps that came before the field showed the last edit.
    @ObservationIgnored private var queued: [() -> Void] = []
    @ObservationIgnored private var doneTimer: Task<Void, Never>?
    @ObservationIgnored private var lastID = 0
    @ObservationIgnored private var appeared = ContinuousClock.now

    private static let maxAutomatic = 300
    static let maxLength = 1_000
    /// Everything after an edit is typed anew. Further back that takes too
    /// long.
    private static let reach = 400
    private static let maxAnswers = 40
    private static let maxTries = 3
    private static let anchor = 24
    /// A tap right after the bar changed was meant for what was there.
    private static let reactionTime = Duration.milliseconds(250)

    init(
        service: String, timing: Timing = Timing(), memory: ProofreadingMemory,
        mode: @escaping () -> ProofreadingMode,
        read: @escaping () -> Result<Field, Failure>,
        isBusy: @escaping () -> Bool = { false },
        mayAsk: @escaping () -> Bool,
        isSensitive: @escaping (String) -> Bool = { _ in false },
        isWord: @escaping (String) -> Bool,
        isKnownName: @escaping (String) -> Bool = { _ in false },
        leavesAlone: @escaping (String) -> Bool = { _ in false },
        replace: @escaping (_ old: String, _ new: String) -> Void,
        learn: @escaping (ProofreadingEdit) -> Void = { _ in },
        complete: @escaping ModelQuestions.Complete
    ) {
        self.service = service
        self.timing = timing
        self.memory = memory
        self.mode = mode
        self.read = read
        self.isBusy = isBusy
        self.mayAsk = mayAsk
        self.isSensitive = isSensitive
        self.isWord = isWord
        self.isKnownName = isKnownName
        self.leavesAlone = leavesAlone
        self.replace = replace
        self.learn = learn
        questions = ModelQuestions(timeout: timing.timeout, complete: complete)
        let outcome = Outcome()
        self.outcome = outcome
        manualQuestions = ModelQuestions(timeout: timing.timeout, rest: .zero, report: { outcome.last = $0 }, complete: complete)
    }

    /// A little of what stands around it, to tell where it is.
    func surroundings(of edit: ProofreadingEdit) -> (before: String, after: String) {
        guard edit.end <= text.count else { return ("", "") }
        let start = max(Sentences.start(in: text, at: edit.start), edit.start - Self.shownAround)
        let after = text[edit.end...].prefix(Self.shownAround).prefix { !$0.isNewline }
        return (String(text[start..<edit.start]), String(after))
    }
    private static let shownAround = 12

    // MARK: - What happens in the field

    /// Text went in, or with an empty `new` out, at the cursor.
    func typed(_ new: String) {
        showsInBar = false
        guard mode() != .manual || !edits.isEmpty || done != nil else { return }
        isDirty = true
        expected = new
        tries = 0
        schedule(new.last.map(Sentences.isMark) == true ? timing.mark : timing.pause)
    }

    /// All of `new` is looked over, not only its last sentence.
    func dictated(_ new: String) {
        guard mode() != .manual else { return }
        isDictated = true
        typed(new)
        schedule(timing.mark)
    }

    /// The field changed other than by typing here, or only says that it did.
    func fieldChanged() {
        if case .choosing = manual { choose(scope) }
        // It may still describe the field from before the last edit. The
        // timer looks at it then.
        guard timer == nil else { return }
        guard case .success(let now) = read() else { return forget() }
        guard now.id == field else { return adopt(now) }
        // The cursor moved, or the app changed the text.
        if Array(now.before) != text { adopt(now) }
    }

    func cursorMoved() {
        guard field != nil else { return }
        forget()
    }

    /// Everything but what the user has decided.
    func close() {
        forget()
        manual = nil
    }

    private func forget() {
        timer?.cancel()
        timer = nil
        cancelQuestion()
        if manual == .asking { manual = .stopped(.nothing) }
        edits = []
        showsInBar = false
        done = nil
        queued = []
        isDirty = false
        isDictated = false
        field = nil
        text = []
        covered = 0
    }

    /// What is there already was written or seen before, so it isn't checked.
    private func adopt(_ now: Field) {
        forget()
        field = now.id
        text = Array(now.before)
        covered = text.count
    }

    // MARK: - When to look

    private func schedule(_ delay: Duration) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.look()
        }
    }

    private func look() {
        timer = nil
        guard !isBusy() else {
            if isDirty || arrived != nil || !queued.isEmpty { schedule(timing.busy) }
            return
        }
        guard case .success(let now) = read() else { return forget() }
        if !expected.isEmpty, !now.before.hasSuffix(expected), !expected.hasSuffix(now.before) || now.before.isEmpty, tries < Self.maxTries {
            tries += 1
            return schedule(timing.mark)
        }
        expected = ""
        follow(now)
        if case .choosing = manual { choose(scope) }
        // A tap that changes the field has to show there before the next.
        while timer == nil, !queued.isEmpty { queued.removeFirst()() }
        guard timer == nil else { return }
        if let arrived { take(arrived) }
        if timer == nil, isDirty { check(now) }
    }

    /// Moves everything to where it is in the field now, and drops what isn't
    /// there any more.
    private func follow(_ now: Field) {
        let isNew = field != now.id
        if isNew {
            let wasDirty = isDirty, wasDictated = isDictated
            forget()
            (isDirty, isDictated) = (wasDirty, wasDictated)
            field = now.id
        }
        let new = Array(now.before)
        let hadText = !text.isEmpty
        let (shift, same) = Self.alignment(text, new)
        func isThere(_ start: Int, _ end: Int) -> Bool {
            start >= shift && end - shift <= same && !(end - shift < new.count && end > shift && ProofreadingRequest.isSameWord(new[end - shift - 1], new[end - shift]))
        }
        edits = edits.filter { isThere($0.start, $0.end) }.map { var edit = $0; edit.start -= shift; return edit }
        if var last = done {
            last.edits = last.edits.filter { isThere($0.start, $0.end) }.map { var edit = $0; edit.start -= shift; return edit }
            done = last.edits.isEmpty ? nil : last
        }
        if var asked = question {
            if asked.start >= shift, asked.end - shift <= same {
                asked.start -= shift
                question = asked
            } else {
                cancelQuestion()
                if asked.isManual { manual = nil } else { isDirty = true }
            }
        }
        covered = isNew || hadText && same == 0 ? Sentences.lastStart(in: new) : max(0, min(covered - shift, same))
        text = new
    }

    /// How far `new` begins later than `old`, as apps show the keyboard only
    /// the last part of a long text, and how much of it is unchanged.
    private static func alignment(_ old: [Character], _ new: [Character]) -> (shift: Int, same: Int) {
        func same(_ shift: Int) -> Int { zip(old.dropFirst(shift), new).prefix { $0 == $1 }.count }
        let unmoved = same(0)
        guard unmoved < anchor, new.count >= anchor, old.count > anchor else { return (0, unmoved) }
        let start = new.prefix(anchor)
        let places = (1...old.count - anchor).filter { old[$0] == start.first && old[$0..<$0 + anchor].elementsEqual(start) }
        guard places.count == 1 else { return (0, unmoved) }
        return (places[0], same(places[0]))
    }

    // MARK: - Looking

    private func check(_ now: Field) {
        // One at a time. This goes on once it is answered.
        guard question == nil else { return }
        isDirty = false
        let isFinished = isDictated
        isDictated = false
        guard mode() != .manual, now.allowsAutomatic, covered < text.count else { return }
        let limit = isFinished ? Self.maxLength : Self.maxAutomatic
        let start = Sentences.start(in: text, from: Sentences.start(in: text, at: covered), limit: limit)
        let local = LocalProofreader(isWord: isWord, leavesAlone: leavesAlone).findings(in: Array(text[start...]), isFinished: isFinished)
        receive(local, in: start..<text.count, isFromModel: false, isManual: false, isFinished: isFinished)
        // What was fixed just now is asked about as it is now.
        let part = String(text[start...])
        guard Self.isWorthAsking(part), mayAsk(), !isSensitive(part) else {
            covered = text.count
            return
        }
        let key = Self.key(part)
        if let known = answers[key] {
            // The field doesn't show the fix from above yet.
            guard timer == nil else {
                isDirty = true
                isDictated = isFinished
                return
            }
            covered = text.count
            receive(known, in: start..<text.count, isFromModel: true, isManual: false, isFinished: isFinished)
        } else {
            ask(start, key, isManual: false, isFinished: isFinished)
        }
    }

    /// A mark at the end changes nothing about the words before it.
    private static func key(_ part: String) -> String {
        String(part.reversed().drop { $0.isWhitespace || Sentences.isMark($0) }.reversed())
    }

    private static func isWorthAsking(_ part: String) -> Bool {
        part.unicodeScalars.filter(\.properties.isIdeographic).count > 1 || part.split { !$0.isLetter }.count > 1
    }

    private func ask(_ start: Int, _ key: String, isManual: Bool, isFinished: Bool) {
        lastID += 1
        let asked = Question(id: lastID, start: start, count: text.count - start, isManual: isManual, isFinished: isFinished, key: key)
        question = asked
        let request = ProofreadingRequest(revision: asked.id, text: String(text[start...]), before: String(text[..<start].suffix(ProofreadingRequest.contextLength)))
        outcome.last = nil
        task = Task { [weak self, questions = isManual ? manualQuestions : questions] in
            let found = await questions.ask(system: request.system, user: request.user, read: request.findings)
            guard !Task.isCancelled else { return }
            self?.answered(asked.id, found)
        }
    }

    private func answered(_ id: Int, _ found: [ProofreadingFinding]?) {
        guard question?.id == id else { return }
        // The user is typing, or the field is being changed.
        guard timer == nil, !isBusy() else {
            arrived = .some(found)
            if timer == nil { schedule(timing.busy) }
            return
        }
        guard case .success(let now) = read(), now.id == field else { return forget() }
        follow(now)
        guard question != nil else { return }
        take(found)
        if timer == nil, isDirty { check(now) }
    }

    private func take(_ found: [ProofreadingFinding]?) {
        arrived = nil
        guard let asked = question else { return }
        question = nil
        task = nil
        guard let found else {
            // Tried again with the next words.
            if asked.isManual { manual = .stopped(.failed(outcome.last ?? .unusableReply)) }
            return
        }
        if answers.count >= Self.maxAnswers { answers = [:] }
        answers[asked.key] = found
        covered = max(covered, asked.end)
        receive(found, in: asked.start..<asked.end, isFromModel: true, isManual: asked.isManual, isFinished: asked.isFinished)
        if asked.isManual { manual = edits.isEmpty ? .clean : nil }
    }

    private func cancelQuestion() {
        task?.cancel()
        task = nil
        question = nil
        arrived = nil
        questions.stopWaiting()
        manualQuestions.stopWaiting()
    }

    /// `found` has its places from the start of `region`.
    private func receive(_ found: [ProofreadingFinding], in region: Range<Int>, isFromModel: Bool, isManual: Bool, isFinished: Bool) {
        let policy = ProofreadingPolicy(mode: mode(), isManual: isManual, record: memory.record, isWord: isWord, isKnownName: isKnownName)
        let before = edits
        // A newer answer about the same text takes the place of the last.
        edits.removeAll { $0.isFromModel == isFromModel && region.contains($0.start) }
        for finding in found {
            let start = region.lowerBound + finding.start, end = start + finding.original.count
            guard end <= text.count, String(text[start..<end]) == finding.original,
                  !edits.contains(where: { $0.start < end && start < $0.end }),
                  // The word may still go on.
                  isFinished || end < text.count || !(text[end - 1].isASCII && text[end - 1].isLetter),
                  isManual || !memory.ignored.contains(ignoredKey(start, finding.original)) && !memory.restored.contains(finding.original) && !leavesAlone(finding.original),
                  var action = policy.action(for: finding, before: String(text[..<start].suffix(8))) else { continue }
            if action == .auto, Self.obstacle(in: text, from: start) != nil { action = .suggest }
            if let known = before.first(where: { $0.start == start && $0.original == finding.original && $0.replacement == finding.replacement && $0.action == action }) {
                edits.append(known)
                continue
            }
            lastID += 1
            edits.append(ProofreadingEdit(id: lastID, start: start, original: finding.original, replacement: finding.replacement, kind: ProofreadingPolicy.kind(of: finding, isWord), action: action, isFromModel: isFromModel))
        }
        edits.sort { $0.start < $1.start }
        let automatic = edits.filter { $0.action == .auto }
        if !automatic.isEmpty, !apply(automatic, isAutomatic: true) { edits.removeAll { $0.action == .auto } }
        guard !isManual, edits.contains(where: { edit in !before.contains { $0.id == edit.id } }) else { return }
        showsInBar = true
        appeared = .now
    }

    // MARK: - Changing the field

    /// A tap in the bar that isn't too early to be meant.
    private var isAimed: Bool { ContinuousClock.now - appeared >= Self.reactionTime }

    func acceptInBar(_ edit: ProofreadingEdit) { if isAimed { accept(edit) } }
    func dismissInBar(_ edit: ProofreadingEdit) { if isAimed { dismiss(edit) } }
    func fixAllInBar() { if isAimed { fixAll() } }
    func undoInBar() { if isAimed { undo() } }

    func accept(_ edit: ProofreadingEdit) {
        whenSettled { [weak self] in
            guard let self, let current = edits.first(where: { $0.id == edit.id }) else { return }
            apply([current], isAutomatic: false)
        }
    }

    func fixAll() {
        whenSettled { [weak self] in
            guard let self else { return }
            apply(fixable, isAutomatic: false)
        }
    }

    /// Not offered again until its text changes.
    func dismiss(_ edit: ProofreadingEdit) {
        guard let current = edits.first(where: { $0.id == edit.id }) else { return }
        memory.ignored.insert(ignoredKey(current.start, current.original))
        memory.record.note(current.kind, kept: false)
        edits.removeAll { $0.id == edit.id }
    }

    func dismissAll() {
        for edit in edits { dismiss(edit) }
    }

    /// What was typed since stays.
    func undo() {
        whenSettled { [weak self] in
            guard let self, let done else { return }
            endDone()
            guard change(done.edits) != nil else { return }
            for edit in done.edits {
                memory.restored.insert(edit.replacement)
                memory.record.takeBack(edit.kind)
            }
        }
    }

    private func whenSettled(_ tap: @escaping () -> Void) {
        if timer == nil { tap() } else { queued.append(tap) }
    }

    @discardableResult
    private func apply(_ wanted: [ProofreadingEdit], isAutomatic: Bool) -> Bool {
        guard !wanted.isEmpty, let inverse = change(wanted) else { return false }
        for edit in wanted { memory.record.note(edit.kind, kept: true) }
        lastID += 1
        let new = Done(edits: inverse, isAutomatic: isAutomatic, id: lastID)
        done = new
        appeared = .now
        doneTimer?.cancel()
        doneTimer = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.done)
            guard !Task.isCancelled, let self, done?.id == new.id else { return }
            done = nil
            // Not undone, so it was right.
            if !isAutomatic { wanted.forEach(learn) }
        }
        return true
    }

    private func endDone() {
        doneTimer?.cancel()
        doneTimer = nil
        done = nil
    }

    /// Puts `wanted` in the field, if that is still exactly what is known of
    /// it. Everything from the first edit up to the cursor is typed anew: the
    /// keyboard can only delete backwards. Returns the edits that undo it.
    private func change(_ wanted: [ProofreadingEdit]) -> [ProofreadingEdit]? {
        let wanted = wanted.sorted { $0.start < $1.start }
        guard let first = wanted.first?.start, case .success(let now) = read(), now.id == field, Array(now.before) == text,
              Self.obstacle(in: text, from: first) == nil,
              wanted.allSatisfy({ $0.end <= text.count && String(text[$0.start..<$0.end]) == $0.original }) else {
            fieldChanged()
            return nil
        }
        var new = Array(text[..<first]), place = first
        var inverse: [ProofreadingEdit] = []
        for edit in wanted {
            new += text[place..<edit.start]
            inverse.append(ProofreadingEdit(id: edit.id, start: new.count, original: edit.replacement, replacement: edit.original, kind: edit.kind, action: edit.action, isFromModel: edit.isFromModel))
            new += edit.replacement
            place = edit.end
        }
        new += text[place...]
        func moved(_ start: Int) -> Int {
            start + wanted.filter { $0.end <= start }.reduce(0) { $0 + $1.replacement.count - $1.original.count }
        }
        if var asked = question {
            // What it is about is another text now.
            if wanted.contains(where: { $0.start < asked.end && asked.start < $0.end }) {
                cancelQuestion()
                covered = min(covered, asked.start)
                isDirty = !asked.isManual
            } else {
                asked.start = moved(asked.start)
                question = asked
            }
        }
        let ids = Set(wanted.map(\.id))
        edits = edits.filter { !ids.contains($0.id) }.map { var edit = $0; edit.start = moved(edit.start); return edit }
        covered = moved(covered)
        for key in memory.ignored {
            // What was turned down stays so when only the text around it changes.
            guard let original = key.split(separator: "\u{0}", omittingEmptySubsequences: false).last.map(Array.init), !original.isEmpty, original.count <= text.count else { continue }
            for start in 0...text.count - original.count where text[start] == original[0] && text[start..<start + original.count].elementsEqual(original) && ignoredKey(start, String(original)) == key {
                guard !wanted.contains(where: { $0.start < start + original.count && start < $0.end }) else { continue }
                memory.ignored.insert(String(new[..<moved(start)].suffix(8)) + "\u{0}" + String(original))
            }
        }
        replace(String(text[first...]), String(new[first...]))
        text = new
        expected = String(new[first...])
        tries = 0
        schedule(timing.settle)
        return inverse
    }

    private func ignoredKey(_ start: Int, _ original: String) -> String {
        String(text[..<start].suffix(8)) + "\u{0}" + original
    }

    // MARK: - By hand

    /// The panel opens: with what was found, or with what could be checked.
    func open() {
        guard edits.isEmpty else {
            manual = nil
            return
        }
        choose(scope)
    }

    /// Shows what would be sent. Sends nothing.
    func choose(_ scope: ProofreadingScope) {
        self.scope = scope
        if manual == .asking { cancelQuestion() }
        switch read() {
        case .failure(let failure): manual = .stopped(failure.problem)
        case .success(let now): manual = Self.part(of: now.before, scope).map { isSensitive($0) ? .stopped(.privateText) : .choosing($0) } ?? .stopped(.nothing)
        }
    }

    private static func part(of before: String, _ scope: ProofreadingScope) -> String? {
        let text = Array(before)
        let start = Sentences.start(in: text, from: scope == .all ? 0 : Sentences.lastStart(in: text), limit: maxLength)
        let part = String(text[start...])
        return part.contains { !$0.isWhitespace } ? part : nil
    }

    /// Only ever for the tap on the button that says it sends.
    func ask() {
        guard case .choosing(let shown) = manual else { return }
        // Read again. If it changed, the new text is shown first.
        choose(scope)
        guard case .choosing(let part) = manual, part == shown, case .success(let now) = read() else { return }
        guard mayAsk() else {
            manual = .stopped(.notAgreed)
            return
        }
        timer?.cancel()
        timer = nil
        expected = ""
        cancelQuestion()
        follow(now)
        isDirty = false
        edits = []
        manual = .asking
        ask(text.count - part.count, Self.key(part), isManual: true, isFinished: true)
    }

    func closePanel() {
        if manual == .asking { cancelQuestion() }
        manual = nil
    }
}
