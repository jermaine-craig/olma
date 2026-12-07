import Foundation
import Security

/// One-shot migration of UserDefaults, Keychain entries, and Application
/// Support data from the legacy `com.kwanda.Olma` bundle identifier to the
/// current `com.othershapes.olma` identifier (rename happened when Olma's
/// publishing entity moved to Other Shapes Ltd under the new org Developer
/// account).
///
/// Runs at most once per machine, gated by `didMigrateBundleId` in the
/// new bundle's `UserDefaults.standard`. Must run BEFORE any service that
/// reads from UserDefaults / Keychain / Application Support — that means
/// before `AppPreferences.migrateSecretsFromUserDefaultsIfNeeded()` and
/// before `RecordingStore` opens its sqlite. The natural call site is
/// `AppPreferences.init()`.
///
/// Safe by design:
///   - No-op when `Bundle.main.bundleIdentifier` isn't the expected new ID
///     (covers test runners, scratch invocations, future renames).
///   - No-op when no legacy data exists (clean install on a fresh Mac).
///   - Never overwrites an entry that already exists at the destination.
///   - Failures don't flip the flag so the next launch retries cleanly.
enum BundleIdentifierMigration {
    private static let legacyBundleID = "com.kwanda.Olma"
    private static let currentBundleID = "com.othershapes.olma"
    private static let didMigrateKey = "olma.didMigrateBundleId"

    static func runIfNeeded() {
        guard Bundle.main.bundleIdentifier == currentBundleID else {
            // Running under a different identity (tests, scratch, future
            // rename). Nothing to do.
            return
        }

        let defaults = UserDefaults.standard
        if defaults.bool(forKey: didMigrateKey) { return }

        var anyMigrated = false
        var anyFailed = false

        if migrateUserDefaults() { anyMigrated = true } else if userDefaultsCopyFailed { anyFailed = true }
        if migrateApplicationSupport() { anyMigrated = true } else if appSupportCopyFailed { anyFailed = true }
        if migrateKeychain() { anyMigrated = true } else if keychainCopyFailed { anyFailed = true }

        if anyFailed {
            // Leave the flag unset so the next launch retries the failing
            // parts. The successful copies are idempotent (we don't clobber
            // existing destination entries).
            SecureLogger.error(
                "Bundle-ID migration encountered errors; will retry on next launch",
                metadata: ["any_migrated": "\(anyMigrated)"]
            )
            return
        }

        defaults.set(true, forKey: didMigrateKey)
        SecureLogger.info(
            "Bundle-ID migration complete",
            metadata: ["any_migrated": "\(anyMigrated)"]
        )
    }

    // MARK: - UserDefaults

    private static var userDefaultsCopyFailed = false

    private static func migrateUserDefaults() -> Bool {
        guard let legacy = UserDefaults(suiteName: legacyBundleID) else {
            return false
        }
        let legacyDict = legacy.persistentDomain(forName: legacyBundleID) ?? [:]
        if legacyDict.isEmpty { return false }

        let defaults = UserDefaults.standard
        for (key, value) in legacyDict {
            if defaults.object(forKey: key) != nil { continue }
            defaults.set(value, forKey: key)
        }
        return true
    }

    // MARK: - Application Support directory

    private static var appSupportCopyFailed = false

    private static func migrateApplicationSupport() -> Bool {
        let fm = FileManager.default
        guard let appSupport = try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) else { return false }

        let legacyDir = appSupport.appendingPathComponent(legacyBundleID)
        let currentDir = appSupport.appendingPathComponent(currentBundleID)

        guard fm.fileExists(atPath: legacyDir.path) else { return false }

        do {
            try fm.createDirectory(at: currentDir, withIntermediateDirectories: true)
            let contents = try fm.contentsOfDirectory(at: legacyDir, includingPropertiesForKeys: nil)
            for item in contents {
                let dest = currentDir.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: dest.path) { continue }
                try fm.copyItem(at: item, to: dest)
            }
            return true
        } catch {
            appSupportCopyFailed = true
            SecureLogger.error(
                "Failed to copy legacy Application Support directory",
                metadata: ["error": error.localizedDescription]
            )
            return false
        }
    }

    // MARK: - Keychain

    private static var keychainCopyFailed = false

    private static func migrateKeychain() -> Bool {
        let legacyItems = readKeychainItems(forService: legacyBundleID)
        if legacyItems.isEmpty { return false }

        var anyWritten = false
        for item in legacyItems {
            if keychainEntryExists(service: currentBundleID, account: item.account) {
                continue
            }
            if writeKeychainItem(service: currentBundleID, account: item.account, data: item.data) {
                anyWritten = true
            } else {
                keychainCopyFailed = true
            }
        }
        return anyWritten
    }

    private struct LegacyKeychainItem {
        let account: String
        let data: Data
    }

    private static func readKeychainItems(forService service: String) -> [LegacyKeychainItem] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            if status != errSecItemNotFound {
                keychainCopyFailed = true
                SecureLogger.error(
                    "Failed to read legacy Keychain items",
                    metadata: ["status": "\(status)"]
                )
            }
            return []
        }

        return items.compactMap { dict in
            guard let account = dict[kSecAttrAccount as String] as? String,
                  let data = dict[kSecValueData as String] as? Data else {
                return nil
            }
            return LegacyKeychainItem(account: account, data: data)
        }
    }

    private static func keychainEntryExists(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    private static func writeKeychainItem(service: String, account: String, data: Data) -> Bool {
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecSuccess { return true }

        SecureLogger.error(
            "Failed to copy Keychain item into new service",
            metadata: ["status": "\(status)", "account": account]
        )
        return false
    }
}
