import Foundation

/// A screenshot of a chat, ready to go to the text model. Kept in memory only.
struct ReplyScreenshot: Equatable, Sendable {
    /// Base64 makes it a third larger, and the relay takes 1 MiB in all.
    static let maxBytes = 600_000

    let jpeg: Data
    /// What this phone reads in it, for a model that can't view images.
    let text: String

    init(jpeg: Data, text: String) {
        self.jpeg = jpeg
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// How a screenshot is read here and shown to the text model.
struct ScreenshotSteps {
    typealias View = @Sendable (_ system: String, _ user: String, _ jpeg: Data) async throws -> String

    /// On this phone: makes the picture small enough and reads its text. nil
    /// for one that can't be opened.
    let prepare: (Data) async -> ReplyScreenshot?
    let isSensitive: (String) -> Bool
    let view: View
}
