import Foundation

/// Words that are ready but went nowhere, because the field they were said for
/// is gone or not known. They wait for the user to look at them: nothing puts
/// them in another field or on the clipboard by itself.
struct UndeliveredText: Identifiable, Equatable {
    enum Reason: Equatable { case fieldChanged, fieldNotReady, keyboardClosed, selectionMoved }

    /// Whose record of the words has to hear what became of them.
    enum Record: Equatable {
        /// A run of the app's.
        case app(UUID)
        /// The keyboard's own run, by its history entry.
        case history(UUID)
    }

    let id: UUID
    let text: String
    /// What was said, when `text` is something else.
    var spoken: String?
    let reason: Reason
    var record: Record?
    var date = Date()
}

/// Kept in memory only, and not for long: they may be private.
struct UndeliveredTexts: Equatable {
    static let limit = 5
    static let lifetime: TimeInterval = 1800

    /// Newest first.
    private(set) var waiting: [UndeliveredText] = []
    /// The app may report the same run more than once.
    private var settled: [UUID] = []

    var latest: UndeliveredText? { waiting.first }

    /// False for one that already waits or was already dealt with.
    @discardableResult
    mutating func add(_ item: UndeliveredText) -> Bool {
        guard !item.text.isEmpty, !settled.contains(item.id), !waiting.contains(where: { $0.id == item.id }) else { return false }
        waiting.insert(item, at: 0)
        waiting = Array(waiting.prefix(Self.limit))
        return true
    }

    /// Only the first to ask gets it, so nothing goes in twice.
    mutating func take(_ id: UUID) -> UndeliveredText? {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return nil }
        settled = Array((settled + [id]).suffix(20))
        return waiting.remove(at: index)
    }

    mutating func dropExpired(at date: Date = Date()) {
        waiting.removeAll { date.timeIntervalSince($0.date) >= Self.lifetime }
    }
}
