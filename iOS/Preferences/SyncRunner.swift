import CryptoKit
import Foundation

/// What is in iCloud right now.
struct SyncFiles: Sendable {
    var documents: [SyncDocument] = []
    /// Listed, but not on this iPhone yet.
    var pending = 0
    /// Written by a version of the app that this one doesn't know.
    var newer = 0
    /// Sealed with a key that isn't here, by iPhone, with when it was written.
    var locked: [String: Date] = [:]
    /// iCloud has said which files there are.
    var isComplete = true
    var deletion: SyncDeletion?
}

/// Where the iPhones' files are.
protocol SyncFolder: Sendable {
    func read(_ keys: [String: SymmetricKey]) async throws -> SyncFiles
    func write(_ document: SyncDocument, _ key: SymmetricKey) async throws
    func remove(device: String) async throws
    /// Throws `SyncRunner.Failure.waiting` when it can't be sure to know all.
    func removeAll() async throws
    /// nil takes it away.
    func leave(_ deletion: SyncDeletion?) async throws
}

/// What syncs, as it is kept on this iPhone.
@MainActor
struct SyncStore {
    /// Throws while something can't be read, which would look deleted.
    var load: () throws -> SyncLocal
    /// Saves what differs between the two.
    var save: (_ old: SyncLocal, _ new: SyncLocal) throws -> Void
    /// What had begun anew is complete again.
    var settle: (SyncLocal) -> Void = { _ in }
}

/// One sync from start to end. What is on this iPhone is saved first, then
/// what it was, then its file in iCloud: stopped anywhere in between, the next
/// sync goes on from there.
@MainActor
final class SyncRunner {
    enum Failure: Error, Equatable {
        /// The others' files are still on their way to a new iPhone.
        case waiting
        /// The user keeps changing things. The next sync gets them.
        case busy
        /// There are files, but iCloud Keychain hasn't brought their key.
        case needsKey
        /// Synced data was deleted on another iPhone. This one no longer syncs.
        case deleted
    }

    struct Outcome: Equatable {
        /// Something on this iPhone changed.
        var changed = false
        /// Another iPhone has a newer version of the app.
        var needsUpdate = false
        /// Files that will come later, or whose key will.
        var pending = 0
    }

    /// An iPhone that only syncs says now and then that it is still there.
    static let maxAge: TimeInterval = 30 * 86_400
    /// The file of an iPhone gone for this long is deleted. Nobody reads it any
    /// more, and it could hold what has been deleted since.
    static let abandoned = SyncMerge.memory

    private let store: SyncStore
    private let folder: SyncFolder
    private let keys: SyncKeyStore
    private let device: () throws -> String
    private let stateFile: URL
    private let now: () -> Date

    init(store: SyncStore, folder: SyncFolder, keys: SyncKeyStore, device: @escaping () throws -> String, stateFile: URL, now: @escaping () -> Date = Date.init) {
        (self.store, self.folder, self.keys, self.device, self.stateFile, self.now) = (store, folder, keys, device, stateFile, now)
    }

    func sync() async throws -> Outcome {
        let device = try device()
        let known = try keys.all()
        let files = try await folder.read(known)
        let envelope = try stateEnvelope()
        if let envelope, let deletion = files.deletion, deletion.id != envelope.deletion {
            try await leave()
            throw Failure.deleted
        }
        // Damaged, or its key is gone: this iPhone starts over as one that joins.
        let state = envelope.flatMap { try? $0.open(SyncState.self, with: known) } ?? SyncState()
        let isJoining = state.syncedAt == nil
        let locked = files.locked.filter { $0.key != device && now().timeIntervalSince($0.value) <= Self.abandoned }.count
        if isJoining {
            guard files.isComplete, files.pending == 0 else { throw Failure.waiting }
            guard locked == 0 || !files.documents.isEmpty else { throw Failure.needsKey }
        }
        let key = try key(from: known, isFirst: files.isComplete && files.pending == 0 && locked == 0)

        for _ in 0..<3 {
            let (local, now) = (try store.load(), now())
            var changed = false
            var merge = await Task.detached { SyncMerge(local, state, device: device, with: files.documents, now: now) }.value
            // Changed meanwhile, by the user or the keyboard.
            guard try store.load() == local else { continue }
            if merge.local != local {
                try store.save(local, merge.local)
                let saved = try store.load()
                merge.settle(saved.settings)
                changed = saved != local
            }
            try save(merge.state, key, device: device, deletion: isJoining ? files.deletion?.id : envelope?.deletion)
            store.settle(local)

            let content = merge.state.content
            let mine = files.documents.first { $0.device == device }
            if mine.map({ $0.content != content || $0.key != key.id || abs(now.timeIntervalSince($0.savedAt)) > Self.maxAge }) ?? true {
                try await folder.write(SyncDocument(device: device, savedAt: now, key: key.id, content: content), key.key)
            }
            // What was cleared goes at once, not when each iPhone is next used.
            // The rest of those files is in this iPhone's.
            let clearedAt = content.clearedAt.values.max() ?? .distantPast
            let old = files.documents.filter { $0.savedAt <= clearedAt || now.timeIntervalSince($0.savedAt) > Self.abandoned }.map(\.device)
                + files.locked.filter { now.timeIntervalSince($0.value) > Self.abandoned }.keys
            for other in old where other != device { try? await folder.remove(device: other) }
            if let deletion = files.deletion, now.timeIntervalSince(deletion.date) > Self.abandoned { try? await folder.leave(nil) }
            return Outcome(changed: changed, needsUpdate: files.newer > 0, pending: files.pending + locked)
        }
        throw Failure.busy
    }

    /// Two iPhones that began at the same time each made a key. Once iCloud
    /// Keychain has brought both, all go on with the same one.
    private func key(from known: [String: SymmetricKey], isFirst: Bool) throws -> (id: String, key: SymmetricKey) {
        if let first = known.min(by: { $0.key < $1.key }) { return (first.key, first.value) }
        guard isFirst else { throw Failure.needsKey }
        let new = (id: UUID().uuidString.lowercased(), key: SymmetricKey(size: .bits256))
        try keys.add(new.key, id: new.id)
        return new
    }

    /// Takes this iPhone's file out of iCloud. What is on the iPhones stays.
    func leave() async throws {
        try await folder.remove(device: try device())
        try forget()
    }

    /// Takes every iPhone's file out of iCloud, and the keys.
    func deleteEverything() async throws {
        try await folder.removeAll()
        try await folder.leave(SyncDeletion(date: now()))
        try keys.removeAll()
        try forget()
    }

    /// This iPhone joins as a new one next time.
    func forget() throws {
        do { try FileManager.default.removeItem(at: stateFile) } catch CocoaError.fileNoSuchFile {}
    }

    // MARK: - State

    private func stateEnvelope() throws -> SyncEnvelope? {
        guard FileManager.default.fileExists(atPath: stateFile.path) else { return nil }
        let data = try Data(contentsOf: stateFile)
        return try? SyncEnvelope(data, format: SyncState.format)
    }

    private func save(_ state: SyncState, _ key: (id: String, key: SymmetricKey), device: String, deletion: String?) throws {
        let envelope = try SyncEnvelope(state, format: SyncState.format, device: device, savedAt: now(), deletion: deletion, with: key)
        try PrivateFile<SyncState>.write(contents: envelope, to: stateFile)
    }
}
