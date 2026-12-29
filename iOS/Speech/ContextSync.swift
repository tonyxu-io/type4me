import Foundation

/// The last good copy of the context file, and how the latest check went.
struct ContextSnapshot: Codable, Equatable {
    /// A new one each time the user sets the address, so that an answer from
    /// the one before is dropped.
    var id = UUID()
    var context = UserContext()
    var etag: String?
    /// When the copy was last known to be current.
    var checkedAt: Date?
    var triedAt: Date?
    var problem: ContextFile.Problem?
}

/// What the settings say about it. Only counts, never what the file says.
extension ContextSnapshot {
    enum Status {
        case synced, failed, notSynced

        var name: String {
            switch self {
            case .synced: L("已同步", "Synced")
            case .failed: L("更新失败", "Update failed")
            case .notSynced: L("未同步", "Not synced")
            }
        }
    }

    /// How the latest check went, whatever the file has in it.
    var status: Status {
        if problem != nil { return .failed }
        return checkedAt == nil ? .notSynced : .synced
    }

    /// Beside the name of the setting.
    var summary: String {
        guard status == .synced, context.backgroundCharacters > 0 else { return status.name }
        return "\(status.name) · \(context.backgroundLength)"
    }
}

/// Keeps a copy of the user's context file on this iPhone, for the app and the
/// keyboard. Both check for a new version when they come up and every `interval`
/// while they run, and iOS wakes the app for it now and then
/// (`ContextRefresh`). Dictation and typing only read the copy, and never wait
/// for the check.
struct ContextSync {
    static let interval: TimeInterval = 10 * 60
    static let shared = ContextSync(defaults: SharedContainer.defaults, source: KeyboardKeychainItem<ContextSource>(account: "context").load)

    private static let snapshotKey = "contextSnapshot"
    private static let consentKey = "contextConsent"
    private static let onHoldKey = "contextAwaitsConsent"

    let defaults: UserDefaults?
    /// nil when there is none, or it can't be read right now.
    let source: () -> ContextSource?
    var fetch: (ContextSource, String?) async throws -> ContextFile.Result = { try await ContextFile.fetch($0, etag: $1) }

    /// nil while no file is set up.
    var snapshot: ContextSnapshot? {
        defaults?.data(forKey: Self.snapshotKey).flatMap { try? JSONDecoder().decode(ContextSnapshot.self, from: $0) }
    }

    private func save(_ snapshot: ContextSnapshot?) {
        defaults?.set(snapshot.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.snapshotKey)
    }

    var hotwords: [String] { snapshot?.context.hotwords ?? [] }

    // MARK: - Updating

    /// Call once the source is stored. Starts over with an empty copy.
    func start() { save(ContextSnapshot()) }

    /// Forgets the copy and the agreement to send it.
    func stop() {
        save(nil)
        consent = nil
    }

    func refreshIfDue(now: Date = Date()) async {
        guard let snapshot else { return }
        // A clock set back must not stop the checks.
        if let tried = snapshot.triedAt, (0..<Self.interval).contains(now.timeIntervalSince(tried)) { return }
        await refresh(now: now)
    }

    /// Checks whenever it is due, until the task is cancelled. The app and the
    /// keyboard share `triedAt`, so running both doesn't check twice as often.
    func keepUpdated(
        now: () -> Date = { Date() },
        sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) async {
        while !Task.isCancelled {
            await refreshIfDue(now: now())
            do { try await sleep(untilDue(now: now())) } catch { return }
        }
    }

    /// A whole interval when there is no recent check to count from: nothing
    /// is set up, or the address can't be read right now.
    private func untilDue(now: Date) -> TimeInterval {
        guard let tried = snapshot?.triedAt else { return Self.interval }
        let elapsed = now.timeIntervalSince(tried)
        return (0..<Self.interval).contains(elapsed) ? max(1, Self.interval - elapsed) : Self.interval
    }

    func refresh(now: Date = Date()) async {
        guard var before = snapshot, let source = source() else { return }
        before.triedAt = now
        save(before)
        let result: Result<ContextFile.Result, ContextFile.Problem>
        do {
            result = .success(try await fetch(source, before.etag))
        } catch {
            result = .failure(error as? ContextFile.Problem ?? .offline)
        }
        // Changed or turned off meanwhile, perhaps by the other process.
        guard var after = snapshot, after.id == before.id else { return }
        switch result {
        case .success(let result):
            if case .changed(let text, let etag) = result {
                after.context = UserContext(parsing: text)
                after.etag = etag
            }
            after.checkedAt = now
            after.problem = nil
        case .failure(let problem):
            after.problem = problem
        }
        save(after)
    }

    // MARK: - The text model

    /// The `TypingConsent` key for the background: the user's agreement, and
    /// the service it goes to now.
    var consent: String? {
        get { defaults?.string(forKey: Self.consentKey) }
        nonmutating set { defaults?.set(newValue, forKey: Self.consentKey) }
    }

    func isAgreed(for config: LLMEndpointConfig) -> Bool {
        TypingConsent.allows(consent, config.typingConsentKey)
    }

    /// Another service gets it instead of the one before.
    func carryConsent(to recipient: TypingConsent.Recipient) {
        guard let consent, let carried = TypingConsent.carried([consent], to: recipient).first, carried != consent else { return }
        self.consent = carried
    }

    /// Once: an earlier build put it on hold when the service changed.
    func resumeOnHold() {
        guard defaults?.bool(forKey: Self.onHoldKey) == true else { return }
        defaults?.removeObject(forKey: Self.onHoldKey)
        consent = TypingConsent.resumed(Set([consent].compactMap { $0 })).first
    }

    /// Read for every request, so turning it off counts at once.
    func background(for config: LLMEndpointConfig) -> String? {
        guard isAgreed(for: config), let text = snapshot?.context.background, !text.isEmpty else { return nil }
        return UserContext.prompt(text)
    }
}
