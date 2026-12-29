import Foundation

/// Follows one input at a time, from its first key until it is in the text.
@MainActor
final class TypingTracer {
    private static let maxSteps = 400
    /// One letter has nothing to explain.
    private static let minKeys = 2
    private static let maxBefore = 300

    private let settings: () -> TypingTrace.Settings
    /// Asked before the first key and again before saving.
    private let mayTrace: () -> Bool
    private let isSensitive: (String) -> Bool
    private let save: (TypingTrace) -> Void
    /// `before` is what stood before the input. Only to look for secrets that
    /// begin there, and never part of the trace.
    private var current: (trace: TypingTrace, began: ContinuousClock.Instant, keys: Int, before: String)?

    init(settings: @escaping () -> TypingTrace.Settings, mayTrace: @escaping () -> Bool, isSensitive: @escaping (String) -> Bool, save: @escaping (TypingTrace) -> Void) {
        self.settings = settings
        self.mayTrace = mayTrace
        self.isSensitive = isSensitive
        self.save = save
    }

    var isFollowing: Bool { current != nil }

    /// Only a key begins one.
    func key(_ letter: String, nearby: [String], isFirst: Bool, before: @autoclosure () -> String) {
        if isFirst { current = mayTrace() ? (TypingTrace(date: Date(), settings: settings()), .now, 0, String(before().suffix(Self.maxBefore))) : nil }
        current?.keys += 1
        note(.key(letter, nearby: nearby))
    }

    func note(_ event: @autoclosure () -> TypingTrace.Event) {
        guard let began = current?.began else { return }
        let event = event()
        if case .cloudSkipped = event, lastSkip == event { return }
        if case .read = event { shortenLastReading() }
        current?.trace.steps.append(.init(milliseconds: Int(began.duration(to: .now) / .milliseconds(1)), event: event))
        if let count = current?.trace.steps.count, count > Self.maxSteps { current?.trace.steps.remove(at: 1) }
    }

    func finish() {
        guard let (trace, _, keys, before) = current else { return }
        current = nil
        guard keys >= Self.minKeys, mayTrace(), !trace.texts.contains(where: isSensitive) else { return }
        guard before.isEmpty || !trace.stretches.contains(where: { isSensitive(before + $0) }) else { return }
        save(trace)
    }

    /// The same reason comes with every letter.
    private var lastSkip: TypingTrace.Event? {
        current?.trace.events.last {
            switch $0 {
            case .cloudSkipped, .cloudAsked, .cloudKnown: true
            default: false
            }
        }
    }

    /// Of the letters on the way only what came first matters, unless
    /// something was picked from them.
    private func shortenLastReading() {
        let last = current?.trace.steps.lastIndex {
            switch $0.event {
            case .read, .picked: true
            default: false
            }
        }
        guard let index = last,
              case .read(let letters, let reading, let corrected, let candidates)? = current?.trace.steps[index].event else { return }
        current?.trace.steps[index].event = .read(letters: letters, reading: reading, corrected: corrected, candidates: Array(candidates.prefix(1)))
    }
}

extension TypingTrace.Question {
    init(_ request: RankingRequest, pause: Duration, timeout: Duration, failures: Double) {
        self.init(
            letters: request.own(request.letters) ?? "", syllables: request.syllables, candidates: request.candidates.compactMap(request.own), picked: request.picked,
            isEnglish: request.language == .english, isSpelledInFull: request.isSpelledInFull,
            before: request.before.count, phrases: request.personal.phrases.count, picks: request.personal.picks.count, recent: request.personal.recent.count,
            pause: Int(pause / .milliseconds(1)), timeout: Int(timeout / .milliseconds(1)), failures: failures
        )
    }
}

extension RankingRequest {
    private static let maxReply = 600

    /// `text` without the word before the input, where the question has that
    /// too. nil where it can't be told apart.
    func own(_ text: String) -> String? {
        guard let previous else { return text }
        let words = text.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2, [previous.typed, previous.contraction].map(Echo.plain).contains(Echo.plain(words[0])) else { return nil }
        return words[1]
    }

    /// The reply as it may be shown to others: nil where it repeats the text
    /// before the letters or the user's habits, other than as the answer.
    func shareable(_ reply: String, _ answer: RankingAnswer?) -> String? {
        let answers: [String] = candidates + [letters, answer?.correction ?? ""]
        let allowed: [String] = answers.compactMap(own) + [picked]
        var told: [String] = [before] + personal.recent + personal.phrases
        for pick in personal.picks { told += pick.split(separator: "=").map(String.init) }
        if let previous { told += [previous.typed, previous.contraction] }
        let echo = Echo(in: reply, except: allowed)
        if told.contains(where: echo.repeats) { return nil }
        return reply.count > Self.maxReply ? reply.prefix(Self.maxReply) + "…" : reply
    }
}

/// Finds what the text model was told in what it said.
private struct Echo {
    private let replies: [String]
    private let own: [String]

    init(in reply: String, except own: [String]) {
        // The names in the JSON are no words of the model's.
        replies = EscapedText.readings(of: reply).map {
            Self.plain($0.replacingOccurrences(of: #"\\*"(text|order)\\*"\s*:"#, with: " ", options: .regularExpression))
        }
        self.own = own.map(Self.plain)
    }

    static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether a telling part of `text` is there, or all of it where it is
    /// shorter than that.
    func repeats(_ text: String) -> Bool {
        let text = Self.plain(text).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        let characters = Array(text)
        var isShort = true
        for start in characters.indices {
            // A few characters say much in Chinese, and little in English.
            let length = characters[start...].prefix(4).contains { !$0.isASCII } ? 4 : 8
            guard start + length <= characters.count else { continue }
            isShort = false
            let piece = String(characters[start..<start + length])
            if isIn(replies, { $0.contains(piece) }) { return true }
        }
        guard isShort, !characters.isEmpty else { return false }
        guard characters.allSatisfy(\.isASCII) else { return isIn(replies) { $0.contains(text) } }
        // A single letter or digit tells nothing.
        return characters.count > 1 && isIn(replies) { Self.hasWord(text, in: $0) }
    }

    private func isIn(_ replies: [String], _ matches: (String) -> Bool) -> Bool { replies.contains(where: matches) && !own.contains(where: matches) }

    /// Not as a part of a longer word.
    private static func hasWord(_ word: String, in text: String) -> Bool {
        text.range(of: "(?<![a-z0-9'])" + NSRegularExpression.escapedPattern(for: word) + "(?![a-z0-9'])", options: .regularExpression) != nil
    }
}
