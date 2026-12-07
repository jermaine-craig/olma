import AppKit
import Foundation
import SwiftUI
import FluidAudio
import KeyboardShortcuts

enum OnboardingShortcutOption: String, CaseIterable {
    case keyCombination
}

class OnboardingViewModel: ObservableObject {
    @Published var useAsianAutocorrect: Bool {
        didSet {
            AppPreferences.shared.useAsianAutocorrect = useAsianAutocorrect
        }
    }

    @Published var selectedShortcut: OnboardingShortcutOption {
        didSet {
            AppPreferences.shared.modifierOnlyHotkey = ModifierKey.none.rawValue
            NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
        }
    }

    @Published var unifiedModels: [OnboardingUnifiedModel] = []
    @Published var selectedModelId: UUID?
    @Published var isDownloading: Bool = false
    @Published var downloadProgress: Double = 0.0
    @Published var downloadingModelName: String?

    // Step-driven onboarding state
    @Published var email: String = ""
    @Published var pasteAtCursor: Bool {
        didSet { AppPreferences.shared.pasteResultText = pasteAtCursor }
    }
    @Published var soundCuesEnabled: Bool {
        didSet { AppPreferences.shared.soundCuesEnabled = soundCuesEnabled }
    }
    @Published var defaultModeKey: String {
        didSet { AppPreferences.shared.selectedModeKey = defaultModeKey }
    }

    private var downloadTask: Task<Void, Error>?

    init() {
        self.useAsianAutocorrect = AppPreferences.shared.useAsianAutocorrect
        self.pasteAtCursor = AppPreferences.shared.pasteResultText
        self.soundCuesEnabled = AppPreferences.shared.soundCuesEnabled
        self.defaultModeKey = AppPreferences.shared.selectedModeKey

        self.selectedShortcut = .keyCombination

        initializeUnifiedModels()
    }

    func initializeUnifiedModels() {
        unifiedModels = OnboardingUnifiedModels.availableModels.map { model in
            var updatedModel = model
            updatedModel.isDownloaded = isFluidAudioModelDownloaded()
            return updatedModel
        }

        if selectedModelId == nil, let firstDownloaded = unifiedModels.first(where: { $0.isDownloaded }) {
            selectedModelId = firstDownloaded.id
        }
    }

    func isFluidAudioModelDownloaded() -> Bool {
        let asrVersion: AsrModelVersion = .v3
        let cacheDirectory = AsrModels.defaultCacheDirectory(for: asrVersion)
        return AsrModels.modelsExist(at: cacheDirectory, version: asrVersion)
    }

    var canContinue: Bool {
        guard let selectedId = selectedModelId else { return false }
        return unifiedModels.contains { $0.id == selectedId && $0.isDownloaded }
    }

    func selectModel(_ model: OnboardingUnifiedModel) {
        selectedModelId = model.id
        AppPreferences.shared.selectedEngine = "fluidaudio"
        AppPreferences.shared.fluidAudioModelVersion = model.version
    }

    @MainActor
    func downloadModel(_ model: OnboardingUnifiedModel) async throws {
        guard !isDownloading else { return }

        isDownloading = true
        downloadingModelName = model.name
        downloadProgress = 0.0

        if let index = unifiedModels.firstIndex(where: { $0.id == model.id }) {
            unifiedModels[index].downloadProgress = 0.0
        }

        try await downloadParakeetModel(model: model)
    }

