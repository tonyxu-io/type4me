import Foundation
import UIKit

/// Keeps the user's iPhones alike through their own iCloud: services with their
/// keys, history, words, phrases, modes, settings and what the user agreed to.
/// Everything is sealed with a key from iCloud Keychain. Nothing goes out
/// before the user has seen what syncs (`answerNotice`). What is merged how is
/// in `SyncMerge`; this says when.
@MainActor
final class CloudSync: ObservableObject {
    enum Status: Equatable {
        case idle
        /// Not signed in to iCloud, or iCloud Drive is off.
        case signedOut
        /// This copy was signed without iCloud.
        case unavailable
        case waiting
        /// iCloud Keychain hasn't brought the key, or is off.
        case needsKey
        /// The iPhone is signed in to another account than the one it synced
        /// with. Goes on once the user says so.
        case otherAccount
        case syncing
        case failed
    }

    static let shared = CloudSync()
    /// Posted on the main thread once another iPhone's changes are in place,
    /// for pages that keep their own copy.
    static let didChange = Notification.Name("CloudSyncDidChange")

    private enum Key {
        static let isOff = "cloudSyncOff"
        static let isLeaving = "cloudSyncIsLeaving"
        static let account = "cloudSyncAccount"
        static let lastSync = "cloudSyncLast"
        static let noticeSeen = "cloudSyncNoticeSeen"
        static let deletedElsewhere = "cloudSyncDeletedElsewhere"
    }

    private struct NoContainer: Error {}
    nonisolated private static var defaults: UserDefaults { .standard }
    /// How often the keyboard can bring about a sync.
    private static let interval: TimeInterval = 15 * 60

    @Published private(set) var isOn = CloudSync.isTurnedOn
    @Published private(set) var status = Status.idle
    @Published private(set) var lastSync = CloudSync.defaults.object(forKey: Key.lastSync) as? Date
    /// Another iPhone has a version this one can't read.
    @Published private(set) var needsUpdate = false
    /// Off because the synced data was deleted on another iPhone.
    @Published private(set) var wasDeletedElsewhere = CloudSync.defaults.bool(forKey: Key.deletedElsewhere)

    nonisolated private static var isTurnedOn: Bool { !defaults.bool(forKey: Key.isOff) && defaults.bool(forKey: Key.noticeSeen) }

    /// The user hasn't been told yet what syncs.
    var needsNotice: Bool { !Self.defaults.bool(forKey: Key.isOff) && !Self.defaults.bool(forKey: Key.noticeSeen) }

    /// Off, but its file is still in iCloud.
    private var isLeaving: Bool {
        get { Self.defaults.bool(forKey: Key.isLeaving) }
        set { Self.defaults.set(newValue, forKey: Key.isLeaving) }
    }

    /// There is something to do in the background.
    nonisolated static var isWanted: Bool { isTurnedOn || defaults.bool(forKey: Key.isLeaving) }

    private var current: Task<Void, Never>?
    private var isDue = false
    private var query: NSMetadataQuery?
    private var hasGathered = false
    private var observers: [NSObjectProtocol] = []
    private var delayed: Task<Void, Never>?

