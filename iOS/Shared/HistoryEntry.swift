import Foundation

struct HistoryEntry: Codable, Identifiable, Equatable {
    /// How many dictations the history keeps.
    static let maxKept = 300

    var id = UUID()
    var date = Date()
    var mode: DictationMode
    var rawText: String
    var finalText: String
    /// Inserted into the text field, copied by the user, or not inserted
    /// (`failed`) because the field changed or the keyboard closed.
    var delivered: Delivery
    var note: String?
    /// What the user made of it in the history.
    var fixedText: String?

    var text: String { fixedText ?? finalText }

    enum Delivery: String, Codable {
        case inserted
        case copied
        case failed
    }
}
