import Foundation

/// The small language model that ships with the keyboard
/// (CandidateModel/README.md). Nothing it reads leaves the phone.
struct CandidateModel: CandidateScoring {
    /// Owns the model, which takes one call at a time.
    private nonisolated static let queue = DispatchQueue(label: "candidate.model", qos: .userInitiated)
    private nonisolated static let store = Store()

    private final class Store: @unchecked Sendable {
        var model: OpaquePointer?
        /// Tried once: a missing file stays missing.
        var isBroken = false
    }

    /// Whether a question still matters. Asked between candidates.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false
        var isCancelled: Bool { lock.withLock { isSet } }
        func cancel() { lock.withLock { isSet = true } }
    }

    /// More of the text before the cursor than this isn't looked at.
    nonisolated static let contextLimit = 32

    // How these were chosen: CandidateModel/README.md.
    let lead = 0.5
    let wordLead: Double? = 2
    let floor = 0.0
    /// The model reads better than the engine, but the engine knows more words.
    /// Of 1,200 sentences, weights of 0.2 to 0.7 all put about as many right
    /// (985 to 991).
    let engineWeight = 0.3
    let familiar = -5.0
    let isConstant = true

    private nonisolated init() {}

    nonisolated static var file: String? {
        Bundle(for: AOSPPinyinDecoder.self).path(forResource: "reranker", ofType: "safetensors")
    }

    /// Opened on first use. nil when the file is missing or damaged.
    static func load(from file: @autoclosure @escaping @Sendable () -> String? = CandidateModel.file) async -> CandidateModel? {
        await withCheckedContinuation { done in
            queue.async {
                if store.model == nil, !store.isBroken {
                    store.model = file().flatMap { t4m_lm_open($0) }
                    store.isBroken = store.model == nil
                }
                done.resume(returning: store.model == nil ? nil : CandidateModel())
            }
        }
    }

    /// Frees it; `load` opens it again.
    static func unload() {
        queue.async {
            t4m_lm_close(store.model)
            store.model = nil
            store.isBroken = false
        }
    }

    func prepare(before: String) async {
        _ = await run { model, _ in
            let text = Array(before.utf16)
            t4m_lm_prepare(model, text, Int32(text.count))
            return []
        }
    }

    func scores(of texts: [String], after before: String) async -> [Double?] {
        await run { model, flag in
            let context = Array(before.utf16)
            return texts.map { text in
                guard !flag.isCancelled else { return nil }
                let units = Array(text.utf16)
                let score = t4m_lm_score(model, context, Int32(context.count), units, Int32(units.count))
                return score.isFinite ? Double(score) : nil
            }
        }
    }

    private func run(_ work: @escaping @Sendable (OpaquePointer, Flag) -> [Double?]) async -> [Double?] {
        let flag = Flag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                Self.queue.async {
                    guard !flag.isCancelled, let model = Self.store.model else { return done.resume(returning: []) }
                    done.resume(returning: work(model, flag))
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }
}