    private lazy var stateFile: URL = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("cloud-sync.json")
    }()

    private lazy var runner = SyncRunner(
        store: .live,
        folder: SyncDirectory(root: Self.container, known: { [weak self] in await self?.listedFiles() }),
        keys: SyncKeychain(),
        device: SyncDevice.id,
        stateFile: stateFile
    )

    @Sendable nonisolated private static func container() throws -> URL {
        let id = Bundle.main.object(forInfoDictionaryKey: "T4MCloudContainer") as? String
        guard let url = FileManager.default.url(forUbiquityContainerIdentifier: id) else { throw NoContainer() }
        return url
    }

    // MARK: - When

    /// One at a time. Asked for again meanwhile, it goes once more.
    func sync() async {
        isDue = true
        if current == nil {
            current = Task {
                while isDue {
                    isDue = false
                    await run()
                }
                current = nil
            }
        }
        await current?.value
    }

    func syncIfDue() async {
        if let lastSync, (0..<Self.interval).contains(Date().timeIntervalSince(lastSync)) { return }
        await sync()
    }

    /// Sends what was changed while the app was open.
    func appDidLeave() {
        guard Self.isWanted else { return }
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { end() } }
        Task {
            await sync()
            end()
        }
    }

    // MARK: - What the user asks for

    /// The answer to what syncs, asked once.
    func answerNotice(syncs: Bool) {
        if syncs { set(true) } else { Self.defaults.set(true, forKey: Key.isOff) }
        Self.defaults.set(true, forKey: Key.noticeSeen)
    }

    /// Turned off, this iPhone's file leaves iCloud. The other iPhones keep
    /// theirs, which also have what came from this one.
    func set(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        Self.defaults.set(!on, forKey: Key.isOff)
        // The switch is next to what it says about syncing.
        Self.defaults.set(true, forKey: Key.noticeSeen)
        setDeletedElsewhere(false)
        isLeaving = !on
        if !on { stopWatching() }
        Task { await sync() }
    }

    /// After `otherAccount`: puts what is on this iPhone in this account too.
    func useThisAccount() {
        do { try runner.forget() } catch {
            status = .failed
            return
        }
        forgetLastSync()
        isLeaving = false
        Task { await sync() }
    }

    /// Deletes what every iPhone has put there, and turns this one off. The
    /// others turn off when they next look. Returns only once nothing is left.
    func deleteEverything() async throws {
        let wasOn = isOn
        isOn = false
        isDue = false
        await current?.value
        do {
            guard FileManager.default.ubiquityIdentityToken != nil else { throw NoContainer() }
            await watch()
            // iCloud needs a moment to list everything, also what has just gone.
            for attempt in 1... {
                do {
                    try await runner.deleteEverything()
                    break
                } catch SyncRunner.Failure.waiting where attempt < 15 {
                    try await Task.sleep(for: .seconds(1))
                }
            }
        } catch {
            isOn = wasOn
            if !wasOn { stopWatching() }
            throw error
        }
        turnOff()
        status = .idle
    }

    private func turnOff() {
        isOn = false
        Self.defaults.set(true, forKey: Key.isOff)
        isLeaving = false
        stopWatching()
        forgetLastSync()
    }

    private func setDeletedElsewhere(_ value: Bool) {
        wasDeletedElsewhere = value
        Self.defaults.set(value, forKey: Key.deletedElsewhere)
    }

    // MARK: - One sync

    private func run() async {
        guard isOn || isLeaving else {
            status = .idle
            return
        }
        // The lists can't be read on the lock screen. Nothing has gone wrong.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        guard let token = FileManager.default.ubiquityIdentityToken else {
            status = isOn ? .signedOut : .idle
            return
        }
        guard isSameAccount(token) else {
            // Its file can only be taken away in the account it is in.
            status = isOn ? .otherAccount : .idle
            return
        }
        guard isOn else {
            await leave()
            return
        }
        status = .syncing
        do {
            try remember(token)
            await watch()
            let outcome = try await runner.sync()
            needsUpdate = outcome.needsUpdate
            lastSync = Date()
            Self.defaults.set(lastSync, forKey: Key.lastSync)
            status = .idle
            if outcome.changed {
                ConfigStore.refreshSharedFlags()
                KeyboardSetupMirror.refresh()
                ModeStore.shared.reload()
                TypingHistoryStore.shared.reload()
                Task { await ContextSync.shared.refreshIfDue() }
                NotificationCenter.default.post(name: Self.didChange, object: nil)
            }
        } catch SyncRunner.Failure.waiting {
            status = .waiting
        } catch SyncRunner.Failure.needsKey {
            status = .needsKey
        } catch SyncRunner.Failure.deleted {
            turnOff()
            setDeletedElsewhere(true)
            status = .idle
        } catch SyncRunner.Failure.busy {
            status = .idle
            syncSoon()
        } catch is NoContainer {
            status = .unavailable
        } catch {
            guard UIApplication.shared.isProtectedDataAvailable else {
                status = .idle
                return
            }
            status = .failed
            SharedLog.add(L("iCloud 同步失败：\(Self.reason(error))", "iCloud sync failed: \(Self.reason(error))"))
        }
    }

    private func leave() async {
        do {
            try await runner.leave()
            isLeaving = false
            forgetLastSync()
        } catch {
            // Tried again whenever the app opens.
            SharedLog.add(L("没能从 iCloud 删除这台 iPhone 的同步数据：\(Self.reason(error))", "Couldn't delete this iPhone's sync data from iCloud: \(Self.reason(error))"))
        }
        status = .idle
    }

    private func forgetLastSync() {
        lastSync = nil
        needsUpdate = false
        Self.defaults.removeObject(forKey: Key.lastSync)
        Self.defaults.removeObject(forKey: Key.account)
    }

    /// Error messages can name files, and paths have no place in the log.
    private static func reason(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    /// Also when this iPhone hasn't synced yet.
    private func isSameAccount(_ token: any NSCoding) -> Bool {
        guard let saved = Self.defaults.data(forKey: Key.account) else { return true }
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: saved) else { return false }
        unarchiver.requiresSecureCoding = false
        return (unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSObject)?.isEqual(token) ?? false
    }

    private func remember(_ token: any NSCoding) throws {
        guard Self.defaults.data(forKey: Key.account) == nil else { return }
        Self.defaults.set(try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false), forKey: Key.account)
    }

    // MARK: - Changes from other iPhones

    /// iCloud tells what arrives while the app runs. The first time, waits a
    /// little for it to say what is there.
    private func watch() async {
        guard query == nil else { return }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K ENDSWITH '.json'", NSMetadataItemFSNameKey)
        self.query = query
        hasGathered = false
        observers = [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate].map { name in
            NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if name == .NSMetadataQueryDidUpdate { self?.syncSoon() } else { self?.hasGathered = true }
                }
            }
        }
        guard query.start() else {
            stopWatching()
            return
        }
        for _ in 0..<50 where !hasGathered { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// By name. nil while iCloud hasn't said.
    private func listedFiles() -> Set<String>? {
        guard let query, hasGathered else { return nil }
        query.disableUpdates()
        defer { query.enableUpdates() }
        return Set(query.results.compactMap { ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemFSNameKey) as? String })
    }

    private func stopWatching() {
        hasGathered = false
        query?.stop()
        query = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        delayed?.cancel()
    }

    /// Several files often arrive together.
    private func syncSoon() {
        delayed?.cancel()
        delayed = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await sync()
        }
    }
}