    @MainActor
    private func downloadParakeetModel(model: OnboardingUnifiedModel) async throws {
        var wasCancelled = false

        downloadTask = Task {
            do {
                let asrVersion: AsrModelVersion = .v3

                guard !Task.isCancelled else {
                    await MainActor.run {
                        self.isDownloading = false
                        self.downloadingModelName = nil
                        self.downloadProgress = 0.0
                        if let index = self.unifiedModels.firstIndex(where: { $0.id == model.id }) {
                            self.unifiedModels[index].downloadProgress = 0.0
                        }
                    }
                    throw CancellationError()
                }

                let models = try await AsrModels.downloadAndLoad(version: asrVersion)

                guard !Task.isCancelled else {
                    await MainActor.run {
                        self.isDownloading = false
                        self.downloadingModelName = nil
                        self.downloadProgress = 0.0
                        if let index = self.unifiedModels.firstIndex(where: { $0.id == model.id }) {
                            self.unifiedModels[index].downloadProgress = 0.0
                        }
                    }
                    throw CancellationError()
                }

                let manager = AsrManager(config: .default)
                try await manager.initialize(models: models)

                await MainActor.run {
                    if let index = unifiedModels.firstIndex(where: { $0.id == model.id }) {
                        unifiedModels[index].isDownloaded = true
                        unifiedModels[index].downloadProgress = 1.0
                    }
                    selectModel(model)
                    isDownloading = false
                    downloadingModelName = nil
                    downloadProgress = 1.0
                }
            } catch is CancellationError {
                wasCancelled = true
                await MainActor.run {
                    isDownloading = false
                    downloadingModelName = nil
                    downloadProgress = 0.0
                    if let index = unifiedModels.firstIndex(where: { $0.id == model.id }) {
                        unifiedModels[index].downloadProgress = 0.0
                    }
                }
            } catch {
                if Task.isCancelled {
                    wasCancelled = true
                    await MainActor.run {
                        isDownloading = false
                        downloadingModelName = nil
                        downloadProgress = 0.0
                        if let index = unifiedModels.firstIndex(where: { $0.id == model.id }) {
                            unifiedModels[index].downloadProgress = 0.0
                        }
                    }
                } else {
                    await MainActor.run {
                        isDownloading = false
                        downloadingModelName = nil
                        downloadProgress = 0.0
                        if let index = unifiedModels.firstIndex(where: { $0.id == model.id }) {
                            unifiedModels[index].downloadProgress = 0.0
                        }
                    }
                    throw error
                }
            }
        }

        do {
            try await downloadTask?.value
        } catch is CancellationError {
            wasCancelled = true
        } catch {
            if !wasCancelled {
                throw error
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        if let modelName = downloadingModelName,
           let index = unifiedModels.firstIndex(where: { $0.name == modelName }) {
            unifiedModels[index].downloadProgress = 0.0
        }
        isDownloading = false
        downloadingModelName = nil
        downloadProgress = 0.0
    }
}

struct OnboardingView: View {
    @StateObject private var viewModel = OnboardingViewModel()
    @StateObject private var permissionsManager = PermissionsManager()
    @EnvironmentObject private var appState: AppState
    @State private var currentStep: Int = 0
    @AppStorage("appearanceMode") private var appearanceModeRaw: String = "system"

    private let totalSteps = 7

    var body: some View {
        ZStack {
            Color.olmaWarmCream
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                Group {
                    switch currentStep {
                    case 0: OnboardingWelcomeStep(onContinue: goNext)
                    case 1: OnboardingEmailStep(viewModel: viewModel, onContinue: goNext)
                    case 2: OnboardingShortcutStep(viewModel: viewModel, onContinue: goNext)
                    case 3: OnboardingPermissionsStep(permissionsManager: permissionsManager, onContinue: goNext)
                    case 4: OnboardingEngineStep(viewModel: viewModel, onContinue: goNext)
                    case 5: OnboardingModesStep(viewModel: viewModel, onContinue: goNext)
                    case 6: OnboardingPreferencesStep(viewModel: viewModel, onContinue: complete)
                    default: EmptyView()
                    }
                }
                .id(currentStep)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .trailing)),
                    removal: .opacity.combined(with: .move(edge: .leading))
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: 540)
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme((AppearanceMode(rawValue: appearanceModeRaw) ?? .system).colorScheme)
        .olmaFontSmoothing()
    }

