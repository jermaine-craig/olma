import AppKit
import Foundation

@MainActor
final class ModeStore: ObservableObject {
    static let shared = ModeStore()

    @Published private(set) var modes: [DictationMode] = []
    @Published var selectedModeKey: String {
        didSet {
            AppPreferences.shared.selectedModeKey = selectedModeKey
        }
    }

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        selectedModeKey = AppPreferences.shared.selectedModeKey
        ensureDirectories()
        migrateLegacyVoiceModelID()
        loadModes()
    }

    var selectedMode: DictationMode {
        modes.first(where: { $0.key == selectedModeKey }) ?? modes.first ?? DictationMode.defaults[0]
    }

    static var storageRoot: URL {
        let fm = FileManager.default
        let applicationSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let bundleID = Bundle.main.bundleIdentifier ?? "com.othershapes.olma"
        return applicationSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("ModeStore", isDirectory: true)
    }

    static var modesDirectory: URL {
        storageRoot.appendingPathComponent("modes", isDirectory: true)
    }

    static var settingsDirectory: URL {
        storageRoot.appendingPathComponent("settings", isDirectory: true)
    }

    func selectMode(_ key: String) {
        guard let target = modes.first(where: { $0.key == key }) else { return }
        // Don't switch to a rewriting mode while the on-device model can't run it:
        // the rewrite would silently be skipped, so the mode wouldn't do what its
        // name promises. Nudge the user to enable Apple Intelligence when that's
        // actionable; for ineligible devices the picker already shows it disabled.
        // The selection stays on the current mode until the model is available.
        if target.requiresAppleIntelligence, !OnDeviceRewriteAvailability.current.isAvailable {
            AppleIntelligencePresenter.shared.promptIfUnavailable(for: target)
            return
        }
        selectedModeKey = key
    }

    func updateMode(_ mode: DictationMode) {
        if let index = modes.firstIndex(where: { $0.key == mode.key }) {
            modes[index] = mode
        }
        saveMode(mode)
    }

    func revealModesFolder() {
        NSWorkspace.shared.open(Self.modesDirectory)
    }

    private func ensureDirectories() {
        try? SecureDirectory.create(at: Self.modesDirectory, excludeFromBackup: false)
        try? SecureDirectory.create(at: Self.settingsDirectory, excludeFromBackup: false)
    }

    private func loadModes() {
        // Read user-edited JSON first; only seed defaults that don't already exist on disk
        // so a custom dictation.json survives across launches.
        //
        // A malformed JSON file (hand-edit gone wrong) used to be silently
        // skipped — and then `saveMode(defaultMode)` below would overwrite it
        // with the bundled default, losing the user's edits with no warning.
        // Now we quarantine the broken file to `<name>.broken-<ts>.json` so it
        // can be diffed/restored, and only then reseed the default.
        var loaded: [String: DictationMode] = [:]
        let fm = FileManager.default
        if let urls = try? fm.contentsOfDirectory(at: Self.modesDirectory, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" }) {
            for url in urls {
                guard let data = try? Data(contentsOf: url) else { continue }
                if let mode = try? decoder.decode(DictationMode.self, from: data) {
                    loaded[mode.key] = mode
                } else {
                    Self.quarantineCorruptModeFile(at: url)
                }
            }
        }

        var resolved: [DictationMode] = []
        for defaultMode in DictationMode.defaults {
            if let userMode = loaded[defaultMode.key] {
                resolved.append(userMode)
            } else {
                resolved.append(defaultMode)
                saveMode(defaultMode)
            }
            loaded.removeValue(forKey: defaultMode.key)
        }
        // Append any user-defined modes that aren't in defaults so custom modes survive.
        resolved.append(contentsOf: loaded.values)
        modes = resolved

        if selectedModeKey == "message" {
            selectedModeKey = "email"
        }

        if selectedModeKey == "tweet" || selectedModeKey == "linkedin" {
            selectedModeKey = "dictation"
        }

        if !modes.contains(where: { $0.key == selectedModeKey }) {
            selectedModeKey = modes.first?.key ?? DictationMode.defaults[0].key
        }
    }

    private func saveMode(_ mode: DictationMode) {
        let url = Self.modesDirectory.appendingPathComponent("\(mode.key).json")
        guard let data = try? encoder.encode(mode) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// One-shot rewrite of the legacy `voiceModelID` value. Older builds wrote
    /// `"local-whisper"` into every mode JSON, but the on-device engine is
    /// FluidAudio/Parakeet, not Whisper. New installs already seed the correct
    /// `"local-parakeet"`; this fixes the value in mode files already on disk so
    /// the user-visible, shareable JSON names the real engine.
    ///
    /// Idempotent (only rewrites files still holding the old value) and
    /// malformed-safe (an unreadable or undecodable file is skipped, never
    /// crashed on or corrupted — it stays untouched for the load loop to
    /// quarantine).
    private func migrateLegacyVoiceModelID() {
        Self.migrateLegacyVoiceModelID(in: Self.modesDirectory, decoder: decoder, encoder: encoder)
    }

    nonisolated static func migrateLegacyVoiceModelID(in directory: URL, decoder: JSONDecoder, encoder: JSONEncoder) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" }) else { return }

        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  var mode = try? decoder.decode(DictationMode.self, from: data),
                  mode.voiceModelID == "local-whisper" else { continue }
            mode.voiceModelID = "local-parakeet"
            guard let rewritten = try? encoder.encode(mode) else { continue }
            try? rewritten.write(to: url, options: .atomic)
        }
    }

    /// A mode JSON we couldn't decode is renamed (not deleted) so the user can
    /// diff it against the reseeded default to recover their edits.
    private static func quarantineCorruptModeFile(at url: URL) {
        let fm = FileManager.default
        let timestamp = Int(Date().timeIntervalSince1970)
        let baseName = url.deletingPathExtension().lastPathComponent
        let quarantined = url
            .deletingLastPathComponent()
            .appendingPathComponent("\(baseName).broken-\(timestamp).json")
        do {
            try fm.moveItem(at: url, to: quarantined)
            SecureLogger.error(
                "Quarantined malformed mode JSON",
                metadata: ["original": url.lastPathComponent, "quarantined": quarantined.lastPathComponent]
            )
        } catch {
            SecureLogger.error(
                "Could not quarantine malformed mode JSON",
                metadata: ["file": url.lastPathComponent, "error": error.localizedDescription]
            )
        }
    }
}