private extension SyncStore {
    static var live: SyncStore {
        SyncStore(Source(
            files: .live,
            forgotten: SharedContainer.forgottenPhrasesFile,
            log: SharedContainer.typingLogFile,
            settings: SyncSettings(
                shared: SharedContainer.defaults ?? .standard,
                app: .standard,
                hasCleanup: { DictationCleanup.choices.contains($0) },
                activeASR: activeService(.asr),
                activeLLM: activeService(.llm),
                contextSource: contextSource
            ),
            vocabulary: {
                let store = VocabularyStore.shared
                store.loadAgain()
                guard !store.isUnreadable else { throw CocoaError(.fileReadUnknown) }
                return (store.hotwords, store.snippets)
            },
            setVocabulary: { try VocabularyStore.shared.replace(hotwords: $0, snippets: $1) },
            services: { try ConfigStore.syncedServices() },
            setServices: { try ConfigStore.replaceServices($0) },
            dictations: {
                guard let entries = HistoryStore.shared.synced() else { throw CocoaError(.fileReadUnknown) }
                return entries
            },
            setDictations: { try HistoryStore.shared.replace($0) },
            restarted: {
                var lists: Set<PartialKeyPath<SyncLocal>> = []
                if VocabularyStore.shared.hasRestarted { lists.formUnion([\SyncLocal.hotwords, \SyncLocal.snippets]) }
                if HistoryStore.shared.hasRestarted { lists.insert(\SyncLocal.dictations) }
                if ModeLibrary.hasRestarted { lists.insert(\SyncLocal.modes) }
                return lists
            },
            settleRestarted: { lists in
                if lists.contains(\SyncLocal.hotwords) { VocabularyStore.shared.forgetRestart() }
                if lists.contains(\SyncLocal.dictations) { HistoryStore.shared.forgetRestart() }
                if lists.contains(\SyncLocal.modes) { ModeLibrary.forgetRestart() }
            },
            clearTraces: { try SharedContainer.clearTypingTraces() }
        ))
    }

    private static func activeService(_ kind: ConfigStore.Kind) -> SyncSettings.Outside {
        SyncSettings.Outside(read: { try ConfigStore.activeProvider(kind) }, write: { try ConfigStore.activate($0, kind) })
    }

    /// The address and token of the context file. Each iPhone gets the file
    /// itself.
    private static var contextSource: SyncSettings.Outside {
        let item = KeyboardKeychainItem<ContextSource>(account: "context")
        return SyncSettings.Outside(read: {
            guard let source = try item.read() else { return "" }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return String(decoding: try encoder.encode(source), as: UTF8.self)
        }, write: { value in
            guard !value.isEmpty else {
                item.remove()
                ContextSync.shared.stop()
                return
            }
            guard item.save(try JSONDecoder().decode(ContextSource.self, from: Data(value.utf8))) else { throw CocoaError(.fileWriteUnknown) }
            ContextSync.shared.start()
        })
    }
}
