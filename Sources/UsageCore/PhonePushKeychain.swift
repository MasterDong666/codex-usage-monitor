import Foundation
import Security

/// macOS login Keychain, off the main actor. One non-synchronizing item stores
/// both fields atomically. Never fall back to preferences or files.
public actor PhonePushKeychain {
    private struct Record: Codable {
        let address: String
        let secret: String
    }

    private let service = (Bundle.main.bundleIdentifier ?? "org.codexradar.community.monitor.unbundled") + ".phone-push"

    public init() {}

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "worker",
            kSecAttrSynchronizable as String: false
        ]
    }

    public func load() throws -> PhonePairing? {
        var read = query
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let record = try? JSONDecoder().decode(Record.self, from: data),
              let pairing = try? PhonePairing(address: record.address, secret: record.secret)
        else { throw PhonePushError.keychain }
        return pairing
    }

    public func save(_ pairing: PhonePairing) throws {
        let record = Record(address: pairing.address, secret: pairing.secret)
        let data = try JSONEncoder().encode(record)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Codex Radar · Worker"
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // Another process may have paired this Mac while a request was in flight.
            guard try load()?.address == pairing.address else { throw PhonePushError.originConflict }
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw PhonePushError.keychain }
    }

    public func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PhonePushError.keychain }
    }
}