    private var topBar: some View {
        HStack {
            // Back button (hidden on first/last steps)
            Button {
                goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.olmaWarmInk.opacity(0.55))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(currentStep == 0 ? 0 : 1)
            .disabled(currentStep == 0)
            .accessibilityLabel("Back")
            .accessibilityHidden(currentStep == 0)

            Spacer()

            HStack(spacing: 7) {
                ForEach(0..<totalSteps, id: \.self) { i in
                    Capsule()
                        .fill(i == currentStep
                              ? Color.olmaWarmInk.opacity(0.85)
                              : Color.olmaWarmInk.opacity(0.18))
                        .frame(width: i == currentStep ? 18 : 6, height: 6)
                        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: currentStep)
                }
            }

            Spacer()

            Color.clear.frame(width: 28, height: 28)
        }
        .padding(.top, 24)
        .padding(.bottom, 16)
    }

    private func goNext() {
        // Drop first responder so any focused field/recorder doesn't fight the transition.
        NSApp.keyWindow?.makeFirstResponder(nil)
        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
            currentStep = min(currentStep + 1, totalSteps - 1)
        }
    }

    private func goBack() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
            currentStep = max(currentStep - 1, 0)
        }
    }

    private func complete() {
        appState.hasCompletedOnboarding = true
        // The launch-time prewarm in ServiceContainer is gated on
        // hasCompletedOnboarding, so a brand-new user never primes the engine.
        // Kick it off here now that onboarding is done. Fire-and-forget:
        // prewarm() → loadEngine() returns immediately (loads on a detached task),
        // so this never blocks leaving onboarding. Surfaces the warm-up banner and,
        // once loaded, flips isEngineReady true so the first transcribe reads
        // "Transcribing" instead of "Warming up Olma…".
        TranscriptionService.shared.prewarm()
    }
}

// MARK: - Step views

private struct OnboardingWelcomeStep: View {
    let onContinue: () -> Void

    var body: some View {
        OnboardingStepLayout(
            title: "Welcome to Olma",
            subtitle: "Speak. We'll write.",
            showsLogo: true,
            logoSize: 61,        // 15% smaller than the old 72pt hero mark
            logoOpacity: 1.0,    // full-strength brand mark on the first screen
            logoBottomGap: 18,   // breathing room between the logo and the title
            buttonTitle: "Get started",
            onButtonTap: onContinue
        ) {
            EmptyView()
        }
    }
}

/// Pure decision for what the email step should do when the user taps Continue.
/// Extracted so the branching is unit-testable without launching the app.
enum OnboardingEmailDecision: Equatable {
    /// Empty field — email is optional, so just advance.
    case proceed
    /// Valid address — subscribe (with this trimmed email) and advance.
    case subscribeAndProceed(email: String)
    /// Non-empty but malformed — show the inline error and stay on the step.
    case showError

    /// Format check: non-empty local part, single @, and a TLD with at least one character.
    static func isValidEmail(_ email: String) -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }

    /// Decision made when the user taps Continue with the given email text.
    static func onContinue(email: String) -> OnboardingEmailDecision {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return .proceed
        } else if isValidEmail(trimmed) {
            return .subscribeAndProceed(email: trimmed)
        } else {
            return .showError
        }
    }
}

private struct OnboardingEmailStep: View {
    @ObservedObject var viewModel: OnboardingViewModel
    let onContinue: () -> Void

    @FocusState private var isFocused: Bool

    /// Only shown after the user taps Continue with a non-empty, malformed email
    /// — never while they're still typing. Cleared whenever the field changes.
    @State private var showEmailError = false

    /// Opt-in: store the email and subscribe it to the mailing list (best-effort,
    /// fire-and-forget), then advance. The email is optional, so an empty field
    /// just advances; a valid one subscribes; a non-empty malformed one surfaces
    /// the inline error and stays on the step so the user can fix or clear it.
    private func submitAndContinue() {
        switch OnboardingEmailDecision.onContinue(email: viewModel.email) {
        case .proceed:
            onContinue()
        case .subscribeAndProceed(let email):
            SecretsStore.shared.setString(email, for: .userEmail)
            Task { await MailingListService.subscribe(email: email) }
            onContinue()
        case .showError:
            showEmailError = true
        }
    }

