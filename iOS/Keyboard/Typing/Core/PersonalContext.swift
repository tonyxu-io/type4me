import Foundation

/// What the text model is told about how this user writes. Goes along with a
/// question, never alone.
struct PersonalContext: Hashable {
    /// Best first.
    var phrases: [String] = []
    /// As "letters=phrase".
    var picks: [String] = []
    /// Written with this keyboard lately, in any app.
    var recent: [String] = []
    /// Which history `recent` is from: another one once it was cleared, even
    /// with the same sentences. Never sent.
    var recentGeneration: Data?

    static let maxPhrases = 8
    static let maxPicks = 8

    var isEmpty: Bool { self == Self() }

    /// Whether a kind of habit that `earlier` told of is gone by now: it was
    /// turned off or cleared, or may not be told here any more. Recent
    /// sentences typed since they were cleared don't make up for those.
    func lacks(_ earlier: PersonalContext) -> Bool {
        if !earlier.recent.isEmpty, recentGeneration != earlier.recentGeneration { return true }
        return [\Self.phrases, \.picks, \.recent].contains { self[keyPath: $0].isEmpty && !earlier[keyPath: $0].isEmpty }
    }

    /// None for what there is nothing of.
    var lines: [String] {
        [("用户最近打过", recent, "｜"), ("用户常说", phrases, "、"), ("用户选过", picks, "、")]
            .filter { !$0.1.isEmpty }
            .map { "\($0.0)：\($0.1.joined(separator: $0.2))" }
    }

    /// Explains the lines, in both questions.
    static let explanation = "“用户最近打过”是这位用户近来在各处写的话，可能与上文无关；“用户常说”“用户选过”（字母=选中的词）是用户的习惯。和上文相符时参考这些。"
}

/// The keyboard's own records, as far as the text model may see them.
struct PersonalHabits {
    var phrases: PhraseHistory?
    var picks: PickHistory?
    var recent: TypedTextHistory?
    var blocked: BlockedWords?
    /// Looked up for every question: the field or the settings may say no.
    let mayTell: () -> Bool

    /// What was picked for the letters in `request` comes first.
    func context(for request: RankingRequest? = nil, before: String = "") -> PersonalContext {
        guard mayTell() else { return PersonalContext() }
        let blocked = blocked?.phrases ?? []
        // Before the sentences: cleared in between, they count as the old ones.
        let generation = recent?.generation
        let sentences = recent?.recent(before: before) ?? []
        return PersonalContext(
            phrases: phrases?.favourites(PersonalContext.maxPhrases, except: blocked) ?? [],
            picks: picks?.favourites(PersonalContext.maxPicks, for: request?.letters ?? "", syllables: request?.syllables ?? [], except: blocked).map { "\($0.input)=\($0.phrase)" } ?? [],
            recent: sentences,
            recentGeneration: sentences.isEmpty ? nil : generation
        )
    }
}
