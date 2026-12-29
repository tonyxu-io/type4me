import Foundation

/// The words while they are being recognized. A streaming service keeps
/// rewriting the last few; what it left alone in its latest update has
/// settled. Goes by the text alone, as not every service says which part is
/// final.
struct LiveTranscript: Equatable {
    private(set) var text = ""
    /// How many characters from the start have settled.
    private(set) var settledCount = 0

    var settled: String { String(text.prefix(settledCount)) }
    var changing: String { String(text.dropFirst(settledCount)) }

    /// The app reports the text again with every sound level, so the same
    /// text is no update.
    mutating func update(_ latest: String) {
        guard latest != text else { return }
        var common = zip(text, latest).prefix { $0 == $1 }.count
        // A word that is still growing hasn't settled.
        let characters = Array(latest)
        while common > 0, common < characters.count,
              Self.isLatin(characters[common - 1]), Self.isLatin(characters[common]) {
            common -= 1
        }
        text = latest
        settledCount = common
    }

    private static func isLatin(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "'")
    }
}
