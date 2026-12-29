import Type4MeIntelliSenseCore
import UIKit

/// What was typed with the keyboard, for the history on Home. The keyboard
/// writes it, so it is read again whenever the app comes to the front.
@MainActor
final class TypingHistoryStore: ObservableObject {
    static let shared = TypingHistoryStore()

    @Published private(set) var entries: [TypingLog.Entry] = []
    /// How much was typed by day, also what is no longer in `entries`.
    @Published private(set) var days: [TypingDay] = []

    private let log = SharedContainer.typingLogFile.map { TypingLog(file: $0, earlierTotals: SharedContainer.typingTotalsFile) }

    private init() { reload() }

    func reload() {
        log?.tidy()
        if let traces = SharedContainer.typingTracesFile { TypingTraces.tidy(traces, mayKeep: SharedSettings.keepsTrace) }
        let new = log?.entries ?? []
        if new != entries { entries = new }
        let newDays = log?.days ?? []
        if newDays != days { days = newDays }
    }

    /// What the keyboard would learn from `text` in place of the entry.
    func lessons(for entry: TypingLog.Entry, fixedAs text: String) -> [TypingFix.Lesson] {
        let blocked = SharedContainer.blockedWordsFile.map { BlockedWords(file: $0).phrases } ?? []
        return TypingFix.lessons(from: entry.pieces, to: text, isWord: Self.isWord).filter {
            !blocked.contains($0.right) && !IntelliSenseSensitiveTextScanner.containsSensitiveContent($0.right)
        }
    }

    /// False when it couldn't be saved.
    func fix(_ entry: TypingLog.Entry, to text: String) -> Bool {
        guard let log else { return false }
        let isSaved = log.fix(
            entry.id, to: text, lessons: lessons(for: entry, fixedAs: text),
            corrections: SharedContainer.correctionsFile.map { CorrectionHistory(file: $0) },
            teaches: SharedSettings.keyboardLearnsCorrections
        )
        reload()
        // The text model shouldn't go by the mistake either.
        if isSaved {
            let isSensitive = IntelliSenseSensitiveTextScanner.containsSensitiveContent(text)
            sentences?.replace(entry.text, with: isSensitive ? nil : text)
        }
        return isSaved
    }

    /// False when it couldn't be deleted.
    func delete(_ entry: TypingLog.Entry) -> Bool {
        guard let log, sentences?.replace(entry.text, with: nil) ?? true, log.remove(entry.id) else { return false }
        reload()
        return true
    }

    /// The reports on typing go along, as they have the same text.
    func clear() throws {
        defer { reload() }
        try SharedContainer.clearTypedRecords()
    }

    static func isWord(_ word: String) -> Bool {
        let range = NSRange(word.startIndex..., in: word)
        return UITextChecker().rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: "en_US").location == NSNotFound
    }

    private var sentences: TypedTextHistory? { SharedContainer.typedTextFile.map { TypedTextHistory(file: $0) } }
}
