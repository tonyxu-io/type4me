import Foundation

/// Works on what is probably the whole text while the speech service may still
/// add to it. What comes of that is used only if nothing was added.
@MainActor
final class EarlyStart<Value: Sendable> {
    typealias Log = @MainActor (String) -> Void

    /// Sentences that come in one after another are one text.
    private let pause: Duration
    /// Each start may be a request that is paid for in vain.
    private var startsLeft = 2
    private let work: @MainActor (String, @escaping Log) async -> Value
    private var waiting: (text: String, task: Task<Void, Never>)?
    private var started: (text: String, task: Task<(Value, [String]), Never>)?

    init(pause: Duration = .milliseconds(150), work: @escaping @MainActor (_ text: String, _ log: @escaping Log) async -> Value) {
        self.pause = pause
        self.work = work
    }

    func begin(_ text: String) {
        guard waiting?.text != text, started?.text != text else { return }
        cancel()
        guard !text.isEmpty, startsLeft > 0 else { return }
        waiting = (text, Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.start(text)
        })
    }

    private func start(_ text: String) {
        waiting = nil
        startsLeft -= 1
        started = (text, Task { [work] in
            // Said only if it is used.
            var lines: [String] = []
            let value = await work(text) { lines.append($0) }
            return (value, lines)
        })
    }

    func cancel() {
        waiting?.task.cancel()
        waiting = nil
        started?.task.cancel()
        started = nil
    }

    /// The result for the whole text, whether or not it was begun early.
    func finish(_ text: String, log: @escaping Log) async -> Value {
        guard let started, started.text == text else {
            cancel()
            return await work(text, log)
        }
        let (value, lines) = await withTaskCancellationHandler { await started.task.value } onCancel: { started.task.cancel() }
        if !Task.isCancelled, !started.task.isCancelled { lines.forEach(log) }
        return value
    }
}
