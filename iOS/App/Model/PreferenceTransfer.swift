import CoreTransferable
import Foundation
import UniformTypeIdentifiers

extension PreferenceStore {
    static var live: PreferenceStore {
        PreferenceStore(
            picks: SharedContainer.pickHistoryFile,
            corrections: SharedContainer.correctionsFile,
            phrases: SharedContainer.phraseHistoryFile,
            sentences: SharedContainer.typedTextFile,
            blocked: SharedContainer.blockedWordsFile,
            hotwords: { VocabularyStore.shared.hotwords },
            addHotwords: { try VocabularyStore.shared.append($0) },
            quickPhrases: { SharedSettings.quickPhrases },
            setQuickPhrases: { SharedSettings.quickPhrases = $0 },
            fuzzy: { SharedSettings.keyboardFuzzyPairs },
            setFuzzy: { SharedSettings.keyboardFuzzyPairs = $0 }
        )
    }
}

/// What the share sheet sends. The file is written only once a destination
/// asks for it.
struct PreferenceExport: Transferable {
    let content: Preferences

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { (export: PreferenceExport) in
            SentTransferredFile(try export.write())
        }
    }

    private static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PreferenceExport", isDirectory: true)
    }

    /// Clears what an earlier share left behind.
    static func removeLeftovers() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write() throws -> URL {
        Self.removeLeftovers()
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let now = Date()
        let url = Self.directory.appendingPathComponent(PreferenceFile.name(at: now))
        try PreferenceFile.encode(content, at: now).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}

extension PreferenceFile {
    /// Reads a file picked in Files. It may have to come down from a cloud
    /// drive first, so this stays off the main thread.
    static func read(_ url: URL) async throws -> PreferenceFile {
        try await Task.detached(priority: .userInitiated) {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var result: Result<PreferenceFile, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { url in
                result = Result {
                    if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw Failure.tooLarge }
                    return try PreferenceFile(Data(contentsOf: url))
                }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            return try result.get()
        }.value
    }
}
