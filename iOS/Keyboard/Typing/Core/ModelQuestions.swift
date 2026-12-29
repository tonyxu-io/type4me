import Foundation

/// Puts small questions to the text model while the user types. One that is
/// down, always too slow or never makes sense is left alone for a while.
@MainActor
final class ModelQuestions {
    typealias Complete = @Sendable (_ system: String, _ user: String) async throws -> String

    private static let maxFailures = 3.0
    /// How much of the timeout has to go by before silence means something.
    private static let tellingShare = 0.5
    /// And how much longer than its last answer took. One that needs most of
    /// the timeout is slow, not down.
    private static let tellingDelay = 1.5
    /// However slow it is, this much of the timeout says something.
    private static let lateShare = 0.9

    private let timeout: Duration
    /// How long a failing model is left alone. A tunnel or a busy service
    /// shouldn't cost the keyboard its help until it is opened again.
    private let rest: Duration
    private let complete: Complete
    private let report: (TypingAssistanceOutcome) -> Void
    /// In a row. A question given up on counts for as much of the timeout as
    /// it had used: typing on must not hide a model that never answers. One
    /// given up on early says nothing: most are, while the user types.
    private(set) var failures = 0.0 {
        didSet { if failures >= Self.maxFailures { restsUntil = .now + rest } }
    }
    private var restsUntil: ContinuousClock.Instant?
    /// How long the last usable answer took, while the model keeps to its time.
    private var usual: Duration?
    /// The question someone is waiting for.
    private var current: UUID?
    /// Told when that starts and ends.
    var onAsking: (Bool) -> Void = { _ in }

    init(timeout: Duration, rest: Duration = .seconds(60), report: @escaping (TypingAssistanceOutcome) -> Void = { _ in }, complete: @escaping Complete) {
        self.timeout = timeout
        self.rest = rest
        self.report = report
        self.complete = complete
    }

    var hasGivenUp: Bool { restsUntil.map { .now < $0 } ?? false }

    /// Nobody waits any more. The question itself may take a moment to end.
    func stopWaiting() {
        guard current != nil else { return }
        current = nil
        onAsking(false)
    }

    /// nil without a usable answer in time, or when cancelled. `ended` hears
    /// how it went and after how long, with nil for a cancelled one.
    func ask<Answer>(system: String, user: String, within limit: Duration? = nil, outcome: (Answer) -> TypingAssistanceOutcome = { _ in .answered }, ended: (_ outcome: TypingAssistanceOutcome?, _ answer: Answer?, _ took: Duration) -> Void = { _, _, _ in }, read: (_ reply: String) -> Answer?) async -> Answer? {
        guard !hasGivenUp, !Task.isCancelled else { return nil }
        if restsUntil != nil {
            // Rested. One more failure and it rests again.
            restsUntil = nil
            failures = Self.maxFailures - 1
        }
        let id = UUID()
        current = id
        onAsking(true)
        defer { if current == id { stopWaiting() } }
        let timeout = limit ?? timeout
        let start = ContinuousClock.now
        let reply = await Self.reply(within: timeout) { [complete] in try await complete(system, user) }
        let took = ContinuousClock.now - start
        guard !Task.isCancelled else {
            ended(nil, nil, took)
            let used = took / timeout, usual = (usual ?? .zero) / timeout
            if used >= max(Self.tellingShare, min(usual * Self.tellingDelay, Self.lateShare)) { failures += min(1, used) }
            return nil
        }
        let failure: TypingAssistanceOutcome
        switch reply {
        case .success(let text):
            if let answer = read(Self.unfenced(text)) {
                failures = 0
                usual = took
                let result = outcome(answer)
                report(result)
                ended(result, answer, took)
                return answer
            }
            failure = .unusableReply
        case .failure(let error):
            failure = TypingAssistanceOutcome(error)
        }
        report(failure)
        ended(failure, nil, took)
        usual = nil
        failures += 1
        return nil
    }

    private nonisolated static func reply(within timeout: Duration, _ complete: @escaping @Sendable () async throws -> String) async -> Result<String, Error> {
        await withTaskGroup(of: Result<String, Error>.self) { group in
            group.addTask {
                do { return .success(try await complete()) } catch { return .failure(error) }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return .failure(URLError(.timedOut))
            }
            let first = await group.next() ?? .failure(URLError(.timedOut))
            group.cancelAll()
            return first
        }
    }

    /// Many models put JSON in a code block, whatever they are told.
    nonisolated static func unfenced(_ reply: String) -> String {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let fence = "```"
        guard text.count > 2 * fence.count, text.hasPrefix(fence), text.hasSuffix(fence) else { return text }
        let inner = text.dropFirst(fence.count).dropLast(fence.count)
        return String(inner.hasPrefix("json") ? inner.dropFirst("json".count) : inner)
    }
}
