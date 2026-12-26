import Foundation

/// The text model's answers, so that the same question isn't asked and waited
/// for twice. In memory only. Outlives the ranker and the suggester, which are
/// made anew each time the keyboard comes up.
@MainActor
final class AnswerCache<Question: Hashable, Answer> {
    private let limit: Int
    private var answers: [Question: Answer] = [:]
    /// Least recently used first.
    private(set) var questions: [Question] = []

    init(limit: Int) { self.limit = limit }

    subscript(question: Question) -> Answer? {
        get {
            guard let answer = answers[question] else { return nil }
            touch(question)
            return answer
        }
        set {
            answers[question] = newValue
            questions.removeAll { $0 == question }
            guard newValue != nil else { return }
            questions.append(question)
            if questions.count > limit { answers[questions.removeFirst()] = nil }
        }
    }

    private func touch(_ question: Question) {
        questions.removeAll { $0 == question }
        questions.append(question)
    }
}
