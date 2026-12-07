import Foundation
import Security

enum SecretsStoreError: Error {
    case keychain(OSStatus)
    case decoding
}

final class SecretsStore {
    static let shared = SecretsStore()

    enum SecretKey: String, CaseIterable {
        /// The opt-in email captured during onboarding. Kept in the Keychain
        /// rather than plaintext UserDefaults so PII isn't world-readable.
        case userEmail
    }

    private let service: String

    init(service: String = Bundle.main.bundleIdentifier ?? "com.othershapes.olma") {
        self.service = service
    }

    /// Read a secret, distinguishing "no entry yet" (`nil`) from a Keychain
    /// access error (throws). Callers that care about integrity must use this
    /// rather than `string(for:)` so a locked or ACL-denied keychain doesn't
    /// masquerade as "value not present."
    func read(for key: SecretKey) throws -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data,
                  let value = String(data: data, encoding: .utf8) else {
                throw SecretsStoreError.decoding
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            throw SecretsStoreError.keychain(status)
        }
    }

    /// Lenient lookup that collapses errors and missing entries to the empty
    /// string. Suitable for non-critical secrets where absence is fine. Where
    /// integrity matters use `read(for:)` instead.
    func string(for key: SecretKey) -> String {
        (try? read(for: key)) ?? ""
    }

    func setString(_ value: String, for key: SecretKey) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            delete(key)
            return
        }

        let data = Data(trimmed.utf8)
        var query = baseQuery(for: key)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            query.merge(attributes) { _, new in new }
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            if addStatus != errSecSuccess {
                SecureLogger.error("Failed to store secret in Keychain", metadata: ["status": "\(addStatus)"])
            }
        } else if updateStatus != errSecSuccess {
            SecureLogger.error("Failed to update secret in Keychain", metadata: ["status": "\(updateStatus)"])
        }
    }

    func delete(_ key: SecretKey) {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            SecureLogger.error("Failed to delete secret from Keychain", metadata: ["status": "\(status)"])
        }
    }

    private func baseQuery(for key: SecretKey) -> [String: Any] {
        // File-based (login) keychain. We deliberately do NOT opt into the
        // data-protection keychain (`kSecUseDataProtectionKeychain`): on macOS
        // that requires a `keychain-access-groups` entitlement, which is a
        // *restricted* entitlement AMFI only honours when the app embeds a
        // matching provisioning profile. Without one, every `SecItemAdd` failed
        // with errSecMissingEntitlement (-34018), so secrets silently never
        // persisted across launches. The file-based keychain
        // needs no entitlement for a non-sandboxed Developer ID app (verified
        // with an app-faithful signed probe: Developer ID + hardened runtime +
        // these exact entitlements → SecItemAdd/CopyMatching both succeed).
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
    }
}
