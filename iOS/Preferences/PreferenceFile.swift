import Foundation

/// The file itself: JSON that says what it is and which version, described in
/// iOS/README.md. Its own types, so that the keyboard's files can change
/// without old exports becoming unreadable.
struct PreferenceFile {
    static let format = "type4me.preferences"
    static let version = 1
    static let maxBytes = 5_000_000

    enum Failure: Error, Equatable {
        /// JSON, but not from here.
        case foreign
        case damaged
        case tooLarge
        /// Made by a version of the app that this one doesn't know.
        case newer
    }

    var exportedAt: Date?
    var content: Preferences
    /// Entries that couldn't be read at all.
    var unreadable: [PreferenceSection: Int] = [:]

    /// The sections with anything in them, in the order they are shown.
    var sections: [PreferenceSection] {
        PreferenceSection.allCases.filter { content.count($0) + unreadable[$0, default: 0] > 0 }
    }

    static func name(at date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return "Type4Me-Preferences-\(formatter.string(from: date)).json"
    }

    // MARK: - Writing

    /// Takes what `PreferenceMerge.prepare` left in.
    static func encode(_ content: Preferences, at date: Date) throws -> Data {
        let wire = Wire(
            format: format,
            version: version,
            exportedAt: date.wholeSecond,
            hotwords: content.hotwords.nonEmpty,
            quickPhrases: content.quickPhrases.nonEmpty,
            fuzzyPinyin: FuzzyPairs.named.filter { content.fuzzy.contains($0.pair) }.map(\.name).nonEmpty,
            picks: content.picks.map(Wire.Pick.init).nonEmpty,
            corrections: content.corrections.map(Wire.Correction.init).nonEmpty,
            phrases: content.phrases.map(Wire.Phrase.init).nonEmpty,
            sentences: content.sentences.map(Wire.Sentence.init).nonEmpty,
            blockedWords: content.blocked.map(Wire.Blocked.init).nonEmpty
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(wire)
    }

    // MARK: - Reading

    init(content: Preferences, exportedAt: Date? = nil) {
        self.content = content
        self.exportedAt = exportedAt
    }

    init(_ data: Data) throws {
        guard data.count <= Self.maxBytes else { throw Failure.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let header: Header
        do { header = try decoder.decode(Header.self, from: data) } catch DecodingError.dataCorrupted { throw Failure.damaged } catch { throw Failure.foreign }
        guard header.format == Self.format else { throw Failure.foreign }
        guard let version = header.version, version > 0 else { throw Failure.damaged }
        guard version <= Self.version else { throw Failure.newer }
        guard let wire = try? decoder.decode(Incoming.self, from: data) else { throw Failure.damaged }

        content = Preferences()
        func read<Entry, Value>(_ entries: [Lossy<Entry>]?, _ section: PreferenceSection, _ value: (Entry) -> Value?) -> [Value] {
            let entries = entries ?? []
            let values = entries.compactMap { $0.value.flatMap(value) }
            if values.count < entries.count { unreadable[section] = entries.count - values.count }
            return values
        }
        exportedAt = wire.exportedAt?.value
        content.hotwords = read(wire.hotwords, .hotwords) { $0 }
        content.quickPhrases = read(wire.quickPhrases, .quickPhrases) { $0 }
        content.picks = read(wire.picks, .picks) { $0.entry }
        content.corrections = read(wire.corrections, .corrections) { $0.entry }
        content.phrases = read(wire.phrases, .phrases) { $0.entry }
        content.sentences = read(wire.sentences, .sentences) { $0.entry }
        content.blocked = read(wire.blockedWords, .blocked) { $0.entry }
        content.fuzzy = read(wire.fuzzyPinyin, .fuzzyPinyin) { name in FuzzyPairs.named.first { $0.name == name }?.pair }
            .reduce(into: []) { $0.insert($1) }
    }

    private struct Header: Decodable {
        var format: String?
        var version: Int?
    }

    /// One bad entry doesn't cost the others.
    private struct Lossy<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(Value.self) }
    }

