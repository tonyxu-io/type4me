import CryptoKit
import Foundation
import Type4MeTransferCore

/// One entry of a list, or that it was deleted.
struct SyncRecord<Entry: Codable & Equatable>: Codable, Equatable {
    /// For what the user writes, when it was last changed. For what the
    /// keyboard learns, when it was last taken back: uses before that no
    /// longer count, whichever iPhone they come from.
    var at: Date?
    /// nil when deleted. What is left is a hash of its key, which could be
    /// guessed for a short text: only the seal keeps that from others.
    var entry: Entry?
}

struct SyncSetting: Codable, Equatable {
    var value: String
    var at: Date
    /// Changed while sync was on, rather than just what this iPhone had.
    var isChosen: Bool
}

/// A speech service or text model, with its keys.
struct SyncService: Codable, Equatable {
    /// `asr` or `llm`.
    var kind: String
    var endpoint: Type4MeTransferPayload.Endpoint
}

/// What the iPhones agree on, by the hash of each entry's key.
struct SyncContent: Codable, Equatable {
    var hotwords: [String: SyncRecord<String>] = [:]
    var quickPhrases: [String: SyncRecord<String>] = [:]
    var snippets: [String: SyncRecord<Type4MeTransferPayload.Snippet>] = [:]
    var modes: [String: SyncRecord<ModeDefinition>] = [:]
    var services: [String: SyncRecord<SyncService>] = [:]
    var blocked: [String: SyncRecord<BlockedWords.Entry>] = [:]
    var forgotten: [String: SyncRecord<String>] = [:]
    var picks: [String: SyncRecord<PickHistory.Entry>] = [:]
    var corrections: [String: SyncRecord<CorrectionHistory.Entry>] = [:]
    var phrases: [String: SyncRecord<PhraseHistory.Entry>] = [:]
    var sentences: [String: SyncRecord<TypedTextHistory.Entry>] = [:]
    var dictations: [String: SyncRecord<HistoryEntry>] = [:]
    var typings: [String: SyncRecord<TypingLog.Entry>] = [:]
    /// Also those this version doesn't know, for the iPhones that do.
    var settings: [String: SyncSetting] = [:]
    /// By `ClearedPart`: everything from before this is gone.
    var clearedAt: [String: Date] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys) throws -> [String: Value] {
            try (values.decodeIfPresent([String: Lossy<Value>].self, forKey: key) ?? [:]).compactMapValues(\.value)
        }
        hotwords = try read(.hotwords)
        quickPhrases = try read(.quickPhrases)
        snippets = try read(.snippets)
        modes = try read(.modes)
        services = try read(.services)
        blocked = try read(.blocked)
        forgotten = try read(.forgotten)
        picks = try read(.picks)
        corrections = try read(.corrections)
        phrases = try read(.phrases)
        sentences = try read(.sentences)
        dictations = try read(.dictations)
        typings = try read(.typings)
        settings = try read(.settings)
        clearedAt = try read(.clearedAt)
    }

    /// One bad entry doesn't cost the others.
    private struct Lossy<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(Value.self) }
    }

    static func hash(_ key: [String]) -> String {
        SHA256.hash(data: Data(key.joined(separator: "\u{0}").utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// The one file each iPhone writes. It never touches another one's, except to
/// delete it, so iCloud has no conflict to resolve.
struct SyncDocument: Equatable {
    static let format = "type4me.sync"

    var device: String
    var savedAt: Date
    /// The ID of the key it is sealed with.
    var key: String
    var content: SyncContent

    init(device: String, savedAt: Date, key: String, content: SyncContent) {
        (self.device, self.savedAt, self.key, self.content) = (device, savedAt, key, content)
    }

    /// Throws a `SyncEnvelope.Failure`.
    init(_ data: Data, keys: [String: SymmetricKey]) throws {
        let envelope = try SyncEnvelope(data, format: Self.format)
        self.init(device: envelope.device, savedAt: envelope.savedAt, key: envelope.key, content: try envelope.open(SyncContent.self, with: keys))
    }

    func sealed(with key: SymmetricKey) throws -> Data {
        try JSONEncoder().encode(SyncEnvelope(content, format: Self.format, device: device, savedAt: savedAt, with: (self.key, key)))
    }
}

/// Left behind by Delete Synced Data, so that the other iPhones turn sync off
/// instead of putting everything back.
struct SyncDeletion: Codable, Equatable {
    var id = UUID().uuidString
    var date: Date
}

/// What is on this iPhone. A list is nil when there is none yet, which isn't
/// the same as empty: only what was there can have been deleted.
struct SyncLocal: Equatable {
    var hotwords: [String]?
    var quickPhrases: [String]?
    var snippets: [Type4MeTransferPayload.Snippet]?
    /// Without the built-in ones that are as they came.
    var modes: [ModeDefinition]?
    var services: [SyncService]?
    var blocked: [BlockedWords.Entry]?
    var forgotten: [String]?
    var picks: [PickHistory.Entry]?
    var corrections: [CorrectionHistory.Entry]?
    var phrases: [PhraseHistory.Entry]?
    var sentences: [TypedTextHistory.Entry]?
    var dictations: [HistoryEntry]?
    var typings: [TypingLog.Entry]?
    /// Every setting that syncs. nil is one the user hasn't set, and so is an
    /// empty one until this iPhone has synced.
    var settings: [String: String?] = [:]
    /// When the user last cleared each `ClearedPart`.
    var clearedAt: [String: Date] = [:]
    /// Lists whose file was damaged and began anew: what isn't in them wasn't
    /// deleted.
    var restarted: Set<PartialKeyPath<SyncLocal>> = []
    /// Lists this iPhone doesn't keep, as the user turned that off.
    var off: Set<PartialKeyPath<SyncLocal>> = []
}

/// What was here after the last sync, to tell what the user changed since.
struct SyncSeen: Codable, Equatable {
    var hotwords: [String: String]?
    var quickPhrases: [String: String]?
    var snippets: [String: Type4MeTransferPayload.Snippet]?
    var modes: [String: ModeDefinition]?
    var services: [String: SyncService]?
    var blocked: [String: BlockedWords.Entry]?
    var forgotten: [String: String]?
    var picks: [String: PickHistory.Entry]?
    var corrections: [String: CorrectionHistory.Entry]?
    var phrases: [String: PhraseHistory.Entry]?
    var sentences: [String: TypedTextHistory.Entry]?
    var dictations: [String: HistoryEntry]?
    var typings: [String: TypingLog.Entry]?
    /// Empty for one that wasn't set. Missing for one that is new here.
    var settings: [String: String] = [:]
    /// What the others have, where this iPhone stays with its own until
    /// somebody chooses anew.
    var held: [String: SyncSetting] = [:]
    var clearedAt: [String: Date] = [:]
}

/// Sealed like the files, as API keys are in it. Stays on this iPhone and out
/// of its backups: with a restored one, all that isn't in the backup would look
/// deleted.
struct SyncState: Codable, Equatable {
    static let format = "type4me.sync.state"

    /// nil before the first sync.
    var syncedAt: Date?
    var content = SyncContent()
    var seen = SyncSeen()
}
