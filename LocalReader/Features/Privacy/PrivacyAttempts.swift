import Foundation
import Security

/// Only a failure counter and a deadline. Never store the unlock input here.
struct PrivacyAttempts {
    struct State: Codable {
        var failures = 0
        var deadline = Date.distantPast
    }

    let account: String
    let fallback: URL

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecUseDataProtectionKeychain as String: true,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "LocalReader") + ".privacy.attempts",
         kSecAttrAccount as String: account]
    }

    func load() throws -> State {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return try JSONDecoder().decode(State.self, from: data)
        }
        guard status == errSecItemNotFound || status == errSecMissingEntitlement else {
            throw PrivacyError.unavailable
        }
        if FileManager.default.fileExists(atPath: fallback.path) {
            return try JSONDecoder().decode(State.self, from: Data(contentsOf: fallback))
        }
        return State()
    }

    func save(_ state: State) throws {
        let bytes = try JSONEncoder().encode(state)
        let update = [kSecValueData as String: bytes]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var record = query
            record[kSecValueData as String] = bytes
            record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(record as CFDictionary, nil)
        }
        // Locally signed Catalyst builds may lack a Keychain access group.
        if status == errSecMissingEntitlement {
            try bytes.write(to: fallback, options: [.atomic, .completeFileProtection])
        } else if status != errSecSuccess {
            throw PrivacyError.unavailable
        }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(status) else {
            throw PrivacyError.unavailable
        }
        if FileManager.default.fileExists(atPath: fallback.path) {
            try FileManager.default.removeItem(at: fallback)
        }
    }
}
