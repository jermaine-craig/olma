import Foundation

@propertyWrapper
struct UserDefault<T> {
    let key: String
    let defaultValue: T

    var wrappedValue: T {
        get { UserDefaults.standard.object(forKey: key) as? T ?? defaultValue }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

@propertyWrapper
struct OptionalUserDefault<T> {
    let key: String

    var wrappedValue: T? {
        get { UserDefaults.standard.object(forKey: key) as? T }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

final class AppPreferences {
    static let shared = AppPreferences()
    private init() {
        BundleIdentifierMigration.runIfNeeded()
        migrateSecretsFromUserDefaultsIfNeeded()
    }

    /// One-shot migration of legacy `UserDefaults` secret values into the
    /// Keychain. Used to run on every launch — five synchronous Keychain
    /// touches plus a UserDefaults scan, all on the main thread before first
    /// paint. Now gated by a single bool so we pay the cost exactly once.
    private static let didMigrateKey = "olma.didMigrateSecretsFromUserDefaults"

    private func migrateSecretsFromUserDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.didMigrateKey) { return }

        for key in SecretsStore.SecretKey.allCases {
            let defaultsKey = key.rawValue
            guard let legacyValue = defaults.string(forKey: defaultsKey),
                  !legacyValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                defaults.removeObject(forKey: defaultsKey)
                continue
            }

            let existingSecret = SecretsStore.shared.string(for: key)
            guard existingSecret.isEmpty else {
                defaults.removeObject(forKey: defaultsKey)
                continue
            }

            SecretsStore.shared.setString(legacyValue, for: key)
            defaults.removeObject(forKey: defaultsKey)
        }

        defaults.set(true, forKey: Self.didMigrateKey)
    }

    // Engine settings
    @UserDefault(key: "selectedEngine", defaultValue: "fluidaudio")
    var selectedEngine: String

    @UserDefault(key: "fluidAudioModelVersion", defaultValue: "v3")
    var fluidAudioModelVersion: String

    // When on, dictation is translated to English (on-device) before pasting.
    @UserDefault(key: "translateToEnglish", defaultValue: false)
    var translateToEnglish: Bool

    // Transcription settings
    @UserDefault(key: "initialPrompt", defaultValue: "")
    var initialPrompt: String

    @UserDefault(key: "soundCuesEnabled", defaultValue: true)
    var soundCuesEnabled: Bool

    @UserDefault(key: "pasteResultText", defaultValue: true)
    var pasteResultText: Bool

    @UserDefault(key: "indicatorSnapPosition", defaultValue: "top")
    var indicatorSnapPosition: String

    @UserDefault(key: "hasCompletedOnboarding", defaultValue: false)
    var hasCompletedOnboarding: Bool

    @UserDefault(key: "useAsianAutocorrect", defaultValue: true)
    var useAsianAutocorrect: Bool

    // Appearance (System / Light / Dark)
    @UserDefault(key: "appearanceMode", defaultValue: "system")
    var appearanceModeRaw: String

    var appearanceMode: AppearanceMode {
        get { AppearanceMode(rawValue: appearanceModeRaw) ?? .system }
        set { appearanceModeRaw = newValue.rawValue }
    }

    @OptionalUserDefault(key: "selectedMicrophoneData")
    var selectedMicrophoneData: Data?

    @UserDefault(key: "modifierOnlyHotkey", defaultValue: "none")
    var modifierOnlyHotkey: String

    @UserDefault(key: "holdToRecord", defaultValue: true)
    var holdToRecord: Bool

    @UserDefault(key: "selectedModeKey", defaultValue: "dictation")
    var selectedModeKey: String

    @UserDefault(key: "emailGreeting", defaultValue: "Hi")
    var emailGreeting: String

    @UserDefault(key: "emailSignoff", defaultValue: "")
    var emailSignoff: String

    @UserDefault(key: "recorderPillStyle", defaultValue: "default")
    var recorderPillStyle: String

    // True once `SandboxContainerMigration` has copied legacy data into the
    // App Sandbox container. Stays false on unsandboxed builds.
    @UserDefault(key: "didMigrateToSandbox", defaultValue: false)
    var didMigrateToSandbox: Bool

    // Set when `RecordingStore.openWithRecovery` had to quarantine a corrupt
    // SQLite file. UI can surface a one-time "we recovered your install" notice
    // and then clear the flag.
    @UserDefault(key: "didRecoverFromDatabaseCorruption", defaultValue: false)
    var didRecoverFromDatabaseCorruption: Bool

    @OptionalUserDefault(key: "lastDatabaseRecoveryAt")
    var lastDatabaseRecoveryAt: Date?

    @UserDefault(key: "replacementsJSON", defaultValue: "{}")
    private var replacementsJSON: String

    @UserDefault(key: "vocabularyJSON", defaultValue: "[]")
    private var vocabularyJSON: String

    // Decoded JSON cache. Every transcription used to redecode both blobs
    // (once each in OutputProcessor's vocab + replacement steps), allocating
    // a new dictionary / array each time. Cache lazily, invalidate on write.
    private var _cachedReplacements: [String: String]?
    private var _cachedVocabulary: [String]?

    var replacements: [String: String] {
        get {
            if let cached = _cachedReplacements { return cached }
            let decoded: [String: String]
            if let data = replacementsJSON.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([String: String].self, from: data) {
                decoded = parsed
            } else {
                decoded = [:]
            }
            _cachedReplacements = decoded
            return decoded
        }
        set {
            _cachedReplacements = newValue
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8) {
                replacementsJSON = json
            }
        }
    }

    var vocabulary: [String] {
        get {
            if let cached = _cachedVocabulary { return cached }
            let decoded: [String]
            if let data = vocabularyJSON.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([String].self, from: data) {
                decoded = parsed
            } else {
                decoded = []
            }
            _cachedVocabulary = decoded
            return decoded
        }
        set {
            _cachedVocabulary = newValue
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8) {
                vocabularyJSON = json
            }
        }
    }
}
