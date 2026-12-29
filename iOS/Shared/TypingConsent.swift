import Foundation

/// What the user agreed to when letting the text model see what they type. It
/// holds for whichever service they set up: only the user turns it off, and
/// another provider, address, model or key doesn't ask again.
///
/// A key names the service there is now, so that nothing goes to the one
/// before while the keyboard still has its setup. `carried` keeps it current.
/// The number says which notice was agreed to. An earlier one still stands,
/// for what it named and nothing more: see `Addition`.
enum TypingConsent {
    private static let prefix = "typing:"
    private static let version = 8

    /// What later notices added, by the version that did. Raise `version` and
    /// add a case when more is to be sent: it stays off until the user agrees,
    /// and the rest goes on as before.
    enum Addition: Int, CaseIterable {
        /// The user's own phrases, picks and recent texts.
        case habits = 2
        /// Words typed in English.
        case english = 3
        /// Up to 1,000 characters when a rewrite is asked for.
        case rewriting = 4
        /// A message the user copied, when they ask for a reply to it.
        case replying = 5
        /// A screenshot the user copied, when they ask for a reply to it.
        case replyingToScreenshots = 6
        /// A spoken command, with the selection, the text before the cursor
        /// and, when it asks for that, what the user copied.
        case commanding = 7
        /// The sentence just finished or dictated, without being asked for.
        case proofreading = 8
    }

    /// Who would receive what is typed, as far as the app can tell right now.
    enum Recipient: Equatable {
        /// The `key` of the active text model.
        case service(String)
        /// None is set up.
        case missing
        /// There may be one, but the Keychain can't be read, as before the
        /// first unlock. Never a reason to forget an agreement.
        case unreadable
    }

    static func key(provider: String, baseURL: String) -> String {
        "\(prefix)\(version):\(provider)@\(normalized(baseURL))"
    }

    /// Given for an earlier notice, so it doesn't cover everything.
    static func isOutdated(_ key: String) -> Bool {
        parts(key).map { $0.version < version } ?? false
    }

    /// The same for Smart Ranking, which later notices added nothing to.
    static func isOutdatedForRanking(_ key: String) -> Bool {
        parts(key).map { $0.version < Addition.commanding.rawValue } ?? false
    }

    /// Whether `agreed` is for the service of `key` and covers `addition`.
    static func allows(_ agreed: String?, _ key: String, _ addition: Addition? = nil) -> Bool {
        guard let agreed = agreed.flatMap(parts), let asked = parts(key), agreed.service == asked.service else { return false }
        return agreed.version >= addition?.rawValue ?? 1
    }

    /// The agreement that stands for this recipient. While it is unreadable,
    /// the one there is.
    static func standing(in keys: Set<String>, for recipient: Recipient) -> String? {
        let agreed = keys.filter { parts($0) != nil }
        switch recipient {
        case .service(let key):
            return agreed.filter { allows($0, key) }.max { (parts($0)?.version ?? 0) < (parts($1)?.version ?? 0) }
        case .missing: return nil
        case .unreadable: return agreed.count == 1 ? agreed.first : nil
        }
    }

    /// On, even while there is no service to send anything to.
    static func isOn(_ keys: Set<String>) -> Bool { keys.contains { parts($0) != nil } }

    /// The same agreement for the service there is now. It covers what it did
    /// before. While there is none, or it can't be read, it stays as it is.
    static func carried(_ keys: Set<String>, to recipient: Recipient) -> Set<String> {
        guard case .service(let key) = recipient, let asked = parts(key),
              let version = keys.compactMap({ parts($0)?.version }).max() else { return keys }
        let current = keys.first { parts($0).map { $0.version == version && $0.service == asked.service } ?? false }
        return withdrawn(keys).union([current ?? "\(prefix)\(version):\(asked.service)"])
    }

    /// What an earlier build put on hold when the service changed, without
    /// noting which notice had been agreed to: so only what the first one
    /// named. `carried` fills in the service.
    static func resumed(_ keys: Set<String>, from first: Addition? = nil) -> Set<String> {
        isOn(keys) ? keys : keys.union(["\(prefix)\(first?.rawValue ?? 1):"])
    }

    /// Which notice was agreed to, for the user's other iPhones. nil when
    /// none was.
    static func version(in keys: Set<String>) -> Int? { keys.compactMap { parts($0)?.version }.max() }

    /// Agreed to that notice on another iPhone, or withdrawn with nil. `carried`
    /// fills in the service.
    static func agreed(_ keys: Set<String>, to version: Int?) -> Set<String> {
        withdrawn(keys).union(version.map { ["\(prefix)\($0):"] } ?? [])
    }

    static func isKnown(_ version: Int) -> Bool { (1...Self.version).contains(version) }

    /// The user turned it off.
    static func withdrawn(_ keys: Set<String>) -> Set<String> {
        keys.filter { !$0.hasPrefix(prefix) }
    }

    /// AI Assist was part of Smart Ranking. Who agreed to a notice that named
    /// any of it goes on with just that.
    static func assist(from keys: Set<String>) -> Set<String> {
        keys.filter { (parts($0)?.version ?? 0) >= Addition.rewriting.rawValue }
    }

    /// The first notice had no number.
    private static func parts(_ key: String) -> (version: Int, service: Substring)? {
        guard key.hasPrefix(prefix) else { return nil }
        let rest = key.dropFirst(prefix.count)
        guard let colon = rest.firstIndex(of: ":"), let version = Int(rest[..<colon]) else { return (1, rest) }
        return (version, rest[rest.index(after: colon)...])
    }

    /// The same address however it is written. Credentials and the query are
    /// left out: they may be secret and don't say who receives the text.
    static func normalized(_ baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased() else { return trimmed }
        let standardPort = scheme == "https" ? 443 : scheme == "http" ? 80 : nil
        let port = parts.port.flatMap { $0 == standardPort ? nil : ":\($0)" } ?? ""
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        return "\(scheme)://\(host)\(port)\(path)"
    }
}

/// What an earlier build turned off when the service changed, until the user
/// agreed again.
enum ConsentHold: String {
    case ranking = "smartRankingAwaitsConsent", assist = "aiAssistAwaitsConsent"

    /// Whether it had. True once.
    func take(from defaults: UserDefaults) -> Bool {
        defer { defaults.removeObject(forKey: rawValue) }
        return defaults.bool(forKey: rawValue)
    }
}

/// Dictation's agreement, kept as `asr:volcano` or `llm:deepseek:correction`.
/// It is to sending speech to the recognition service, and text to the text
/// model, whichever the user sets up.
enum DictationConsent {
    static func covers(_ agreed: Set<String>, _ asked: [String]) -> Bool {
        let agreed = Set(agreed.map(content))
        return asked.allSatisfy { agreed.contains(content($0)) }
    }

    /// What was agreed to, without to whom, such as `asr,llm:correction`.
    static func contents(of agreed: Set<String>) -> String {
        Set(TypingConsent.withdrawn(agreed).map { content($0).joined(separator: ":") }).sorted().joined(separator: ",")
    }

    /// The same agreement as keys again.
    static func keys(of contents: String) -> Set<String> {
        Set(contents.split(separator: ",").map { content in
            var parts = content.split(separator: ":", omittingEmptySubsequences: false)
            parts.insert("synced", at: 1)
            return parts.joined(separator: ":")
        })
    }

    /// What is sent, without to whom.
    private static func content(_ key: String) -> [Substring] {
        var parts = key.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count > 1 { parts.remove(at: 1) }
        return parts
    }
}
