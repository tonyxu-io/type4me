import Foundation
import Security
import Type4MeTransferCore

/// The speech services and the text models, synced from the Mac or entered on
/// the iPhone. One of each is active; the others are kept so Settings can
/// switch between them without typing keys again. Secrets live in this
/// device's Keychain, where the keyboard can't read them. While the keyboard
/// dictates by itself, `KeyboardSetupMirror` gives it a copy of the active
/// ones. iCloud Sync takes them to the user's other iPhones, sealed.
enum ConfigStore {
    enum Kind: String {
        case asr, llm

        var profilesAccount: String { rawValue + ".profiles" }
    }

    private static let service = "com.type4me.ios.endpoints"
    private static let metaKey = "importMeta"

    struct ImportMeta: Codable, Equatable {
        var sourceName: String?
        var importedAt: Date
        /// Last time a service was edited by hand on this iPhone.
        var editedAt: Date?
    }

    /// What to take from a synced payload. Everything by default.
    struct ImportSelection: Equatable {
        /// Providers of the speech services to keep.
        var asrs: Set<String>
        /// Becomes the active speech service; must be one of `asrs`.
        var activeASR: String?
        /// Providers of the text models to keep.
        var llms: Set<String>
        /// Becomes the active text model; must be one of `llms`.
        var activeLLM: String?
        var modes: Set<String>
        var hotwords: Bool
        var snippets: Bool
        var textOutput: Bool

        init(all payload: Type4MeTransferPayload) {
            asrs = Set(payload.allASRs.map(\.provider))
            activeASR = payload.allASRs.first?.provider
            llms = Set(payload.allLLMs.map(\.provider))
            activeLLM = payload.allLLMs.first?.provider
            modes = Set((payload.modes ?? []).map(\.id))
            hotwords = !(payload.hotwords ?? []).isEmpty
            snippets = !(payload.snippets ?? []).isEmpty
            textOutput = payload.textOutput != nil
        }

        var isEmpty: Bool { asrs.isEmpty && llms.isEmpty && modes.isEmpty && !hotwords && !snippets && !textOutput }
    }

    static func save(_ payload: Type4MeTransferPayload) throws {
        try save(payload, selection: ImportSelection(all: payload))
    }

    /// Applies the services part of a sync. Modes go through `ModeLibrary`,
    /// vocabulary through `VocabularyStore`.
    static func save(_ payload: Type4MeTransferPayload, selection: ImportSelection) throws {
        let asrs = payload.allASRs.filter { selection.asrs.contains($0.provider) }
        try saveProfiles(asrs, active: selection.activeASR, kind: .asr)
        let llms = payload.allLLMs.filter { selection.llms.contains($0.provider) }
        try saveProfiles(llms, active: selection.activeLLM, kind: .llm)
        if !asrs.isEmpty || !llms.isEmpty {
            let meta = ImportMeta(sourceName: payload.sourceName, importedAt: Date())
            UserDefaults.standard.set(try JSONEncoder().encode(meta), forKey: metaKey)
        }
        refreshSharedFlags()
    }

    private static func saveProfiles(_ endpoints: [Type4MeTransferPayload.Endpoint], active: String?, kind: Kind) throws {
        for endpoint in endpoints { try upsertProfile(endpoint, kind: kind) }
        if let first = endpoints.first(where: { $0.provider == active }) ?? endpoints.first {
            try saveEndpoint(first, account: kind.rawValue)
        }
    }

    /// Saves one service entered in Settings, leaving the other kind alone.
    static func save(_ endpoint: Type4MeTransferPayload.Endpoint, as kind: Kind) throws {
        try upsertProfile(endpoint, kind: kind)
        try saveEndpoint(endpoint, account: kind.rawValue)
        var meta = self.meta ?? ImportMeta(sourceName: nil, importedAt: Date())
        meta.editedAt = Date()
        UserDefaults.standard.set(try JSONEncoder().encode(meta), forKey: metaKey)
        refreshSharedFlags()
    }

    static func remove(_ kind: Kind) {
        if let active = active(kind), let profiles = try? readProfiles(kind) {
            let rest = profiles.filter { $0.provider != active.provider }
            try? saveData(JSONEncoder().encode(rest), account: kind.profilesAccount)
        }
        SecItemDelete(query(account: kind.rawValue) as CFDictionary)
        if asr == nil, llm == nil { UserDefaults.standard.removeObject(forKey: metaKey) }
        refreshSharedFlags()
    }

    static var asr: Type4MeTransferPayload.Endpoint? { active(.asr) }
    static var llm: Type4MeTransferPayload.Endpoint? { active(.llm) }

    static func active(_ kind: Kind) -> Type4MeTransferPayload.Endpoint? {
        (try? read(kind)) ?? nil
    }

