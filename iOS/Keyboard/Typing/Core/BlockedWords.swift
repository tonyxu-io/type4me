import Foundation

/// Words the user never wants offered again, whatever letters they come from.
/// Typing them another way still works: only the whole candidate is left out.
final class BlockedWords {
    struct Entry: Codable, Equatable {
        /// Exactly as offered: blocking Github leaves GitHub alone.
        var phrase: String
        var blockedAt: Date
    }

    static let maxEntries = 500
    static let maxLength = 40

    private let file: PrivateFile<Entry>
    private let now: () -> Date

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = PrivateFile(file)
        self.now = now
    }

    /// The last one blocked comes first.
    var entries: [Entry] {
        file.refresh()
        return file.entries.sorted { ($0.blockedAt, $1.phrase) > ($1.blockedAt, $0.phrase) }
    }

    var phrases: Set<String> {
        file.refresh()
        return Set(file.entries.map(\.phrase))
    }

    static func canBlock(_ phrase: String) -> Bool {
        (1...maxLength).contains(phrase.count) && phrase.contains(where: \.isLetter) && !phrase.contains(where: \.isNewline)
    }

    /// False when it couldn't be kept, also when the list is full: one the
    /// user blocked before mustn't come back for it.
    func block(_ phrase: String) -> Bool {
        guard Self.canBlock(phrase) else { return false }
        var isBlocked = false
        let isSaved = file.update { entries in
            isBlocked = entries.contains { $0.phrase == phrase }
            guard !isBlocked, entries.count < Self.maxEntries else { return }
            entries.append(Entry(phrase: phrase, blockedAt: now()))
            isBlocked = true
        }
        return isSaved && isBlocked
    }

    @discardableResult
    func unblock(_ phrases: [String]) -> Bool {
        file.update { entries in entries.removeAll { phrases.contains($0.phrase) } }
    }
}
