import Foundation
import Security
import Type4MeTransferCore

/// Everything the keyboard needs to dictate without the app: a copy of the
/// active services and the vocabulary. The app writes it, and only while
/// "Record in Keyboard" is on and the user has agreed to these services.
struct KeyboardSetup: Codable, Equatable {
    var asr: Type4MeTransferPayload.Endpoint
    var llm: Type4MeTransferPayload.Endpoint?
    var hotwords: [String] = []
    var snippets: [Type4MeTransferPayload.Snippet] = []
    var textOutput: Type4MeTransferPayload.TextOutput
    /// The per-install ID some services want, the same as in the app.
    var asrUID: String

    /// nil means the keyboard gets no copy, and loses the one it has.
    static func allowed(
        enabled: Bool, consented: Bool, asr: Type4MeTransferPayload.Endpoint?,
        build: (Type4MeTransferPayload.Endpoint) -> KeyboardSetup
    ) -> KeyboardSetup? {
        guard enabled, consented, let asr, PhoneASR.config(for: asr) != nil else { return nil }
        return build(asr)
    }

    func containsHotword(_ word: String) -> Bool {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return hotwords.contains { $0.lowercased() == key }
    }
}

/// What the keyboard gets from the app: `dictation` while it dictates by
/// itself, `ranking` while the text model may see what is typed, be it to
/// order candidates or for AI Assist.
enum KeyboardSetupStore {
    static let dictation = KeyboardKeychainItem<KeyboardSetup>(account: "setup")
    static let ranking = KeyboardKeychainItem<Type4MeTransferPayload.Endpoint>(account: "ranking")

    /// What the text model may be asked, each with its own agreement.
    enum Use {
        case ranking, assist

        var consent: String? {
            switch self {
            case .ranking: return SharedSettings.keyboardRankingConsent
            case .assist: return SharedSettings.keyboardAssistConsent
            }
        }
    }

    /// The text model, for each use only while the user's agreement to this
    /// very service stands. The copy alone doesn't prove that: deleting it can
    /// fail. Reads the Keychain once.
    static var agreed: (ranking: LLMEndpointConfig?, assist: LLMEndpointConfig?) {
        guard Use.ranking.consent != nil || Use.assist.consent != nil,
              let config = ranking.load().flatMap(LLMEndpointConfig.init(endpoint:)) else { return (nil, nil) }
        return (stillAgreed(to: config, for: .ranking) ? config : nil, stillAgreed(to: config, for: .assist) ? config : nil)
    }

    /// AI Assist could send more than the user agreed to.
    static var needsNewAssistAgreement: Bool {
        Use.assist.consent.map(TypingConsent.isOutdated) ?? false
    }

    /// Cheap enough to ask before every question: no Keychain.
    static func stillAgreed(to config: LLMEndpointConfig, for use: Use, _ addition: TypingConsent.Addition? = nil) -> Bool {
        TypingConsent.allows(use.consent, config.typingConsentKey, addition)
    }
}

/// One Keychain item, so the keys never sit in a plain file. An App Group
/// also works as a Keychain access group, which is how the keyboard can read
/// it without another entitlement.
struct KeyboardKeychainItem<Value: Codable & Equatable> {
    let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.type4me.ios.keyboard-setup",
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: SharedContainer.appGroupID,
        ]
    }

    /// nil only when there is none. Throws when that can't be told.
    func read() throws -> Value? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        // Emptied by `remove`.
        return data.isEmpty ? nil : try JSONDecoder().decode(Value.self, from: data)
    }

    func load() -> Value? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            if status != errSecItemNotFound {
                SharedLog.add(L("读不到键盘的服务配置（\(status)）", "Couldn't read the keyboard's setup (\(status))"))
            }
            return nil
        }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    @discardableResult
    func save(_ value: Value) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            SharedLog.add(L("键盘的服务配置没存上（\(status)）", "Couldn't save the keyboard's setup (\(status))"))
        }
        return status == errSecSuccess
    }

    func remove() {
        let status = SecItemDelete(query as CFDictionary)
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        // At least leave nothing in it that can be used.
        let emptied = SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data()] as CFDictionary)
        SharedLog.add(L(
            "键盘的服务配置没删掉（\(status)），改为清空（\(emptied)）",
            "Couldn't delete the keyboard's setup (\(status)); emptied it instead (\(emptied))"
        ))
    }
}