    var body: some View {
        OnboardingStepLayout(
            title: "Stay in the loop",
            subtitle: "Get an occasional email when we ship something new. Totally optional.",
            showsLogo: true,
            logoOpacity: 1.0,    // full-strength mark, not the faded default
            buttonTitle: "Continue",
            // Optional step — the primary button must never be a dead end.
            // submitAndContinue() subscribes only when the email is valid and
            // otherwise just advances, so it's always safe to enable.
            isButtonEnabled: true,
            onButtonTap: submitAndContinue
        ) {
            VStack(spacing: 14) {
                TextField("you@example.com", text: $viewModel.email)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .foregroundColor(.olmaWarmInk)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.olmaWarmInk.opacity(0.04))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.olmaWarmInk.opacity(0.12), lineWidth: 1)
                    }
                    .focused($isFocused)
                    .onChange(of: viewModel.email) { _, _ in
                        // Editing the field clears any error we showed on Continue.
                        showEmailError = false
                    }
                    .onSubmit {
                        submitAndContinue()
                    }

                if showEmailError {
                    Text("That doesn't look like an email — fix it to subscribe, or just continue.")
                        .font(.system(size: 12))
                        .foregroundColor(.olmaWarmInk.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .transition(.opacity)
                }

                Button(action: onContinue) {
                    Text("Skip for now")
                        .font(.system(size: 13))
                        .foregroundColor(.olmaWarmInk.opacity(0.55))
                        .underline()
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { isFocused = true }
        }
    }
}

private struct OnboardingShortcutStep: View {
    @ObservedObject var viewModel: OnboardingViewModel
    let onContinue: () -> Void
    @State private var conflictWarning: String?

