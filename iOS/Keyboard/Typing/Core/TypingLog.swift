import Foundation

/// Some text the keys put in, and the letters behind it.
struct TypedPiece: Codable, Equatable {
    var text: String
    /// The letters of each character. Empty where that isn't known.
    var syllables: [String] = []
    /// What was typed for an English word that went in as another.
    var typed: String?

    fileprivate var isPlain: Bool { syllables.isEmpty && typed == nil }

    init(text: String, syllables: [String] = [], typed: String? = nil) {
        self.text = text
        self.syllables = syllables
        self.typed = typed
    }
}

extension Array where Element == TypedPiece {
    var text: String { map(\.text).joined() }

    mutating func add(_ piece: TypedPiece) {
        guard !piece.text.isEmpty else { return }
        if piece.isPlain, last?.isPlain == true { self[count - 1].text += piece.text } else { append(piece) }
    }

    mutating func removeLastCharacter() {
        guard var piece = popLast() else { return }
        let removed = piece.text.removeLast()
        _ = piece.syllables.popLast()
        // What is left of the word isn't what those letters became.
        if removed.isLetter { piece.typed = nil }
        if !piece.text.isEmpty { append(piece) }
    }
}

/// What was typed with this keyboard, as the app's history shows it. No service
/// gets it, unlike `TypedTextHistory`; iCloud Sync takes it along sealed.
final class TypingLog {
    struct Entry: Codable, Equatable, Identifiable {
        var id = UUID()
        var date: Date
        var pieces: [TypedPiece]
        /// What the user made of it in the history.
        var fixed: String?
        /// What the keyboard learned from that, to take it back when it is
        /// fixed again.
        var learned: [TypingFix.Lesson] = []
        /// The day it counts for, whatever the time zone is later. nil in
        /// entries from before there were totals, until the next save.
        var day: String?

        var original: String { pieces.text }
        var text: String { fixed ?? original }
        var characters: Int { original.count }
    }

    /// The file is a list of both. Before there were totals it held only
    /// entries.
    private enum Line: Codable {
        case entry(Entry), day(TypingDay)

        init(from decoder: Decoder) throws {
            if let entry = try? Entry(from: decoder) { self = .entry(entry) } else { self = .day(try TypingDay(from: decoder)) }
        }

        func encode(to encoder: Encoder) throws {
            switch self {
            case .entry(let entry): try entry.encode(to: encoder)
            case .day(let day): try day.encode(to: encoder)
            }
        }
    }

    /// The counts are in the same file as the text, so that one save takes an
    /// entry's text away and adds its count, or does neither.
    private struct Contents {
        var entries: [Entry] = []
        /// The counts of what is no longer in `entries`.
        var days: [TypingDay] = []

        init(_ lines: [Line] = []) {
            for line in lines {
                switch line {
                case .entry(let entry): entries.append(entry)
                case .day(let day): days.append(day)
                }
            }
        }

        var lines: [Line] { entries.map(Line.entry) + days.map(Line.day) }

        /// Of entries that have their `day`.
        mutating func leaveCounts(where isLeaving: (Entry) -> Bool) {
            for entry in entries where isLeaving(entry) { days.add(entry.characters, on: entry.day ?? "") }
            entries.removeAll(where: isLeaving)
        }
    }

    /// All that is kept, whatever the number of keyboards: text is only ever in
    /// the file.
    static let maxEntries = 300
    static let maxAge: TimeInterval = 30 * 86_400
    /// A single character says nothing worth looking up.
    static let minLength = 2
    /// How often saving counts is tried again, about 5 seconds in all.
    static let maxTries = 20

    private let url: URL
    private let file: PrivateFile<Line>
    private let earlierTotals: EarlierTotals?
    private let zone: () -> TimeZone
    private let now: () -> Date
    private let mayKeep: () -> Bool
    private let later: (@escaping () -> Void) -> Void
    /// The counts of what couldn't be saved, by the `generation` it was typed
    /// in. Its text is gone.
    private var unsaved: [Data: [TypingDay]] = [:]
    private var isTrying = false

