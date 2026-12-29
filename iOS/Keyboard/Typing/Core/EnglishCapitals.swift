import Foundation

/// Words that are always written with a capital. Left out are those that are
/// also written without: may, march, polish, turkey.
enum EnglishCapitals {
    static let words = """
    I
    Monday Tuesday Wednesday Thursday Friday Saturday Sunday
    Mondays Tuesdays Wednesdays Thursdays Fridays Saturdays Sundays
    January February April June July August September October November December
    English Chinese Japanese Korean French German Spanish Italian Portuguese Russian Arabic
    American British Canadian Australian European Asian African Indian Mexican
    America China Japan Korea France Germany Spain Italy Britain Canada Australia India Mexico Europe Asia Africa
    Christmas Halloween Thanksgiving
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private static let table = Dictionary(uniqueKeysWithValues: words.map { ($0.lowercased(), $0) })

    /// nil where the letters are fine as they are, or have capitals already.
    static func text(for letters: String) -> String? { table[letters] }

    /// i think, once it is known to be two words.
    static func applied(to text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { table[String($0)] ?? String($0) }.joined(separator: " ")
    }

    static func canBegin(with letters: String) -> Bool { table.keys.contains { $0.hasPrefix(letters) } }

    /// The i of i.e., which comes in brackets or after a comma.
    static func isAbbreviation(_ letters: String, then mark: String, after before: String) -> Bool {
        letters == "i" && mark == "." && before.last { $0 != " " }.map { "(（,，".contains($0) } == true
    }
}
