import Foundation

/// Recent dictations. iCloud Sync takes them to the user's other iPhones,
/// sealed.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var entries: [HistoryEntry] = []
    private let limit = HistoryEntry.maxKept

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    /// The file is there but couldn't be read, so an empty list doesn't mean
    /// that the user emptied it, and saving would lose what is in it.
    private(set) var isUnreadable = false

    private init() { load() }

    private func load() {
        isUnreadable = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL) else {
            isUnreadable = true
            return
        }
        if let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) { entries = saved } else { RestartMark.set(for: fileURL) }
    }

    /// Tries again, keeping what was dictated meanwhile.
    private func loadAgain() {
        guard isUnreadable else { return }
        let new = entries
        entries = []
        load()
        entries = Array((new + entries).prefix(limit))
    }

    var hasRestarted: Bool { RestartMark.isSet(for: fileURL) }
    func forgetRestart() { RestartMark.remove(for: fileURL) }

    /// nil while they can't be read.
    func synced() -> [HistoryEntry]? {
        loadAgain()
        return isUnreadable ? nil : entries
    }

    /// Takes over what the user's iPhones agree on.
    func replace(_ new: [HistoryEntry]) throws {
        try write(new)
        entries = new
    }

    func add(_ entry: HistoryEntry) {
        loadAgain()
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        persist()
    }

    /// Entries the keyboard made while the app wasn't running, each put
    /// where its date belongs.
    func merge(_ new: [HistoryEntry]) {
        loadAgain()
        let new = new.filter { entry in !entries.contains { $0.id == entry.id } }
        guard !new.isEmpty else { return }
        for entry in new {
            entries.insert(entry, at: entries.firstIndex { $0.date <= entry.date } ?? entries.count)
        }
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        persist()
    }

    func update(id: UUID, delivery: HistoryEntry.Delivery) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].delivered = delivery
        persist()
    }

    func delete(id: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var remaining = entries
        remaining.remove(at: index)
        try write(remaining)
        entries = remaining
    }

    /// The text as it was takes the fix back.
    func fix(id: UUID, to text: String) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var changed = entries
        changed[index].fixedText = text == changed[index].finalText ? nil : text
        try write(changed)
        entries = changed
    }

    func clear() {
        // First, so that the user's other iPhones hear of it in any case.
        SharedSettings.noteCleared(.dictation)
        entries.removeAll()
        isUnreadable = false
        persist()
    }

    private func persist() {
        try? write(entries)
    }

    private func write(_ entries: [HistoryEntry]) throws {
        guard !isUnreadable else { throw CocoaError(.fileReadUnknown) }
        let data = try JSONEncoder().encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }
}

/// What happened in the voice session, newest first. Shown under Settings so
/// a device test can be read back without Xcode attached.
@MainActor
final class DiagnosticsLog: ObservableObject {
    struct Line: Identifiable, Equatable {
        let id = UUID()
        let date = Date()
        let text: String
    }

    @Published private(set) var lines: [Line] = []

    func add(_ text: String) {
        lines.insert(Line(text: text), at: 0)
        if lines.count > 120 { lines.removeLast() }
        SharedLog.add(text)
    }

    var exportText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return lines.reversed().map { "\(formatter.string(from: $0.date)) \($0.text)" }.joined(separator: "\n")
    }
}

enum AppSettings {
    private enum Key {
        static let timeout = SyncSettings.timeoutKey
        static let onboarded = "onboardingCompleted"
        static let aiConsent = SyncSettings.consentKey
        static let assistConsent = SyncSettings.assistConsentKey
        static let dismissedUpdate = "dismissedUpdateBuild"
        static let syncedFromMac = "syncedFromMac"
    }

    /// The update the user closed on Home, as `version(build)`.
    static var dismissedUpdateBuild: String? {
        get { UserDefaults.standard.string(forKey: Key.dismissedUpdate) }
        set { UserDefaults.standard.set(newValue, forKey: Key.dismissedUpdate) }
    }

    /// What the user agreed to send to the services (`AIConsent`).
    static var aiConsentKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Key.aiConsent) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Key.aiConsent) }
    }

    /// The `TypingConsent` keys agreed to for AI Assist. Apart from
    /// `aiConsentKeys`, whose keys look the same.
    static var assistConsentKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Key.assistConsent) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Key.assistConsent) }
    }

    static var hasAssistConsentKeys: Bool { UserDefaults.standard.object(forKey: Key.assistConsent) != nil }

    /// 0 means never close automatically.
    static var sessionTimeoutMinutes: Int {
        get { UserDefaults.standard.object(forKey: Key.timeout) as? Int ?? 60 }
        set { UserDefaults.standard.set(newValue, forKey: Key.timeout) }
    }

    /// Something came over from the Mac at least once. Until then Settings
    /// leads with how to sync. Imports made before this flag existed left
    /// the Mac's name behind.
    static var syncedFromMac: Bool {
        get { UserDefaults.standard.bool(forKey: Key.syncedFromMac) || ConfigStore.meta?.sourceName != nil }
        set { UserDefaults.standard.set(newValue, forKey: Key.syncedFromMac) }
    }

    static var onboardingCompleted: Bool {
        get { UserDefaults.standard.bool(forKey: Key.onboarded) }
        set { UserDefaults.standard.set(newValue, forKey: Key.onboarded) }
    }
}
