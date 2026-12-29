import Foundation

/// The keyboard's commands waiting for the app, a file each. A suspended app
/// takes none, so whatever the keyboard writes on every appearance has to
/// replace itself instead of piling up.
struct CommandQueue {
    /// The user has moved on by then, and acting on it would surprise them.
    static let shelfLife: TimeInterval = 20

    /// Only the latest ping matters, so each takes the place of the last.
    private static let pingFile = "ping.json"
    /// Where the app moves it to read it, so that it never deletes a newer one.
    private static let takenPingFile = "ping.taken"

    let directory: URL

    struct Drained {
        var commands: [KeyboardCommand] = []
        var expired: [KeyboardCommand] = []

        /// One line for all of them. Nobody waits for an expired ping any
        /// more, so those aren't worth one.
        func expiredSummary(now: Date = Date()) -> String? {
            let lost = expired.filter { $0.kind != .ping }
            guard let oldest = lost.map(\.sentAt).min() else { return nil }
            let kinds = Dictionary(grouping: lost, by: \.kind.rawValue)
                .sorted { $0.key < $1.key }
                .map { "\($0.key)×\($0.value.count)" }
                .joined(separator: " ")
            let age = Int(now.timeIntervalSince(oldest))
            return L("丢弃过期的键盘指令 \(lost.count) 条（\(kinds)，最早 \(age)s 前）", "Dropped \(lost.count) stale keyboard commands (\(kinds), oldest \(age)s old)")
        }
    }

    func add(_ command: KeyboardCommand) -> Bool {
        guard let data = try? DictationChannel.encoder.encode(command) else { return false }
        let name: String
        if command.kind == .ping {
            name = Self.pingFile
        } else {
            // Millisecond prefix keeps files in send order when the app drains them.
            name = String(format: "%013.0f", command.sentAt.timeIntervalSince1970 * 1000) + "-\(command.id.uuidString).json"
        }
        do {
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Reads and removes every waiting command, oldest first. A recording
    /// the keyboard gave up on while the app was away never starts.
    func drain(now: Date = Date()) -> Drained {
        var drained = Drained()
        for file in files() {
            guard let command = take(file) else { continue }
            if now.timeIntervalSince(command.sentAt) < Self.shelfLife {
                drained.commands.append(command)
            } else {
                drained.expired.append(command)
            }
        }
        let cancelled = Set(drained.commands.filter { $0.kind == .cancel }.compactMap(\.requestID))
        drained.commands.removeAll { $0.kind == .start && $0.requestID.map(cancelled.contains) == true }
        return drained
    }

    /// Removes what the app would only throw away. Goes by the names, so it
    /// needn't read a long queue. Returns how many went.
    func sweep(now: Date = Date()) -> Int {
        files().filter { file in
            guard let sent = Double(file.lastPathComponent.prefix(13)),
                  now.timeIntervalSince1970 - sent / 1000 >= Self.shelfLife
            else { return false }
            return (try? FileManager.default.removeItem(at: file)) != nil
        }.count
    }

    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func take(_ file: URL) -> KeyboardCommand? {
        var file = file
        if file.lastPathComponent == Self.pingFile {
            let taken = directory.appendingPathComponent(Self.takenPingFile)
            try? FileManager.default.removeItem(at: taken)
            guard (try? FileManager.default.moveItem(at: file, to: taken)) != nil else { return nil }
            file = taken
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? DictationChannel.decoder.decode(KeyboardCommand.self, from: data)
    }
}
