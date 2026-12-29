import CryptoKit
import Foundation
import Security

/// The keys that synced data is sealed with. They travel through iCloud
/// Keychain, which is end-to-end encrypted, and are never in the files.
protocol SyncKeyStore: Sendable {
    /// By ID. Throws while they can't be read.
    func all() throws -> [String: SymmetricKey]
    func add(_ key: SymmetricKey, id: String) throws
    func removeAll() throws
}

/// Data that only the user's iPhones can open. What is around it is readable,
/// and can't be changed without that showing.
struct SyncEnvelope: Codable {
    static let version = 2
    static let maxBytes = 30_000_000

    enum Failure: Error {
        case damaged
        /// Written by a version of the app that this one doesn't know.
        case newer
        /// From a development build, which didn't seal anything.
        case unsealed
        /// Its key isn't on this iPhone, or not yet.
        case locked(SyncEnvelope)
    }

    var format: String
    var version = Self.version
    var device: String
    var savedAt: Date
    /// The ID of the key, not the key.
    var key: String
    /// The `SyncDeletion` there was when this iPhone began to sync.
    var deletion: String?
    private var sealed: Data

    private var context: Data {
        let moment = Int64((savedAt.timeIntervalSinceReferenceDate * 1_000).rounded())
        return Data([format, "\(version)", device, "\(moment)", key, deletion ?? ""].joined(separator: "\n").utf8)
    }

    init<Content: Encodable>(_ content: Content, format: String, device: String, savedAt: Date, deletion: String? = nil, with key: (id: String, key: SymmetricKey)) throws {
        (self.format, self.device, self.savedAt, self.key, self.deletion, sealed) = (format, device, savedAt, key.id, deletion, Data())
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let box = try AES.GCM.seal(encoder.encode(content), using: key.key, authenticating: context).combined else { throw Failure.damaged }
        sealed = box
    }

    init(_ data: Data, format: String) throws {
        struct Header: Decodable {
            var format: String
            var version: Int
        }
        guard data.count <= Self.maxBytes, let header = try? JSONDecoder().decode(Header.self, from: data), header.format == format else { throw Failure.damaged }
        guard header.version <= Self.version else { throw Failure.newer }
        guard header.version == Self.version else { throw Failure.unsealed }
        guard let envelope = try? JSONDecoder().decode(Self.self, from: data) else { throw Failure.damaged }
        self = envelope
    }

    func open<Content: Decodable>(_ type: Content.Type, with keys: [String: SymmetricKey]) throws -> Content {
        guard let key = keys[key] else { throw Failure.locked(self) }
        guard let box = try? AES.GCM.SealedBox(combined: sealed), let data = try? AES.GCM.open(box, using: key, authenticating: context),
              let content = try? JSONDecoder().decode(type, from: data)
        else { throw Failure.damaged }
        return content
    }
}

/// iCloud Keychain, for the keys.
struct SyncKeychain: SyncKeyStore {
    private static let service = "com.type4me.ios.sync"

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrSynchronizable: true]
    }

    func all() throws -> [String: SymmetricKey] {
        var request = query
        request[kSecReturnData] = true
        request[kSecReturnAttributes] = true
        request[kSecMatchLimit] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let items = result as? [[CFString: Any]] else { throw Self.error(status) }
        let keys = items.compactMap { item -> (String, SymmetricKey)? in
            guard let id = item[kSecAttrAccount] as? String, let data = item[kSecValueData] as? Data, data.count == 32 else { return nil }
            return (id, SymmetricKey(data: data))
        }
        return Dictionary(keys, uniquingKeysWith: { first, _ in first })
    }

    func add(_ key: SymmetricKey, id: String) throws {
        var item = query
        item[kSecAttrAccount] = id
        item[kSecValueData] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        item[kSecAttrLabel] = "Type4Me Sync"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    func removeAll() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    fileprivate static func error(_ status: OSStatus) -> Error { NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
}

/// What this iPhone's file is called. Outlives the app, so that installing it
/// again doesn't leave a file behind that nobody looks after.
enum SyncDevice {
    static func id() throws -> String {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "com.type4me.ios.sync-device", kSecAttrAccount: "device",
        ]
        var request = query
        request[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let id = String(data: data, encoding: .utf8), UUID(uuidString: id) != nil { return id }
        guard status == errSecItemNotFound else { throw SyncKeychain.error(status) }
        let id = UUID().uuidString.lowercased()
        var item = query
        item[kSecValueData] = Data(id.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw SyncKeychain.error(added) }
        return id
    }
}
