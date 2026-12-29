import Foundation
import Type4MeTransferCore

/// Hotwords and snippets, the iPhone's copy of the Mac's Vocabulary page.
///
/// Hotwords go to the speech service as recognition hints; snippets rewrite
/// the transcript before any mode processes it, the same order as the Mac.
/// This is the one place to change them; while the keyboard dictates by
/// itself it works from a copy (`KeyboardSetupMirror`).
@MainActor
final class VocabularyStore: ObservableObject {
    typealias Snippet = Type4MeTransferPayload.Snippet

    static let shared = VocabularyStore()

    @Published private(set) var hotwords: [String] = []
    @Published private(set) var snippets: [Snippet] = []

    private struct Saved: Codable {
        var hotwords: [String]
        var snippets: [Snippet]
    }

    private let fileURL: URL
    /// The file is there but couldn't be read, so an empty list doesn't mean
    /// that the user emptied it.
    private(set) var isUnreadable = false

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("vocabulary.json")
        }
        load()
    }

    private func load() {
        isUnreadable = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL) else {
            isUnreadable = true
            return
        }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            RestartMark.set(for: fileURL)
            return
        }
        // Behind what was added while it couldn't be read.
        hotwords += saved.hotwords.filter { !containsHotword($0) }
        snippets += saved.snippets.filter { old in !snippets.contains { Self.sameTrigger($0.trigger, old.trigger) } }
    }

    /// Tries again if it couldn't be read before.
    func loadAgain() { if isUnreadable { load() } }

    var hasRestarted: Bool { RestartMark.isSet(for: fileURL) }
    func forgetRestart() { RestartMark.remove(for: fileURL) }

    var isEmpty: Bool { hotwords.isEmpty && snippets.isEmpty }

    /// The transcript with every snippet applied, in list order.
    func apply(to text: String) -> String {
        SnippetPattern.apply(snippets, to: text)
    }

    // MARK: - Hotwords

    /// With the ones from the user's context file, which are never put in the
    /// list, so that a word taken out of the file goes away.
    var hotwordsInUse: [String] {
        UserContext.merged(own: hotwords, synced: ContextSync.shared.hotwords)
    }

    func isInUse(_ word: String) -> Bool {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return hotwordsInUse.contains { $0.lowercased() == key }
    }

    /// False when the word is blank or already in the list.
    @discardableResult
    func addHotword(_ word: String) -> Bool {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !containsHotword(word) else { return false }
        hotwords.insert(word, at: 0)
        persist()
        return true
    }

    /// Puts the new words of a paste on top as one block, in the order
    /// pasted. Says when they couldn't be saved, and then changes nothing.
    func add(_ paste: HotwordPaste) throws {
        guard !paste.new.isEmpty else { return }
        loadAgain()
        try write(Saved(hotwords: paste.new + hotwords, snippets: snippets))
        hotwords = paste.new + hotwords
        KeyboardSetupMirror.refresh()
    }

    func deleteHotwords(at offsets: IndexSet) {
        hotwords.remove(atOffsets: offsets)
        persist()
    }

    func containsHotword(_ word: String) -> Bool {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return hotwords.contains { $0.lowercased() == key }
    }

    // MARK: - Snippets

    /// Adds a snippet, or replaces the one at `index`. Returns false when the
    /// trigger is blank or another snippet already uses it.
    @discardableResult
    func saveSnippet(_ snippet: Snippet, replacing index: Int? = nil) -> Bool {
        let trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trigger.isEmpty else { return false }
        let clash = snippets.indices.contains { $0 != index && Self.sameTrigger(snippets[$0].trigger, trigger) }
        guard !clash else { return false }
        let cleaned = Snippet(trigger: trigger, replacement: snippet.replacement)
        if let index, snippets.indices.contains(index) {
            snippets[index] = cleaned
        } else {
            snippets.insert(cleaned, at: 0)
        }
        persist()
        return true
    }

    func deleteSnippets(at offsets: IndexSet) {
        snippets.remove(atOffsets: offsets)
        persist()
    }

    // MARK: - Sync

    struct MergeCount: Equatable {
        var added = 0
        var updated = 0
    }

    /// What a sync would change, for the import screen.
    func preview(hotwords incoming: [String]) -> MergeCount {
        var seen = Set(hotwords.map { $0.lowercased() })
        let added = incoming.filter { seen.insert($0.lowercased()).inserted }.count
        return MergeCount(added: added)
    }

    func preview(snippets incoming: [Snippet]) -> MergeCount {
        var count = MergeCount()
        for snippet in incoming {
            if let existing = snippets.first(where: { Self.sameTrigger($0.trigger, snippet.trigger) }) {
                if existing.replacement != snippet.replacement { count.updated += 1 }
            } else {
                count.added += 1
            }
        }
        return count
    }

    /// Merges a sync from the Mac. Nothing on this iPhone is removed: new
    /// hotwords are appended, and a snippet whose trigger already exists
    /// takes the Mac's replacement.
    func applySync(hotwords incoming: [String], snippets incomingSnippets: [Snippet]) {
        for word in incoming {
            let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty, !containsHotword(word) { hotwords.append(word) }
        }
        for snippet in incomingSnippets {
            let trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty else { continue }
            if let index = snippets.firstIndex(where: { Self.sameTrigger($0.trigger, trigger) }) {
                snippets[index].replacement = snippet.replacement
            } else {
                snippets.append(Snippet(trigger: trigger, replacement: snippet.replacement))
            }
        }
        persist()
    }

    /// Adds words that aren't in the list yet, or says that they couldn't be
    /// saved.
    func append(_ words: [String]) throws {
        loadAgain()
        try write(Saved(hotwords: hotwords + words, snippets: snippets))
        hotwords += words
        KeyboardSetupMirror.refresh()
    }

    /// Takes over the list the user's iPhones agree on.
    func replace(hotwords words: [String], snippets new: [Snippet]) throws {
        try write(Saved(hotwords: words, snippets: new))
        (hotwords, snippets) = (words, new)
    }

    func clear() {
        isUnreadable = false
        hotwords = []
        snippets = []
        persist()
    }

    /// Triggers match ignoring case and spaces, so two triggers that differ
    /// only in those would fire on the same speech.
    static func sameTrigger(_ a: String, _ b: String) -> Bool {
        a.filter { !$0.isWhitespace }.lowercased() == b.filter { !$0.isWhitespace }.lowercased()
    }

    private func persist() {
        loadAgain()
        try? write(Saved(hotwords: hotwords, snippets: snippets))
        KeyboardSetupMirror.refresh()
    }

    private func write(_ saved: Saved) throws {
        // It would lose what is in there.
        guard !isUnreadable else { throw CocoaError(.fileReadUnknown) }
        try JSONEncoder().encode(saved).write(to: fileURL, options: .atomic)
    }
}
