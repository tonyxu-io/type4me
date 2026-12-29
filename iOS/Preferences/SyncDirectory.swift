import CryptoKit
import Foundation

/// The files as iCloud keeps them, `Sync/<device>.json` in the app's own
/// container. Not in its `Documents`, so they don't show up in Files.
struct SyncDirectory: SyncFolder {
    /// The container. Finding it can take a while, so never on the main thread.
    let root: @Sendable () throws -> URL
    /// The names of the files iCloud has, also those this iPhone hasn't heard
    /// of otherwise. nil while it hasn't said.
    var known: @Sendable () async -> Set<String>? = { [] }

    private static let deletion = "deleted.json"

    private func directory() throws -> URL { try root().appendingPathComponent("Sync", isDirectory: true) }
    private func file(_ device: String) throws -> URL { try directory().appendingPathComponent(device).appendingPathExtension("json") }

    /// By name, whether they are here or only listed.
    private static func files(in directory: URL) throws -> [String: URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [:] }
        let listed = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return Dictionary(listed.map { (withoutPlaceholder($0).lastPathComponent, $0) }, uniquingKeysWith: { first, second in withoutPlaceholder(first) == first ? first : second })
            .filter { $0.key.hasSuffix(".json") }
    }

    func read(_ keys: [String: SymmetricKey]) async throws -> SyncFiles {
        let known = await known()
        return try await Task.detached(priority: .utility) {
            var files = SyncFiles(isComplete: known != nil)
            let directory = try directory()
            let listed = try Self.files(in: directory)
            for name in Set(listed.keys).union(known ?? []) {
                guard let url = listed[name], url.lastPathComponent == name, Self.isDownloaded(url) else {
                    Self.download(directory.appendingPathComponent(name))
                    files.pending += 1
                    continue
                }
                let data = try Data(contentsOf: url)
                if name == Self.deletion {
                    files.deletion = try? JSONDecoder().decode(SyncDeletion.self, from: data)
                    continue
                }
                do {
                    let document = try SyncDocument(data, keys: keys)
                    if document.device + ".json" == name { files.documents.append(document) }
                } catch SyncEnvelope.Failure.newer {
                    files.newer += 1
                } catch let SyncEnvelope.Failure.locked(envelope) {
                    if envelope.device + ".json" == name { files.locked[envelope.device] = envelope.savedAt }
                } catch SyncEnvelope.Failure.unsealed {
                    try? Self.delete(url)
                } catch SyncEnvelope.Failure.damaged {
                    // Its iPhone writes it again when something changes there.
                }
            }
            return files
        }.value
    }

    func write(_ document: SyncDocument, _ key: SymmetricKey) async throws {
        try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
            try document.sealed(with: key).write(to: file(document.device), options: .atomic)
        }.value
    }

    func remove(device: String) async throws {
        try await Task.detached(priority: .utility) { try Self.delete(file(device)) }.value
    }

    func removeAll() async throws {
        guard let known = await known() else { throw SyncRunner.Failure.waiting }
        try await Task.detached(priority: .utility) {
            let directory = try directory()
            let listed = try Self.files(in: directory)
            let missing = known.subtracting(listed.keys)
            // One that can't be reached yet would stay.
            guard missing.isEmpty else {
                missing.forEach { Self.download(directory.appendingPathComponent($0)) }
                throw SyncRunner.Failure.waiting
            }
            for url in listed.values { try Self.delete(url) }
            guard try Self.files(in: directory).isEmpty else { throw SyncRunner.Failure.waiting }
        }.value
    }

    func leave(_ deletion: SyncDeletion?) async throws {
        try await Task.detached(priority: .utility) {
            let url = try directory().appendingPathComponent(Self.deletion)
            guard let deletion else { return try Self.delete(url) }
            try FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
            try JSONEncoder().encode(deletion).write(to: url, options: .atomic)
        }.value
    }

    private static func delete(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
    }

    // MARK: - iCloud

    /// A file that isn't here shows as a hidden `.name.icloud` on some systems.
    static func withoutPlaceholder(_ url: URL) -> URL {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return url }
        return url.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
    }

    /// Reading one that isn't would wait for the network. An older version
    /// that is here will do; the new one is announced when it has arrived.
    private static func isDownloaded(_ url: URL) -> Bool {
        #if os(iOS)
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus else { return true }
        if status != .current { download(url) }
        return status != .notDownloaded
        #else
        return true
        #endif
    }

    private static func download(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        #endif
    }
}
