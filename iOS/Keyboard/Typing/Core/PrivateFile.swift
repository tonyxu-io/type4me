import Foundation

/// A list the keyboard keeps about its user's typing. One file on this phone,
/// written by the keyboard. The app clears it by deleting it, and adds to it
/// when the user imports a preference file.
final class PrivateFile<Entry: Codable> {
    private let url: URL
    private(set) var entries: [Entry] = []
    private var version: Version?
    /// False while the file is there but can't be read, such as on the lock
    /// screen: writing then would lose what is in it.
    private(set) var isReadable = true

    init(_ url: URL) { self.url = url }

    /// Changes what is there now. Nothing happens while that can't be read.
    /// False when it wasn't saved.
    @discardableResult
    func update(_ change: (inout [Entry]) -> Void) -> Bool {
        refresh()
        guard isReadable else { return false }
        change(&entries)
        return save()
    }

    /// Keeps nothing in memory until the next `refresh`.
    func forget() { (entries, version) = ([], nil) }

    /// The app may have cleared the file, or another keyboard process
    /// written it, since it was last read.
    func refresh() {
        guard FileManager.default.fileExists(atPath: url.path) else {
            (entries, version, isReadable) = ([], nil, true)
            return
        }
        let current = currentVersion
        guard !isReadable || current == nil || current != version else { return }
        guard let data = try? Data(contentsOf: url) else {
            (entries, version, isReadable) = ([], nil, false)
            return
        }
        let decoded = try? JSONDecoder().decode([Entry].self, from: data)
        if decoded == nil { RestartMark.set(for: url) }
        entries = decoded ?? []
        (version, isReadable) = (current, true)
    }

    private func save() -> Bool {
        guard (try? Self.write(entries, to: url)) != nil else {
            // What is there still holds, and what isn't must not stay here.
            forget()
            return false
        }
        version = currentVersion
        return true
    }

    /// What is there. Throws while that can't be read. Damaged is empty: the
    /// keyboard has lost it already.
    static func read(_ url: URL) throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    /// What is there, or nil when there is nothing or it is damaged. That
    /// isn't the same as empty, which the user may have made it.
    static func readIfThere(_ url: URL) throws -> [Entry]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try? JSONDecoder().decode([Entry].self, from: data)
    }

    static func write(_ entries: [Entry], to url: URL) throws { try write(contents: entries, to: url) }

    /// Protected while the phone is locked, and not in backups.
    static func write<Contents: Encodable>(contents: Contents, to url: URL) throws {
        let data = try JSONEncoder().encode(contents)
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        try data.write(to: url, options: options)
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var file = url
        try? file.setResourceValues(values)
        #endif
    }

    /// Every write makes a new file, which tells two within the same tick of
    /// the clock apart.
    private struct Version: Equatable {
        var modified: Date?
        var number: Int?
    }

    private var currentVersion: Version? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return Version(modified: attributes[.modificationDate] as? Date, number: (attributes[.systemFileNumber] as? NSNumber)?.intValue)
    }
}

/// Notes that a list was damaged and begins anew, so that iCloud Sync doesn't
/// take what is missing for deleted.
enum RestartMark {
    private static func file(for url: URL) -> URL { url.appendingPathExtension("restarted") }

    static func set(for url: URL) { try? Data().write(to: file(for: url)) }
    static func isSet(for url: URL) -> Bool { FileManager.default.fileExists(atPath: file(for: url).path) }
    static func remove(for url: URL) { try? FileManager.default.removeItem(at: file(for: url)) }
}

/// How much something still counts, by when it was last used.
enum Fading {
    static func weight(_ count: Int, lastUsed: Date, now: Date, halfLife: TimeInterval) -> Double {
        Double(count) * pow(0.5, max(0, now.timeIntervalSince(lastUsed)) / halfLife)
    }
}