    /// `mayKeep` is asked again right before typed text is saved. `later` runs
    /// the next try.
    init(file: URL, earlierTotals: URL? = nil, zone: @escaping () -> TimeZone = { .current }, now: @escaping () -> Date = Date.init,
         mayKeep: @escaping () -> Bool = { true },
         later: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: DispatchWorkItem(block: $0)) }) {
        url = file
        self.file = PrivateFile(file)
        self.earlierTotals = earlierTotals.map { EarlierTotals(file: $0) }
        self.zone = zone
        self.now = now
        self.mayKeep = mayKeep
        self.later = later
    }

    @MainActor private static var ofKeyboard: TypingLog?

    /// The same one for every recorder in this process, as counts that couldn't
    /// be saved yet are only in memory.
    @MainActor static func ofKeyboard(file: URL, earlierTotals: URL?, mayKeep: @escaping () -> Bool) -> TypingLog {
        if let log = ofKeyboard, log.url == file { return log }
        let log = TypingLog(file: file, earlierTotals: earlierTotals, mayKeep: mayKeep)
        ofKeyboard = log
        return log
    }

    /// Newest first.
    var entries: [Entry] { kept(of: contents.entries).sorted { $0.date > $1.date } }

    /// Everything typed so far by day, also what is no longer in `entries`.
    var days: [TypingDay] {
        let contents = contents
        var days = contents.days
        for entry in contents.entries { days.add(entry.characters, on: day(of: entry)) }
        return days
    }

    /// To ask for before typing begins. Text typed before the log is cleared
    /// isn't saved after. nil when that couldn't be told apart.
    func startGeneration() -> Data? { FileLock.startGeneration(of: url) }

    /// Never waits, as the user is typing. When it can't be saved right now, its
    /// text is dropped and only its count is tried again: text waiting in
    /// several keyboards would add up to more than `maxEntries`. `generation`
    /// is from before the typing began.
    func record(_ pieces: [TypedPiece], since generation: Data) {
        guard pieces.text.trimmingCharacters(in: .whitespacesAndNewlines).count >= Self.minLength else { return }
        var entry = Entry(date: now(), pieces: pieces)
        entry.day = day(of: entry)
        guard !saveTyped(entry, since: generation) else { return }
        unsaved[generation, default: []].add(entry.characters, on: day(of: entry))
        if !isTrying { tryAgain(Self.maxTries) }
    }

    /// Deletes the text that is too old or too much, which otherwise waits for
    /// the next change. Left for later while the other one is writing.
    func tidy() {
        alone(patience: 0) {
            let contents = Contents(file.entries)
            return kept(of: contents.entries).count == contents.entries.count || save()
        }
    }

    /// Takes it out of the totals too. False when it couldn't be deleted.
    func remove(_ id: UUID) -> Bool {
        alone {
            guard Contents(file.entries).entries.contains(where: { $0.id == id }) else { return true }
            return save { $0.entries.removeAll { $0.id == id } }
        }
    }

    /// Changes what the entry says and teaches `corrections` what `lessons`
    /// holds, instead of what an earlier fix of it did. nil for `corrections`
    /// teaches nothing new. False when it couldn't be saved, or the entry has
    /// expired.
    func fix(_ id: UUID, to text: String, lessons: [TypingFix.Lesson], corrections: CorrectionHistory?, teaches: Bool) -> Bool {
        var learned: [TypingFix.Lesson] = []
        var new: [TypingFix.Lesson] = []
        let isSaved = alone {
            guard let entry = Contents(file.entries).entries.first(where: { $0.id == id }) else { return false }
            learned = entry.learned
            new = teaches ? lessons : lessons.filter(learned.contains)
            return save { contents in
                guard let index = contents.entries.firstIndex(where: { $0.id == id }) else { return }
                contents.entries[index].fixed = text == entry.original ? nil : text
                contents.entries[index].learned = corrections == nil ? [] : new
            } && Contents(file.entries).entries.contains { $0.id == id }
        }
        guard isSaved, let corrections else { return isSaved }
        for lesson in learned where !new.contains(lesson) { lesson.takeBack(from: corrections) }
        for lesson in new where !learned.contains(lesson) { lesson.teach(corrections) }
        return true
    }

    // MARK: - Syncing

    /// What is kept, oldest first. nil when there is no log or it is damaged.
    /// Throws while it can't be read.
    func synced() throws -> [Entry]? {
        guard let lines = try PrivateFile<Line>.readIfThere(url) else { return nil }
        return kept(of: Contents(lines).entries).map { entry in
            var entry = entry
            entry.day = day(of: entry)
            return entry
        }
    }

    /// Turns `old` into `new`, what the user's iPhones agree on. What was typed
    /// meanwhile stays. Entries that make room are still counted, deleted ones
    /// aren't. With `forgetsDays`, the counts of what had left go too.
    func replace(_ old: [Entry], with new: [Entry], forgetsDays: Bool) throws {
        let (staying, known) = (Set(new.map(\.id)), Set(old.map(\.id)))
        let isSaved = alone {
            save { contents in
                if forgetsDays { contents.days = [] }
                let oldest = new.count >= Self.maxEntries ? new.first?.date : nil
                contents.leaveCounts { entry in known.contains(entry.id) && !staying.contains(entry.id) && oldest.map { entry.date <= $0 } ?? false }
                contents.entries.removeAll { known.contains($0.id) && !staying.contains($0.id) }
                for entry in new {
                    if let index = contents.entries.firstIndex(where: { $0.id == entry.id }) { contents.entries[index] = entry } else { contents.entries.append(entry) }
                }
            }
        }
        guard isSaved else { throw FileLock.Busy() }
    }

    // MARK: - Reading

    /// Doesn't take the lock: each save replaces the whole file, so this is what
    /// was there before it or after it.
    private var contents: Contents {
        let earlier = (try? earlierTotals?.read()) ?? nil
        file.refresh()
        defer { file.forget() }
        var contents = Contents(file.entries)
        if let earlier { take(earlier, into: &contents) }
        return contents
    }

    // MARK: - Changing

    /// The app deletes and fixes while the keyboard may be adding. False when
    /// the other one didn't finish in time, or it couldn't be saved.
    @discardableResult
    private func alone(patience: TimeInterval = 0.5, _ change: () -> Bool) -> Bool {
        // Text of development builds, beyond the limits of the file. One that
        // can't be deleted doesn't stop the change: it is tried again with the
        // next, and clearing reports it.
        try? SharedContainer.deleteWaitingText(of: url)
        return (try? FileLock.holding(url, patience: patience) {
            // Kept for the life of the process, this would hold on to text
            // that has since been deleted.
            defer { file.forget() }
            guard takeEarlierTotals() else { return false }
            file.refresh()
            return file.isReadable && change()
        }) ?? false
    }

    /// With the counts that wait. What was typed before the log was cleared, or
    /// before that was tried, is dropped. Deleting takes the lock too, so it
    /// can't get in between asking and saving.
    private func saveTyped(_ entry: Entry? = nil, since typedIn: Data? = nil) -> Bool {
        guard entry != nil || !unsaved.isEmpty else { return true }
        let isDone = alone(patience: 0) {
            guard mayKeep() else { return true }
            let current: Data?
            do { current = try FileLock.generation(of: url) } catch { return false }
            guard let generation = current else { return true }
            let new = typedIn == generation ? entry : nil
            let counts = unsaved[generation] ?? []
            guard new != nil || !counts.isEmpty else { return true }
            return save {
                if let new { $0.entries.append(new) }
                for day in counts { $0.days.add(day.characters, on: day.day, entries: day.entries) }
            }
        }
        if isDone { unsaved = [:] }
        return isDone
    }

    private func tryAgain(_ triesLeft: Int) {
        isTrying = triesLeft > 0
        // After the last one the counts go in with the next entry.
        guard isTrying else { return }
        later { [self] in
            if saveTyped() { isTrying = false } else { tryAgain(triesLeft - 1) }
        }
    }

    private func save(_ change: (inout Contents) -> Void = { _ in }) -> Bool {
        file.update { lines in
            var contents = Contents(lines)
            // Before the change too: deleting one must not make room for one
            // that was already out of sight.
            settle(&contents)
            change(&contents)
            settle(&contents)
            lines = contents.lines
        }
    }

    /// Leaves only the count of what may no longer be kept.
    private func settle(_ contents: inout Contents) {
        for index in contents.entries.indices where contents.entries[index].day == nil {
            contents.entries[index].day = day(of: contents.entries[index])
        }
        let staying = Set(kept(of: contents.entries).map(\.id))
        contents.leaveCounts { !staying.contains($0.id) }
    }

    /// What stays, oldest first.
    private func kept(of entries: [Entry]) -> [Entry] {
        entries.filter(isFresh).sorted { $0.date < $1.date }.suffix(Self.maxEntries)
    }

    private func isFresh(_ entry: Entry) -> Bool { now().timeIntervalSince(entry.date) < Self.maxAge }

    /// As it was when typed; the time zone may have changed since.
    private func day(of entry: Entry) -> String { entry.day ?? TypingDay.name(of: entry.date, in: zone()) }

    // MARK: - Earlier totals

    private func takeEarlierTotals() -> Bool {
        guard let earlierTotals else { return true }
        file.refresh()
        guard file.isReadable, let earlier = try? earlierTotals.read() else { return !earlierTotals.exists }
        var contents = Contents(file.entries)
        if take(earlier, into: &contents) {
            guard file.update({ $0 = contents.lines }) else { return false }
        }
        return earlierTotals.delete()
    }

    /// Nothing else is counted by day before these are, so once something is,
    /// they have been taken.
    @discardableResult
    private func take(_ earlier: EarlierTotals.Contents, into contents: inout Contents) -> Bool {
        guard contents.days.isEmpty else { return false }
        contents.days = earlier.days(without: contents.entries.map { ($0.id, day(of: $0), $0.characters) })
        return !contents.days.isEmpty
    }
}
