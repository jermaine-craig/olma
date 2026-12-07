import AppKit
import Combine
import Foundation
import KeyboardShortcuts
import SwiftUI
import FluidAudio

@MainActor
class SettingsViewModel: ObservableObject {
    @Published var selectedEngine: String {
        didSet {
            AppPreferences.shared.selectedEngine = selectedEngine
            Task { @MainActor in
                TranscriptionService.shared.reloadEngine()
            }
        }
    }

    @Published var fluidAudioModelVersion: String {
        didSet {
            AppPreferences.shared.fluidAudioModelVersion = fluidAudioModelVersion
            if selectedEngine == "fluidaudio" {
                Task { @MainActor in
                    TranscriptionService.shared.reloadEngine()
                }
            }
        }
    }

    @Published var initialPrompt: String {
        didSet { AppPreferences.shared.initialPrompt = initialPrompt }
    }

    @Published var soundCuesEnabled: Bool {
        didSet { AppPreferences.shared.soundCuesEnabled = soundCuesEnabled }
    }

    @Published var pasteResultText: Bool {
        didSet { AppPreferences.shared.pasteResultText = pasteResultText }
    }

    @Published var translateToEnglish: Bool {
        didSet {
            AppPreferences.shared.translateToEnglish = translateToEnglish
            NotificationCenter.default.post(name: .appPreferencesTranslateChanged, object: nil)
        }
    }

    @Published var useAsianAutocorrect: Bool {
        didSet { AppPreferences.shared.useAsianAutocorrect = useAsianAutocorrect }
    }

    @Published var modifierOnlyHotkey: ModifierKey {
        didSet {
            AppPreferences.shared.modifierOnlyHotkey = modifierOnlyHotkey.rawValue
            NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
        }
    }

    @Published var holdToRecord: Bool {
        didSet { AppPreferences.shared.holdToRecord = holdToRecord }
    }

    @Published var selectedModeKey: String {
        didSet { ModeStore.shared.selectMode(selectedModeKey) }
    }

    private var modeStoreCancellable: AnyCancellable?
    private var translateObserver: AnyCancellable?

    @Published var emailGreeting: String {
        didSet { AppPreferences.shared.emailGreeting = emailGreeting }
    }

    @Published var emailSignoff: String {
        didSet { AppPreferences.shared.emailSignoff = emailSignoff }
    }

    @Published var recorderPillStyle: String {
        didSet { AppPreferences.shared.recorderPillStyle = recorderPillStyle }
    }

    @Published var indicatorSnapPosition: String {
        didSet { AppPreferences.shared.indicatorSnapPosition = indicatorSnapPosition }
    }

    @Published var replacementsText: String {
        didSet {
            AppPreferences.shared.replacements = Self.parseReplacements(replacementsText)
        }
    }

    @Published var vocabularyText: String {
        didSet {
            AppPreferences.shared.vocabulary = vocabularyText
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
    }

    init() {
        let prefs = AppPreferences.shared
        self.selectedEngine = prefs.selectedEngine
        self.fluidAudioModelVersion = prefs.fluidAudioModelVersion
        self.initialPrompt = prefs.initialPrompt
        self.soundCuesEnabled = prefs.soundCuesEnabled
        self.pasteResultText = prefs.pasteResultText
        self.translateToEnglish = prefs.translateToEnglish
        self.useAsianAutocorrect = prefs.useAsianAutocorrect
        self.modifierOnlyHotkey = ModifierKey(rawValue: prefs.modifierOnlyHotkey) ?? .none
        self.holdToRecord = prefs.holdToRecord
        self.selectedModeKey = prefs.selectedModeKey
        self.emailGreeting = prefs.emailGreeting
        self.emailSignoff = prefs.emailSignoff
        self.recorderPillStyle = prefs.recorderPillStyle
        let persistedSnap = prefs.indicatorSnapPosition
        let normalisedSnap = (persistedSnap == "top" || persistedSnap == "bottom") ? persistedSnap : "top"
        if normalisedSnap != persistedSnap {
            prefs.indicatorSnapPosition = normalisedSnap
        }
        self.indicatorSnapPosition = normalisedSnap
        self.replacementsText = Self.formatReplacements(prefs.replacements)
        self.vocabularyText = prefs.vocabulary.joined(separator: "\n")

        // Mirror ModeStore changes (e.g. from the header pill) back into this view-model
        // so the Preferences pane stays in sync. Guarded against the didSet feedback loop
        // by an equality check before assignment.
        modeStoreCancellable = ModeStore.shared.$selectedModeKey
            .receive(on: RunLoop.main)
            .sink { [weak self] key in
                guard let self, self.selectedModeKey != key else { return }
                self.selectedModeKey = key
            }

        // Mirror translate toggles made from the menu-bar item back into this
        // view-model so the Settings toggle stays in sync. Equality-guarded.
        translateObserver = NotificationCenter.default.publisher(for: .appPreferencesTranslateChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let pref = AppPreferences.shared.translateToEnglish
                if self.translateToEnglish != pref { self.translateToEnglish = pref }
            }
    }

    static func formatReplacements(_ replacements: [String: String]) -> String {
        replacements
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { "\($0.key) => \($0.value)" }
            .joined(separator: "\n")
    }

    static func parseReplacements(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.components(separatedBy: "=>")
            guard parts.count >= 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = parts.dropFirst().joined(separator: "=>").trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                result[key] = value
            }
        }
        return result
    }
}

struct Settings {
    var initialPrompt: String
    var useAsianAutocorrect: Bool

    init() {
        let prefs = AppPreferences.shared
        self.useAsianAutocorrect = prefs.useAsianAutocorrect

        let userPrompt = prefs.initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let vocabTerms = prefs.vocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let vocabString = vocabTerms.isEmpty ? "" : vocabTerms.joined(separator: ", ")

        if userPrompt.isEmpty {
            self.initialPrompt = vocabString
        } else if vocabString.isEmpty {
            self.initialPrompt = userPrompt
        } else {
            self.initialPrompt = "\(userPrompt)\n\(vocabString)"
        }
    }
}

struct OnboardingUnifiedModel: Identifiable {
    let id = UUID()
    let name: String
    var isDownloaded: Bool
    let description: String
    let version: String
    var downloadProgress: Double = 0.0
}

struct OnboardingUnifiedModels {
    static let availableModels = [
        OnboardingUnifiedModel(
            name: "Parakeet v3",
            isDownloaded: false,
            description: "Fastest processing and accurate",
            version: "v3"
        )
    ]
}
