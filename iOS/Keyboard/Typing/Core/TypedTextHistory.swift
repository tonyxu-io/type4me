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

    private let file: PrivateFile<Entry>
    private let now: () -> Date

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = PrivateFile(file)
        self.now = now
    }

    func record(_ text: String) {
        let sentences = text.split { $0.isNewline || "。！？!?".contains($0) }
            .map { String($0.trimmingCharacters(in: .whitespaces).suffix(Self.maxLength)) }
            .filter(Self.isWorthKeeping)
        guard !sentences.isEmpty else { return }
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

    /// Recent ones first, without what `before` still shows.
    private func ranked(before: String) -> [Entry] {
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

/// Follows what the keys put into the field, and keeps it once the user moves
/// on. Until then deleting takes it back.
@MainActor
final class TypedTextRecorder {
    private static let maxPending = 1_000

    private let history: TypedTextHistory
    /// Whether what is typed in this field may be kept.
    private let mayKeep: () -> Bool
    private let isSensitive: (String) -> Bool
    private var pending = ""

    init(history: TypedTextHistory, mayKeep: @escaping () -> Bool, isSensitive: @escaping (String) -> Bool) {
        self.history = history
        self.mayKeep = mayKeep
        self.isSensitive = isSensitive
    }

    func inserted(_ text: String, after before: String) {
        if !follows(before) { finish() }
        guard mayKeep() else {
            pending = ""
            return
        }
        pending += text
        if pending.count >= Self.maxPending { finish() }
    }

    func deleted() { _ = pending.popLast() }

    func finish() {
        guard !pending.isEmpty else { return }
        let text = pending
        pending = ""
        if !isSensitive(text) { history.record(text) }
    }

    /// The cursor is where the last key left it. The field may show only the
    /// end of what it holds.
    private func follows(_ before: String) -> Bool {
        pending.isEmpty || before.hasSuffix(pending) || (!before.isEmpty && pending.hasSuffix(before))
    }
}