    /// nil when there is none. Throws when that can't be told, as before the
    /// first unlock after a restart.
    static func read(_ kind: Kind) throws -> Type4MeTransferPayload.Endpoint? {
        var request = query(account: kind.rawValue)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try JSONDecoder().decode(Type4MeTransferPayload.Endpoint.self, from: data)
    }

    // MARK: - Profiles

    /// Every service of a kind kept on this iPhone, one per provider.
    static func profiles(_ kind: Kind) -> [Type4MeTransferPayload.Endpoint] {
        (try? readProfiles(kind)) ?? active(kind).map { [$0] } ?? []
    }

    /// Throws when they can't be read, as saving then would lose them.
    static func readProfiles(_ kind: Kind) throws -> [Type4MeTransferPayload.Endpoint] {
        var request = query(account: kind.profilesAccount)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        // From before there were several.
        if status == errSecItemNotFound { return try read(kind).map { [$0] } ?? [] }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try JSONDecoder().decode([Type4MeTransferPayload.Endpoint].self, from: data)
    }

    static var llmProfiles: [Type4MeTransferPayload.Endpoint] { profiles(.llm) }

    static func profile(for provider: String, kind: Kind = .llm) -> Type4MeTransferPayload.Endpoint? {
        profiles(kind).first { $0.provider == provider }
    }

    private static func upsertProfile(_ endpoint: Type4MeTransferPayload.Endpoint, kind: Kind) throws {
        var profiles = try readProfiles(kind).filter { $0.provider != endpoint.provider }
        profiles.append(endpoint)
        try saveData(JSONEncoder().encode(profiles), account: kind.profilesAccount)
    }

    // MARK: - iCloud Sync

    static func syncedServices() throws -> [SyncService] {
        try [Kind.asr, .llm].flatMap { kind in try readProfiles(kind).map { SyncService(kind: kind.rawValue, endpoint: $0) } }
    }

    /// Takes over the services the user's iPhones agree on. The active one goes
    /// with its profile, and changes with it.
    static func replaceServices(_ services: [SyncService]) throws {
        for kind in [Kind.asr, .llm] {
            let profiles = services.filter { $0.kind == kind.rawValue }.map(\.endpoint)
            let active = try read(kind)
            try saveData(JSONEncoder().encode(profiles), account: kind.profilesAccount)
            guard let active else { continue }
            if let current = profiles.first(where: { $0.provider == active.provider }) {
                if current != active { try saveEndpoint(current, account: kind.rawValue) }
            } else {
                SecItemDelete(query(account: kind.rawValue) as CFDictionary)
            }
        }
    }

    /// The provider in use, or empty.
    static func activeProvider(_ kind: Kind) throws -> String { try read(kind)?.provider ?? "" }

    /// Leaves it as it is when that service isn't here.
    static func activate(_ provider: String, _ kind: Kind) throws {
        guard !provider.isEmpty else {
            SecItemDelete(query(account: kind.rawValue) as CFDictionary)
            return
        }
        if let profile = try readProfiles(kind).first(where: { $0.provider == provider }) { try saveEndpoint(profile, account: kind.rawValue) }
    }

    static var meta: ImportMeta? {
        guard let data = UserDefaults.standard.data(forKey: metaKey) else { return nil }
        return try? JSONDecoder().decode(ImportMeta.self, from: data)
    }

    static func clearAll() {
        for account in ["asr", "llm", Kind.asr.profilesAccount, Kind.llm.profilesAccount] {
            SecItemDelete(query(account: account) as CFDictionary)
        }
        UserDefaults.standard.removeObject(forKey: metaKey)
        refreshSharedFlags()
    }

    /// Mirrors "is anything configured" into the App Group so the keyboard
    /// can grey out modes that need the text model, and brings the
    /// keyboard's copy of the services up to date.
    static func refreshSharedFlags() {
        SharedSettings.asrConfigured = asr.flatMap { PhoneASR.config(for: $0) } != nil
        SharedSettings.llmConfigured = llm.flatMap(LLMEndpointConfig.init(endpoint:)) != nil
        AIConsent.carryTypingConsent()
        Task { @MainActor in KeyboardSetupMirror.refresh() }
    }

    // MARK: - Keychain

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func saveEndpoint(_ endpoint: Type4MeTransferPayload.Endpoint, account: String) throws {
        try saveData(JSONEncoder().encode(endpoint), account: account)
    }

    private static func saveData(_ data: Data, account: String) throws {
        SecItemDelete(query(account: account) as CFDictionary)
        var item = query(account: account)
        item[kSecValueData as String] = data
        // Readable while the phone is locked after first unlock, so a
        // dictation started from the lock screen keyboard still works.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}

/// Display names for provider IDs that arrive from the Mac, from the same
/// provider enums the Mac uses.
enum ProviderNames {
    static func asr(_ id: String) -> String { PhoneASR.name(id) }

    static func llm(_ id: String) -> String {
        LLMProvider(rawValue: id)?.displayName ?? id
    }
}