    private struct Incoming: Decodable {
        var exportedAt: Lossy<Date>?
        var hotwords: [Lossy<String>]?
        var quickPhrases: [Lossy<String>]?
        var fuzzyPinyin: [Lossy<String>]?
        var picks: [Lossy<Wire.Pick>]?
        var corrections: [Lossy<Wire.Correction>]?
        var phrases: [Lossy<Wire.Phrase>]?
        var sentences: [Lossy<Wire.Sentence>]?
        var blockedWords: [Lossy<Wire.Blocked>]?
    }

    private struct Wire: Encodable {
        var format: String
        var version: Int
        var exportedAt: Date
        var hotwords: [String]?
        var quickPhrases: [String]?
        var fuzzyPinyin: [String]?
        var picks: [Pick]?
        var corrections: [Correction]?
        var phrases: [Phrase]?
        var sentences: [Sentence]?
        var blockedWords: [Blocked]?

        struct Pick: Codable {
            var input: String
            var syllables: [String]
            var phrase: String
            var count: Int
            var deliberate: Bool
            var lastUsed: Date

            init(_ entry: PickHistory.Entry) {
                (input, syllables, phrase) = (entry.input, entry.syllables, entry.phrase)
                (count, deliberate, lastUsed) = (entry.count, entry.isDeliberate, entry.lastUsed.wholeSecond)
            }

            var entry: PickHistory.Entry {
                .init(input: input, syllables: syllables, phrase: phrase, count: count, isDeliberate: deliberate, lastUsed: lastUsed)
            }
        }

        struct Correction: Codable {
            var input: String
            /// nil for an English word.
            var syllables: [String]?
            var right: String
            var count: Int
            var lastUsed: Date

            init(_ entry: CorrectionHistory.Entry) {
                (input, syllables, right) = (entry.input, entry.syllables.nonEmpty, entry.right)
                (count, lastUsed) = (entry.count, entry.lastUsed.wholeSecond)
            }

            var entry: CorrectionHistory.Entry {
                .init(input: input, syllables: syllables ?? [], right: right, count: count, lastUsed: lastUsed)
            }
        }

        struct Phrase: Codable {
            struct Context: Codable {
                var place: PhraseContext.Place
                var technical: Bool
                var returnKey: ReturnKey
                var tail: String?
            }

            var phrase: String
            var context: Context
            var count: Int
            var lastUsed: Date
            var whole: Bool?

            init(_ entry: PhraseHistory.Entry) {
                let place = entry.context
                (phrase, count, lastUsed, whole) = (entry.phrase, entry.count, entry.lastUsed.wholeSecond, entry.isWhole)
                context = Context(place: place.place, technical: place.isTechnical, returnKey: place.returnKey, tail: place.tail.isEmpty ? nil : place.tail)
            }

            var entry: PhraseHistory.Entry {
                var place = PhraseContext(before: "", returnKey: context.returnKey, isTechnical: context.technical)
                (place.place, place.tail) = (context.place, context.tail ?? "")
                return .init(phrase: phrase, context: place, count: count, lastUsed: lastUsed, isWhole: whole)
            }
        }

        struct Sentence: Codable {
            var text: String
            var count: Int
            var lastUsed: Date

            init(_ entry: TypedTextHistory.Entry) {
                (text, count, lastUsed) = (entry.text, entry.count, entry.lastUsed.wholeSecond)
            }

            var entry: TypedTextHistory.Entry { .init(text: text, count: count, lastUsed: lastUsed) }
        }

        struct Blocked: Codable {
            var phrase: String
            var blockedAt: Date

            init(_ entry: BlockedWords.Entry) { (phrase, blockedAt) = (entry.phrase, entry.blockedAt.wholeSecond) }

            var entry: BlockedWords.Entry { .init(phrase: phrase, blockedAt: blockedAt) }
        }
    }
}

private extension FuzzyPairs {
    static let named: [(name: String, pair: FuzzyPairs)] = [
        ("zh-z", .zhZ), ("ch-c", .chC), ("sh-s", .shS), ("n-l", .nL), ("en-eng", .enEng), ("in-ing", .inIng),
    ]
}

private extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}

private extension Date {
    /// Down, so that what comes back is never newer than what is here.
    var wholeSecond: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}
