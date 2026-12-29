import Foundation

/// One thing the keyboard learned, with what it knew before, so that it can be
/// taken back.
enum LearnedChange: Equatable {
    case pick(PickHistory.Entry, before: PickHistory.Entry?)
    case correction(CorrectionHistory.Entry, before: CorrectionHistory.Entry?)

    var phrase: String {
        switch self {
        case let .pick(entry, _): return entry.phrase
        case let .correction(entry, _): return entry.right
        }
    }

    var isCorrection: Bool {
        if case .correction = self { return true }
        return false
    }

    /// Coming first anyway, a pick changes little; nobody needs to undo it.
    var isDeliberate: Bool {
        if case let .pick(entry, before) = self { return entry.isDeliberate && (before == nil || entry.count > 1) }
        return true
    }
}

/// What the user can do about a word on the bar.
enum LearningAction: Hashable {
    /// Takes back the last time `phrase` was learned, leaving earlier ones.
    case undo(phrase: String)
    /// Deletes every record of the word, and ends recommending it by default.
    case forget
    case block
}

/// Takes the place of the candidates while the user decides about one.
struct LearningPrompt: Equatable {
    enum Step: Equatable {
        case choosing([LearningAction])
        case done(LearningAction)
        /// The records can't be written right now.
        case failed
    }

    var phrase: String
    var step: Step
}

/// The user's say over what the keyboard learned and offers. Works on the same
/// files as the learning itself, and tells whether they were really changed.
final class LearningControl {
    /// What `forget` removed, to put it back.
    struct Records: Equatable {
        var picks: [PickHistory.Entry] = []
        var corrections: [CorrectionHistory.Entry] = []
        var phrases: [PhraseHistory.Entry] = []

        var isEmpty: Bool { self == Self() }
    }

    let blocked: BlockedWords
    /// nil where that isn't learned.
    let picks: PickHistory?
    let corrections: CorrectionHistory?
    let phrases: PhraseHistory?

    /// `isForgotten` if it wasn't already.
    private var lastRemoved: (phrase: String, records: Records, isForgotten: Bool)?
    /// What was learned at one key belongs together: a correction, the part of
    /// it that was wrong and the pick it was made with.
    private var learned: [[LearnedChange]] = []
    private var isNewRound = true
    private static let maxLearned = 20

    init(blocked: BlockedWords, picks: PickHistory? = nil, corrections: CorrectionHistory? = nil, phrases: PhraseHistory? = nil) {
        self.blocked = blocked
        self.picks = picks
        self.corrections = corrections
        self.phrases = phrases
        picks?.onLearn = { [weak self] in self?.note($0) }
        corrections?.onLearn = { [weak self] in self?.note($0) }
    }

    // MARK: - What was learned

    /// What follows was learned at another key.
    func beginRound() { isNewRound = true }

    private func note(_ change: LearnedChange) {
        if let last = learned.last, !isNewRound || change.isCorrection && last.contains(where: { $0.phrase == change.phrase }) && !last.contains(where: \.isCorrection) {
            learned[learned.count - 1].append(change)
        } else {
            learned.append([change])
            if learned.count > Self.maxLearned { learned.removeFirst() }
        }
        isNewRound = false
    }

    private func records(of phrase: String) -> Records {
        Records(
            picks: picks?.entries(for: phrase) ?? [],
            corrections: corrections?.entries.filter { $0.right == phrase } ?? [],
            phrases: phrases?.entries(for: phrase) ?? []
        )
    }

    /// `phrase` itself if it was learned lately, else what was learned last.
    private func undoable(for phrase: String) -> Int? {
        learned.lastIndex { $0.contains { $0.phrase == phrase } }
            ?? learned.lastIndex { $0.contains(where: \.isDeliberate) }
    }

    // MARK: - What can be done

    /// Best first. `isText` is false for the letters as typed, which always
    /// have to be there.
    func actions(for phrase: String, isText: Bool = true) -> [LearningAction] {
        var actions: [LearningAction] = []
        let records = isText ? records(of: phrase) : Records()
        if let index = undoable(for: phrase), let name = name(of: learned[index], for: phrase) {
            // Where it was learned only then, deleting it says the same.
            let uses = records.picks.reduce(0) { $0 + $1.count } + records.corrections.reduce(0) { $0 + $1.count }
            if name != phrase || !records.phrases.isEmpty || uses > learned[index].filter({ $0.phrase == phrase }).count { actions.append(.undo(phrase: name)) }
        }
        if !records.isEmpty { actions.append(.forget) }
        if isText, BlockedWords.canBlock(phrase) { actions.append(.block) }
        return actions
    }

    private func name(of changes: [LearnedChange], for phrase: String) -> String? {
        if changes.contains(where: { $0.phrase == phrase }) { return phrase }
        return (changes.first(where: \.isCorrection) ?? changes.first)?.phrase
    }

    /// False when the records couldn't be changed; then nothing was.
    func perform(_ action: LearningAction, on phrase: String) -> Bool {
        switch action {
        case let .undo(name):
            guard let index = learned.lastIndex(where: { $0.contains { $0.phrase == name } }) else { return false }
            for change in learned[index].reversed() {
                let isDone: Bool
                switch change {
                case let .pick(entry, before): isDone = picks?.undo(entry, before: before) ?? true
                case let .correction(entry, before): isDone = corrections?.undo(entry, before: before) ?? true
                }
                guard isDone else { return false }
                learned[index].removeLast()
            }
            learned.remove(at: index)
            lastRemoved = nil
            return true
        case .forget:
            let isNew = phrases?.forgotten.contains(phrase) == false
            guard phrases?.forget(phrase) ?? true else { return false }
            return remove(phrase, isForgotten: isNew)
        case .block:
            guard blocked.block(phrase) else { return false }
            // Hidden already, so what stays behind does no harm.
            _ = remove(phrase)
            return true
        }
    }

    private func remove(_ phrase: String, isForgotten: Bool = false) -> Bool {
        let records = records(of: phrase)
        let isDone = [
            records.picks.isEmpty || picks?.remove(records.picks) == true,
            records.corrections.isEmpty || corrections?.remove(records.corrections) == true,
            records.phrases.isEmpty || phrases?.remove(records.phrases) == true,
        ].allSatisfy { $0 }
        lastRemoved = (phrase, records, isForgotten)
        for index in learned.indices { learned[index].removeAll { $0.phrase == phrase } }
        learned.removeAll(where: \.isEmpty)
        return isDone
    }

    /// Takes back `perform`, except for `undo`: that is learned again simply
    /// by typing it.
    func revert(_ action: LearningAction, on phrase: String) -> Bool {
        if action == .block, !blocked.unblock([phrase]) { return false }
        guard let (name, records, isForgotten) = lastRemoved, name == phrase else { return action == .block }
        let isDone = [
            records.picks.isEmpty || picks?.restore(records.picks) == true,
            records.corrections.isEmpty || corrections?.restore(records.corrections) == true,
            records.phrases.isEmpty || phrases?.restore(records.phrases) == true,
            !isForgotten || phrases?.unforget([phrase]) == true,
        ].allSatisfy { $0 }
        if isDone { lastRemoved = nil }
        return isDone
    }
}

extension LearningAction {
    /// What was unlearned is learned again simply by typing it.
    var canRevert: Bool {
        if case .undo = self { return false }
        return true
    }
}
