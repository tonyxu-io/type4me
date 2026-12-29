import Foundation

/// Lets either the app or the keyboard change files both of them write, not
/// both at once. The system lets go of the lock when a process ends.
enum FileLock {
    struct Busy: Error {}

    /// Throws `Busy`, without running `body`, when the lock can't be had
    /// within `patience`: this runs on the main thread. The keyboard passes
    /// 0, so that no key waits for the app. Doesn't nest.
    static func holding<T>(_ file: URL, patience: TimeInterval = 0.5, _ body: () throws -> T) throws -> T {
        // Apart from the file itself, which every save replaces.
        let descriptor = open(lock(for: file).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Busy() }
        defer { close(descriptor) }
        let deadline = Date(timeIntervalSinceNow: patience)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < deadline else { throw Busy() }
            usleep(2_000)
        }
        return try body()
    }

    /// Never the same again once `file` was to be cleared. nil from then until
    /// the next one starts. Throws while it can't be read, which says nothing
    /// about whether it still holds.
    static func generation(of file: URL) throws -> Data? {
        // Before reading, as a new one is there before this goes.
        guard try !isThere(endedFile(for: file)) else { return nil }
        do {
            let generation = try Data(contentsOf: generationFile(for: file))
            return generation.isEmpty ? nil : generation
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// The one that holds, or a new one. nil when there can't be one now.
    static func startGeneration(of file: URL) -> Data? {
        do {
            if let generation = try generation(of: file) { return generation }
            // Two starting at once must get the same one. Not the lock of
            // `file`, which may be held for long; this one is only for a moment.
            return try holding(generationFile(for: file), patience: 0.05) {
                if let generation = try generation(of: file) { return generation }
                let new = Data(UUID().uuidString.utf8)
                try new.write(to: generationFile(for: file), options: .atomic)
                try delete(endedFile(for: file))
                return new
            }
        } catch {
            return nil
        }
    }

    /// Needs no lock, so that it also happens when the lock can't be had.
    /// Throws only when none of `ways` works: one that can't be deleted could
    /// still be read, and let in what was typed before.
    static func endGeneration(of file: URL, by ways: [(URL) throws -> Void] = waysToEnd) throws {
        var failure: Error?
        for end in ways {
            do { return try end(file) } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }

    /// The first two also work on a full disk, the second where the folder
    /// can't be changed, the last where the generation can't.
    static let waysToEnd: [(URL) throws -> Void] = [
        { try delete(generationFile(for: $0)) },
        {
            let handle = try FileHandle(forWritingTo: generationFile(for: $0))
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
        },
        { try Data().write(to: endedFile(for: $0), options: .atomic) },
    ]

    /// Unlike `fileExists`, throws when that can't be told, and a link counts
    /// wherever it leads.
    private static func isThere(_ file: URL) throws -> Bool {
        var info = stat()
        if lstat(file.path, &info) == 0 { return true }
        let code = errno
        guard code == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        return false
    }

    private static func delete(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
    }

    private static func lock(for file: URL) -> URL { file.appendingPathExtension("lock") }
    private static func generationFile(for file: URL) -> URL { file.appendingPathExtension("generation") }
    /// While it is there, no generation holds.
    private static func endedFile(for file: URL) -> URL { file.appendingPathExtension("ended") }
}
