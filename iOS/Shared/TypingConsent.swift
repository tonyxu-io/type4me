import Foundation

/// What the user agreed to when letting a text model see what they type: this
/// service at this address. A new key or model there is the same recipient; a
/// new address isn't.
///
/// The number in a key says which notice was agreed to. An earlier one still
/// stands, for what it named and nothing more: see `Addition`.
enum TypingConsent {
    private static let prefix = "typing:"
    private static let version = 7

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

    /// Ends agreement to every service but this one, so that going back to an
    /// earlier one asks again. Only another service does that: with none found,
    /// nothing says that the user changed anything.
    static func pruned(_ keys: Set<String>, for recipient: Recipient) -> Set<String> {
        guard case .service = recipient else { return keys }
        let standing = standing(in: keys, for: recipient)
        return withdrawn(keys).union(standing.map { [$0] } ?? [])
    }

    /// Whether `pruned` ends agreement although the user only went to another
    /// service. They should hear of that: nothing is sent there until they
    /// agree, but they never asked for it to stop.
    static func isLeftBehind(_ keys: Set<String>, by recipient: Recipient) -> Bool {
        guard case .service = recipient else { return false }
        return keys.contains { parts($0) != nil } && standing(in: keys, for: recipient) == nil
    }

    /// The user turned it off, or removed the service.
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
