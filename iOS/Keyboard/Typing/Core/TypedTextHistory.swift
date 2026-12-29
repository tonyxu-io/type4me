import Foundation

/// What the user wrote with this keyboard lately, sentence by sentence and
/// whatever the app: what they are busy with, for the text model to go by,
/// and what they may want to say again.
final class TypedTextHistory {
    struct Entry: Codable, Equatable {
        var text: String
        var count: Int
        var lastUsed: Date
    }

    static let maxEntries = 200
    /// Characters of one text.
    static let maxLength = 60
    static let maxAge: TimeInterval = 30 * 86_400
    /// What goes along with a question.
    static let maxRecent = 5
    static let maxRecentLength = 120
    private static let halfLife: TimeInterval = 2 * 86_400
    /// Shorter ones, like "好的", say nothing about the matter at hand.
    private static let minLength = 4

    private let url: URL
    private let file: PrivateFile<Entry>
    /// Looked up for every use: the user may turn it off while the keyboard
    /// is open, and deleting what is kept may fail.
    private let mayUse: () -> Bool
    private let now: () -> Date

    init(file: URL, mayUse: @escaping () -> Bool = { true }, now: @escaping () -> Date = Date.init) {
        url = file
        self.file = PrivateFile(file)
        self.mayUse = mayUse
        self.now = now
    }

    /// To ask for before typing begins. Text typed before this is cleared isn't
    /// saved after. nil when that couldn't be told apart.
    func startGeneration() -> Data? { FileLock.startGeneration(of: url) }

    /// The one that holds now. nil when there is none, or it can't be read.
    var generation: Data? { (try? FileLock.generation(of: url)) ?? nil }

    /// `generation` is from before the typing began. Never waits, as the user is
    /// typing: what can't be saved right now is dropped.
    func record(_ text: String, since generation: Data) {
        let sentences = Self.sentences(in: text)
        guard !sentences.isEmpty else { return }
        // Clearing takes the lock too, so it can't get in between asking and
        // saving.
        try? FileLock.holding(url, patience: 0) {
            guard try FileLock.generation(of: url) == generation else { return }
            file.update { entries in
                for sentence in sentences {
                    let count = entries.first { $0.text == sentence }?.count ?? 0
                    entries.removeAll { $0.text == sentence }
                    entries.append(Entry(text: sentence, count: count + 1, lastUsed: now()))
                }
                // Oldest first, so the oldest go.
                entries = Array(entries.filter(isFresh).suffix(Self.maxEntries))
            }
        }
    }

    private static func sentences(in text: String) -> [String] {
        text.split { $0.isNewline || "。！？!?".contains($0) }
            .map { String($0.trimmingCharacters(in: .whitespaces).suffix(maxLength)) }
            .filter(isWorthKeeping)
    }

    /// What the user made of `old` in the history, or nil where it was deleted
    /// there. Nothing that wasn't kept is added.
    @discardableResult
    func replace(_ old: String, with new: String?) -> Bool {
        let (before, after) = (Self.sentences(in: old), Self.sentences(in: new ?? ""))
        let removed = before.filter { !after.contains($0) }
        file.refresh()
        let gone = file.entries.filter { removed.contains($0.text) }
        guard let newest = gone.max(by: { $0.lastUsed < $1.lastUsed }) else { return true }
        return file.update { entries in
            entries.removeAll { removed.contains($0.text) }
            for text in after where !entries.contains(where: { $0.text == text }) {
                entries.append(Entry(text: text, count: 1, lastUsed: newest.lastUsed))
            }
            entries.sort { $0.lastUsed < $1.lastUsed }
        }
    }

    /// What to offer after `before`: the rest of a sentence that began the
    /// same way or, where a new one begins, those written more than once.
    func offers(before: String) -> [PhraseHistory.Match] {
        let start = String(before.reversed().prefix { !$0.isNewline && !"。！？!?".contains($0) }.reversed())
            .trimmingCharacters(in: .whitespaces)
        let entries = ranked(before: before)
        guard start.isEmpty else {
            return entries.compactMap { PhraseHistory.completion(of: start, by: $0.text, uses: $0.count) }
        }
        return entries.filter { $0.count >= PhraseHistory.minUses && $0.text.count <= PhraseHistory.maxLength }
            .map { PhraseHistory.Match(phrase: $0.text, uses: $0.count, isSentence: true, isHabit: $0.count >= PhraseHistory.habitUses) }
    }

    /// Recent ones first, without what `before` still shows. Everything that
    /// is offered or sent comes from here.
    private func ranked(before: String) -> [Entry] {
        guard mayUse() else {
            file.forget()
            return []
        }
        file.refresh()
        return file.entries.filter { isFresh($0) && !before.contains($0.text) }
            .map { ($0, Fading.weight(min($0.count, 3), lastUsed: $0.lastUsed, now: now(), halfLife: Self.halfLife)) }
            .sorted { ($0.1, $0.0.lastUsed, $1.0.text) > ($1.1, $1.0.lastUsed, $0.0.text) }
            .map(\.0)
    }

    func recent(before: String) -> [String] {
        var room = Self.maxRecentLength
        var texts: [String] = []
        for entry in ranked(before: before) where texts.count < Self.maxRecent && entry.text.count <= room {
            texts.append(entry.text)
            room -= entry.text.count
        }
        return texts
    }

    static func isWorthKeeping(_ text: String) -> Bool { isProse(text) && !hasDetails(text) }

    static func isProse(_ text: String) -> Bool {
        text.count >= minLength && text.unicodeScalars.filter(\.properties.isIdeographic).count >= 2
    }

    /// Long numbers, addresses and links may be anyone's.
    static func hasDetails(_ text: String) -> Bool {
        text.range(of: #"\d[\d -]{2,}\d|[@＠]|://|www\."#, options: .regularExpression) != nil
    }

    static func isFresh(_ entry: Entry, now: Date) -> Bool {
        now.timeIntervalSince(entry.lastUsed) < maxAge
    }

    private func isFresh(_ entry: Entry) -> Bool { Self.isFresh(entry, now: now()) }
}