    var body: some View {
        OnboardingStepLayout(
            title: "Pick your shortcut",
            subtitle: "Press the key combination you'd like to use. Default is ⌥ + S. Change it any time in Settings.",
            buttonTitle: "Continue",
            onButtonTap: {
                // If the user cleared the recorder (×), restore the ⌥S default so they
                // don't finish onboarding with no recording shortcut at all.
                if KeyboardShortcuts.getShortcut(for: .toggleRecord) == nil {
                    KeyboardShortcuts.reset(.toggleRecord)
                    NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
                }
                onContinue()
            }
        ) {
            VStack(spacing: 10) {
                OnboardingTableCard {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Recording shortcut")
                                .font(.system(size: 14))
                                .foregroundColor(.olmaWarmInk)

                            Text("Click below, then press your preferred keys.")
                                .font(.system(size: 13))
                                .foregroundColor(.olmaWarmInk.opacity(0.55))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        KeyboardShortcuts.Recorder("", name: .toggleRecord, onChange: { _ in
                            updateConflictWarning()
                            // Force ShortcutManager to re-register the global hotkey when
                            // the user records a new value (the library doesn't post anything).
                            NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
                        })
                            .controlSize(.regular)
                    }
                    .padding(.vertical, 18)
                    .frame(minHeight: 56)
                }

                if let warning = conflictWarning {
                    Text(warning)
                        .font(.system(size: 12))
                        .foregroundColor(.red.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onAppear {
            // Always use key-combination mode — the modifier-only path is no longer offered.
            AppPreferences.shared.modifierOnlyHotkey = ModifierKey.none.rawValue
            NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
            viewModel.selectedShortcut = .keyCombination
            updateConflictWarning()
        }
    }

    /// Tiny system-shortcut blacklist so we can warn (but not block) the user from
    /// recording a binding that would shadow Spotlight/Mission Control/etc.
    private static let conflictMessages: [(cocoa: String, label: String)] = [
        ("⌘Space", "Spotlight"),
        ("⌃Space", "Input source switch"),
        ("⌘⇥", "App switcher"),
        ("⌘⌥⎋", "Force Quit"),
        ("⌃↑", "Mission Control"),
        ("⌃↓", "App Exposé")
    ]

    private func updateConflictWarning() {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: .toggleRecord) else {
            conflictWarning = nil
            return
        }
        let description = shortcut.description
        if let match = Self.conflictMessages.first(where: { description.contains($0.cocoa) }) {
            conflictWarning = "Heads up, this combination is used by macOS \(match.label) and may not work everywhere."
        } else {
            conflictWarning = nil
        }
    }
}

private struct OnboardingPermissionsStep: View {
    @ObservedObject var permissionsManager: PermissionsManager
    let onContinue: () -> Void

    var body: some View {
        OnboardingStepLayout(
            title: "Give Olma the access it needs",
            subtitle: "Microphone, so it can hear you. Accessibility, so it can drop your text straight into whichever app you're using.",
            buttonTitle: (permissionsManager.isMicrophonePermissionGranted && permissionsManager.isAccessibilityPermissionGranted) ? "Continue" : "Continue anyway",
            onButtonTap: onContinue
        ) {
            OnboardingTableCard {
                OnboardingPermissionRow(
                    title: "Microphone",
                    subtitle: "So Olma can hear what you say.",
                    isGranted: permissionsManager.isMicrophonePermissionGranted,
                    action: { permissionsManager.requestMicrophonePermissionOrOpenSystemPreferences() }
                )
                Divider().opacity(0.3)
                OnboardingPermissionRow(
                    title: "Accessibility",
                    subtitle: "So Olma can drop your text into the app you're using.",
                    isGranted: permissionsManager.isAccessibilityPermissionGranted,
                    action: { permissionsManager.requestAccessibilityPermissionOrOpenSystemPreferences() }
                )
            }
        }
    }
}

private struct OnboardingEngineStep: View {
    @ObservedObject var viewModel: OnboardingViewModel
    let onContinue: () -> Void

    @ObservedObject private var downloader = ModelDownloadService.shared

    private var sizeLabel: String { "Download speech model (~460 MB)" }

    private var buttonTitle: String {
        switch downloader.phase {
        case .idle:        return sizeLabel
        case .downloading, .finishing: return "Continue"   // skip-ahead lives in content; button continues
        case .ready:       return "Continue"
        case .failed:      return "Try again"
        }
    }

    private var isButtonEnabled: Bool {
        switch downloader.phase {
        case .idle, .ready, .failed: return true
        case .downloading, .finishing: return true   // allowed to continue while it runs
        }
    }

    var body: some View {
        OnboardingStepLayout(
            title: "Getting Olma ready",
            subtitle: "Olma turns what you say into text using a speech model that runs entirely on your Mac. Your audio is never sent to a server.",
            buttonTitle: buttonTitle,
            isButtonEnabled: isButtonEnabled,
            onButtonTap: {
                switch downloader.phase {
                case .idle:
                    downloader.startIfNeeded()
                case .failed:
                    downloader.retry()
                case .downloading, .finishing, .ready:
                    onContinue()
                }
            }
        ) {
            VStack(spacing: 14) {
                switch downloader.phase {
                case .idle:
                    Text("About 460 MB. You can keep going while it downloads.")
                        .font(.system(size: 12))
                        .foregroundColor(.olmaWarmInk.opacity(0.55))

                case .downloading:
                    VStack(spacing: 8) {
                        ProgressView(value: downloader.progress)
                            .progressViewStyle(.linear)
                            .frame(width: 280)
                            .tint(.olmaWarmInk)
                        Text("Downloading… \(Int(downloader.progress * 100))%")
                            .font(.system(size: 12))
                            .foregroundColor(.olmaWarmInk.opacity(0.55))
                    }

                case .finishing:
                    VStack(spacing: 8) {
                        ProgressView(value: 0.99)
                            .progressViewStyle(.linear)
                            .frame(width: 280)
                            .tint(.olmaWarmInk)
                        Text("Finishing setup, this can take a moment…")
                            .font(.system(size: 12))
                            .foregroundColor(.olmaWarmInk.opacity(0.55))
                    }

                case .ready:
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        Text("Ready").font(.system(size: 13, weight: .medium))
                    }
                    .foregroundColor(.olmaWarmInk.opacity(0.6))

                case .failed(let message):
                    VStack(spacing: 10) {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundColor(.red.opacity(0.7))
                            .multilineTextAlignment(.center)

                        // Don't trap a user on flaky Wi-Fi: let them skip ahead.
                        // The model downloads on first record via ModelDownloadBanner.
                        Button(action: onContinue) {
                            Text("Set up later")
                                .font(.system(size: 13))
                                .foregroundColor(.olmaWarmInk.opacity(0.55))
                                .underline()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct OnboardingModesStep: View {
    @ObservedObject var viewModel: OnboardingViewModel
    @ObservedObject private var aiAvailability = AppleIntelligenceAvailabilityModel.shared
    let onContinue: () -> Void

    var body: some View {
        OnboardingStepLayout(
            title: "Pick a default style",
            subtitle: "Modes change how Olma writes for you: friendly chats, polished emails, plain notes, and so on. Pick one to start with; you can switch any time.",
            buttonTitle: "Continue",
            onButtonTap: onContinue
        ) {
            OnboardingTableCard {
                let modes = ModeStore.shared.modes
                ForEach(Array(modes.enumerated()), id: \.element.id) { idx, mode in
                    let gate = mode.availabilityGate(aiAvailability.availability)
                    OnboardingSelectableRow(
                        title: mode.name,
                        subtitle: mode.description ?? "",
                        isSelected: viewModel.defaultModeKey == mode.key,
                        requirementNote: gate.reason
                            ?? (mode.requiresAppleIntelligence ? "Requires Apple Intelligence" : nil),
                        isDisabled: { if case .blockedDisabled = gate { return true }; return false }(),
                        action: {
                            switch gate {
                            case .selectable:
                                viewModel.defaultModeKey = mode.key
                            case .blockedActionable:
                                // Don't pick it; nudge to enable Apple Intelligence.
                                AppleIntelligencePresenter.shared.present(aiAvailability.availability)
                            case .blockedDisabled:
                                break
                            }
                        }
                    )
                    if idx < modes.count - 1 {
                        Divider().opacity(0.3)
                    }
                }
            }
        }
    }
}

private struct OnboardingPreferencesStep: View {
    @ObservedObject var viewModel: OnboardingViewModel
    let onContinue: () -> Void

    var body: some View {
        OnboardingStepLayout(
            title: "A few last choices",
            subtitle: "Good defaults to get you going. Change any of these later in Settings.",
            buttonTitle: "Get started",
            onButtonTap: onContinue
        ) {
            OnboardingTableCard {
                OnboardingToggleRow(
                    title: "Paste into the app",
                    subtitle: "Drop dictated text straight into wherever you're typing, instead of just copying it.",
                    isOn: $viewModel.pasteAtCursor
                )
                Divider().opacity(0.3)
                OnboardingToggleRow(
                    title: "Sound cues",
                    subtitle: "Tiny sounds when recording starts, stops, and finishes.",
                    isOn: $viewModel.soundCuesEnabled
                )
            }
        }
    }
}

// MARK: - Reusable bits

private struct OnboardingPrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.olmaWarmCream)
                .padding(.horizontal, 32)
                .padding(.vertical, 12)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.olmaWarmInk)
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// Shared frame for every onboarding step: title at the top, content centred, primary
/// button pinned at the bottom. Edit this single layout to restyle every step at once.
private struct OnboardingStepLayout<Content: View>: View {
    let title: String
    let subtitle: String
    var showsLogo: Bool = false
    var logoSize: CGFloat = 26
    var logoOpacity: Double = 0.55
    var logoBottomGap: CGFloat = 0
    let buttonTitle: String
    var isButtonEnabled: Bool = true
    let onButtonTap: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            OnboardingStepHeader(
                title: title,
                subtitle: subtitle,
                showsLogo: showsLogo,
                logoSize: logoSize,
                logoOpacity: logoOpacity,
                logoBottomGap: logoBottomGap
            )
            .padding(.bottom, 32)

            content()

            Spacer()

            OnboardingPrimaryButton(title: buttonTitle, action: onButtonTap)
                .opacity(isButtonEnabled ? 1 : 0.4)
                .disabled(!isButtonEnabled)
                .padding(.bottom, 56)
        }
    }
}

/// Wraps divider-separated rows in a rounded card with a faint border so they read as a table.
private struct OnboardingTableCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(.horizontal, 18)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.olmaWarmInk.opacity(0.10), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct OnboardingStepHeader: View {
    let title: String
    let subtitle: String
    var showsLogo: Bool = false
    var logoSize: CGFloat = 26
    var logoOpacity: Double = 0.55
    /// Extra spacing below the logo, on top of the stack's own gap — lets the
    /// welcome step give its hero logo room to breathe above the title.
    var logoBottomGap: CGFloat = 0

    var body: some View {
        VStack(spacing: 14) {
            if showsLogo {
                OlmaLogoMark(color: .olmaWarmInk.opacity(logoOpacity), size: logoSize)
                    .padding(.bottom, logoBottomGap)
            }

            Text(title)
                .font(.custom("Maitree", size: 28))
                .foregroundColor(.olmaWarmInk)
                .tracking(-0.3)
                .multilineTextAlignment(.center)

            Text(subtitle)
                .font(.system(size: 14))
                .foregroundColor(.olmaWarmInk.opacity(0.55))
                .lineSpacing(5)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Row matching the in-app Modes panel: title + subtitle on the left, a bordered
/// checkbox on the right. Divider-separated, no card background.
private struct OnboardingSelectableRow: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    /// Mirrors the in-app Modes list: a note under the description such as
    /// "Requires Apple Intelligence" or, when the model can't run, the
    /// actionable reason ("Turn on Apple Intelligence" / "Not available on this Mac").
    var requirementNote: String? = nil
    /// Greyed + not selectable (this Mac can't run Apple Intelligence).
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14))
                        .foregroundColor(.olmaWarmInk)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundColor(.olmaWarmInk.opacity(0.55))
                            .lineSpacing(1.5)
                    }

                    if let requirementNote {
                        Text(requirementNote)
                            .font(.system(size: 13))
                            .foregroundColor(.olmaWarmInk.opacity(0.45))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !isDisabled {
                    OnboardingCheckbox(isSelected: isSelected)
                }
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDisabled ? 0.45 : 1.0)
        .animation(.easeInOut(duration: 0.18), value: isSelected)
    }
}

private struct OnboardingCheckbox: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.olmaWarmInk.opacity(isSelected ? 0 : 0.35), lineWidth: 1.2)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSelected ? Color.olmaWarmInk : Color.clear)
                }
                .frame(width: 18, height: 18)

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.olmaWarmCream)
            }
        }
    }
}

private struct OnboardingPermissionRow: View {
    let title: String
    let subtitle: String
    let isGranted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(.olmaWarmInk)

                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(.olmaWarmInk.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isGranted {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Granted")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundColor(.olmaWarmInk.opacity(0.55))
            } else {
                Button(action: action) {
                    Text("Grant access")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.olmaWarmCream)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.olmaWarmInk)
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 16)
    }
}

private struct OnboardingToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(.olmaWarmInk)

                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(.olmaWarmInk.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            OlmaToggle(isOn: $isOn, accessibilityLabel: title)
        }
        .padding(.vertical, 14)
    }
}

