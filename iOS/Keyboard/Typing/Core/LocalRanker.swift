import Foundation

/// Which way of reading the letters was meant, for the phone itself to judge.
struct LocalQuestion: Equatable {
    /// Everything in front of the letters.
    let before: String
    /// What stands first now.
    let first: String
    let others: [String]
    /// `first` is one word of the dictionary, not several put together.
    let isWord: Bool
    /// What each text, `first` in front, costs before it is read. Empty where
    /// they are different ways to read the letters as typed.
    var costs: [Cost] = []

    /// Negative logs of how likely something is.
    struct Cost: Equatable {
        /// The slips it takes, and syllables cut short.
        let slips: Double
        /// The text, as the engine sees it.
        let engine: Double
    }
}

/// What the letters typed so far are like.
enum InputNature {
    /// Pinyin for a word the dictionary has, or still too short to say.
    case plain
    /// Pinyin the dictionary has no word for: a name, or words in a row.
    case joined
    /// Shorthand, a slip or English among it.
    case mixed
    case long
}

/// Says how well a text goes on from another. Works on this phone alone.
@MainActor
protocol CandidateScoring {
    /// The mean log likelihood per character of each text, nil for one that
    /// can't be judged.
    func scores(of texts: [String], after before: String) async -> [Double?]
    /// Called when letters begin to come, so that the first answer is quick.
    func prepare(before: String) async
    /// By how much a text has to be likelier to replace the first one.
    var lead: Double { get }
    /// The same for a word of the dictionary; nil where that always stays.
    var wordLead: Double? { get }
    /// What a character is worth that nothing is known about.
    var floor: Double { get }
    /// How much what the engine makes of a text counts beside the score.
    var engineWeight: Double { get }
    /// Joined words below this read like nothing it knows: maybe a name.
    var familiar: Double { get }
}

/// Puts another candidate first where that one is clearly likelier. Asked
/// again for every letter; only the last question counts, and only while its
/// answer comes too soon for anyone to have read the bar.
@MainActor
final class LocalRanker {
    /// Later than this the candidates stay as they are.
    nonisolated static let limit = Duration.milliseconds(100)

    private let context: () -> String?
    private let load: () async -> CandidateScoring?
    private let limit: Duration
    private var task: Task<Void, Never>?
    /// How likely the best reading of these letters is.
    private var best: (score: Double, familiar: Double)?
    /// How long answers took, for tests.
    var onAnswer: ((Duration) -> Void)?

    /// `load` returns nil when nothing can judge. It is called every time, so
    /// that what it returns can be freed in between.
    init(context: @escaping () -> String?, limit: Duration = LocalRanker.limit, load: @escaping () async -> CandidateScoring?) {
        self.context = context
        self.limit = limit
        self.load = load
    }

    func cancel() {
        task?.cancel()
        task = nil
        best = nil
    }

    /// `apply` gets the text to put first, if it isn't there already.
    func start(question: @escaping (_ before: String) -> LocalQuestion?, apply: @escaping (String) -> Void) {
        cancel()
        let began = ContinuousClock.now
        task = Task { [weak self] in
            guard !Task.isCancelled, let self, let scorer = await load(), !Task.isCancelled else { return }
            // Empty where the field is private: the letters alone still say something.
            let before = context() ?? ""
            guard let question = question(before) else { return await scorer.prepare(before: before) }
            let scores = await scorer.scores(of: [question.first] + question.others, after: question.before)
            guard !Task.isCancelled else { return }
            let time = began.duration(to: .now)
            onAnswer?(time)
            if let score = scores.compactMap({ $0 }).max() { best = (score, scorer.familiar) }
            guard time < limit, let winner = Self.winner(question, scores, scorer) else { return }
            apply(winner)
        }
    }

    /// The first one stays unless it can be judged and is clearly beaten.
    static func winner(_ question: LocalQuestion, _ scores: [Double?], _ scorer: CandidateScoring) -> String? {
        let texts = [question.first] + question.others
        guard scores.count == texts.count else { return nil }
        if question.costs.count == texts.count { return likeliest(question, scores, scorer) }
        guard let first = scores[0],
              let lead = question.isWord ? scorer.wordLead : scorer.lead else { return nil }
        let best = zip(question.others, scores.dropFirst())
            .compactMap { text, score in score.map { (text: text, score: $0) } }
            .max { $0.score < $1.score }
        guard let best, best.score - first > lead else { return nil }
        return best.text
    }

    /// Texts for different slips differ in length, but all of them explain the
    /// same letters: so it is the whole of each that counts, not the average.
    private static func likeliest(_ question: LocalQuestion, _ scores: [Double?], _ scorer: CandidateScoring) -> String? {
        let totals = zip([question.first] + question.others, zip(scores, question.costs)).map { text, item in
            item.0.map { ($0 - scorer.floor) * Double(text.count) - item.1.slips - scorer.engineWeight * item.1.engine }
        }
        guard let first = totals[0], let best = totals.indices.dropFirst().filter({ totals[$0] != nil }).max(by: { totals[$0]! < totals[$1]! }),
              totals[best]! > first else { return nil }
        return question.others[best - 1]
    }

    /// Whether the text model has nothing to add. It is for long and mixed
    /// input, and for what may be a name: joined words that read like nothing
    /// known here, or that couldn't be judged in time.
    func settles(_ nature: InputNature) -> Bool {
        switch nature {
        case .plain: return true
        case .joined: return best.map { $0.score >= $0.familiar } ?? false
        case .mixed, .long: return false
        }
    }
}

/// Goes by which characters followed each other in what the user picked and
/// wrote. For when the model can't be used.
@MainActor
struct HabitScorer: CandidateScoring {
    /// What a character is worth without any such evidence.
    static let unknown = -log(8_192.0)
    /// Once is chance.
    static let minUses = 2

    let counts: () -> [(text: String, count: Int)]

    /// Far more than the model's: single pairs say less than a sentence.
    let lead = 1.5
    let wordLead: Double? = nil
    let floor = Self.unknown
    /// Pairs only add to what the engine finds.
    let engineWeight = 1.0
    /// Nothing is familiar: it can't tell a name from words in a row.
    let familiar = Double.infinity

    func prepare(before: String) async {}

    /// A pair never seen counts the same everywhere, so without evidence no
    /// candidate leads.
    func scores(of texts: [String], after before: String) async -> [Double?] {
        let lines = texts.map { String(before.suffix(1)) + $0 }
        let wanted = Set(lines.flatMap(Self.pairs))
        let starts = Set(wanted.map { $0.first! })
        var uses: [String: Int] = [:]
        var all: [Character: Int] = [:]
        for (text, count) in counts() {
            for pair in Self.pairs(text) where starts.contains(pair.first!) {
                all[pair.first!, default: 0] += count
                if wanted.contains(pair) { uses[pair, default: 0] += count }
            }
        }
        return zip(texts, lines).map { text, line -> Double? in
            guard !text.isEmpty else { return nil }
            var sum = Double(text.count) * Self.unknown
            for pair in Self.pairs(line) {
                guard let seen = uses[pair], seen >= Self.minUses else { continue }
                let share = Double(seen) / Double(all[pair.first!] ?? seen)
                // The more often, the more it counts.
                let trust = Double(seen) / Double(seen + Self.minUses)
                sum += log((1 - trust) * exp(Self.unknown) + trust * share) - Self.unknown
            }
            return sum / Double(text.count)
        }
    }

    private static func pairs(_ text: String) -> [String] {
        zip(text, text.dropFirst()).map { String([$0, $1]) }.filter(PhraseHistory.isChinese)
    }
}
