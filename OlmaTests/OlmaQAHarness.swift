import AVFoundation
import ApplicationServices
import AppKit
import XCTest
@testable import Olma

// MARK: - Fake transcription engine

/// Stands in for FluidAudio / OpenAI-Whisper during QA runs. Returns a scripted
/// transcript (the "spoken" words) for any audio file, so the harness can drive
/// the real transcribe → post-process → paste loop without a microphone, the
/// on-device model, or the network. Injected via
/// `TranscriptionService.installEngineForTesting`.
final class FakeTranscriptionEngine: TranscriptionEngine {
    var isModelLoaded = true
    let engineName = "qa-fake"
    var onProgressUpdate: ((Float) -> Void)?

    private let scripted: Result<String, Error>

    init(returning transcript: String) { scripted = .success(transcript) }
    init(throwing error: Error) { scripted = .failure(error) }

    func initialize() async throws {}

    func transcribeAudio(url: URL, settings: Settings) async throws -> String {
        onProgressUpdate?(1.0)
        switch scripted {
        case .success(let text): return text
        case .failure(let error): throw error
        }
    }

    func cancelTranscription() {}

    enum Failure: Error { case engineExploded }
}

// MARK: - Scenario model

/// One end-to-end QA scenario. Adding coverage for a feature is one entry in the
/// `OlmaQAScenarioTests.scenarios` array — that's the "run-every-build" harness.
///
/// The model captures a scripted utterance (what the user "said"), the app
/// configuration it runs under, and the exact text expected to land after the
/// full post-processing pipeline.
struct QAScenario {
    /// Human-readable name, surfaced in test output on pass/fail.
    let name: String
    /// What the (faked) engine returns — stands in for the user's speech.
    let spokenTranscript: String
    /// Mode key to run under (e.g. "dictation"). Drives post-processing.
    let modeKey: String
    /// Find/replace pairs seeded into preferences for this run.
    let replacements: [String: String]
    /// Vocabulary hints seeded into preferences for this run.
    let vocabulary: [String]
    /// Exact text expected after transcription + the full post-processing pipeline.
    let expectedOutput: String

    init(
        name: String,
        spoken: String,
        modeKey: String = "dictation",
        replacements: [String: String] = [:],
        vocabulary: [String] = [],
        expect: String
    ) {
        self.name = name
        self.spokenTranscript = spoken
        self.modeKey = modeKey
        self.replacements = replacements
        self.vocabulary = vocabulary
        self.expectedOutput = expect
    }
}

// MARK: - Harness

@MainActor
enum OlmaQAHarness {
    struct PipelineOutput {
        let rawTranscript: String
        let processedText: String
        let appliedSteps: [String]
        let failedSteps: [String]
    }

    /// Drives the real product loop for a scenario: install the scripted engine,
    /// run `TranscriptionService.transcribeAudio`, then the real `OutputProcessor`
    /// pipeline (vocabulary → replacements → llm → autocapitalize). Returns the
    /// raw and processed text plus which steps ran, for assertion.
    ///
    /// Callers must have applied the scenario's preferences first (see
    /// `PreferencesSnapshot.apply`).
    static func runPipeline(_ scenario: QAScenario, fixtureAudio: URL) async throws -> PipelineOutput {
        TranscriptionService.shared.installEngineForTesting(
            FakeTranscriptionEngine(returning: scenario.spokenTranscript)
        )
        let raw = try await TranscriptionService.shared.transcribeAudio(
            url: fixtureAudio, settings: Settings()
        )
        let result = await OutputProcessor.shared.processDetailed(raw, durationSeconds: 1.0)
        return PipelineOutput(
            rawTranscript: raw,
            processedText: result.text,
            appliedSteps: result.appliedSteps,
            failedSteps: result.failedSteps
        )
    }

    // MARK: Audio fixture

    /// A throwaway 0.5s silent 16 kHz mono WAV. The fake engine ignores its
    /// contents; it exists so `TranscriptionService` has a real file to probe for
    /// duration, exercising the same code path a real recording takes.
    static func makeSilentFixtureAudio() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("olma-qa-\(UUID().uuidString).wav")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
            throw NSError(domain: "OlmaQA", code: 1)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(8_000) // 0.5s
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw NSError(domain: "OlmaQA", code: 2)
        }
        buffer.frameLength = frames // zero-filled → silence
        try file.write(from: buffer)
        return url
    }
}

// MARK: - Preferences snapshot

/// Snapshots the slice of preferences the harness mutates so each scenario runs
/// in isolation and the user's real settings are restored afterwards. These
/// tests run against the live dev `UserDefaults`, so leaving state behind would
/// corrupt the running app's config.
@MainActor
struct PreferencesSnapshot {
    private let replacements: [String: String]
    private let vocabulary: [String]
    private let selectedEngine: String
    private let pasteResultText: Bool
    private let selectedModeKey: String

    init() {
        let prefs = AppPreferences.shared
        replacements = prefs.replacements
        vocabulary = prefs.vocabulary
        selectedEngine = prefs.selectedEngine
        pasteResultText = prefs.pasteResultText
        selectedModeKey = ModeStore.shared.selectedModeKey
    }

    /// Apply a scenario's configuration. Forces the on-device engine key so the
    /// installed fake engine matches and the cloud/API-key path is never taken.
    func apply(_ scenario: QAScenario) {
        let prefs = AppPreferences.shared
        prefs.selectedEngine = "fluidaudio"
        prefs.replacements = scenario.replacements
        prefs.vocabulary = scenario.vocabulary
        prefs.pasteResultText = true
        ModeStore.shared.selectedModeKey = scenario.modeKey
    }

    func restore() {
        let prefs = AppPreferences.shared
        prefs.replacements = replacements
        prefs.vocabulary = vocabulary
        prefs.selectedEngine = selectedEngine
        prefs.pasteResultText = pasteResultText
        ModeStore.shared.selectedModeKey = selectedModeKey
        TranscriptionService.shared.reloadEngine()
    }
}

// MARK: - TextEdit verification (real-field paste)

/// Minimal, self-contained accessibility read-back against TextEdit, for the one
/// scenario that goes all the way to a real field. The exhaustive
/// keyboard-layout paste matrix lives in `ClipboardUtilPasteIntegrationTests`;
/// this just confirms the *harness output* lands where a human would see it.
@MainActor
enum TextEditProbe {
    /// Launches (or reuses) TextEdit with a fresh focused document. Throws
    /// `XCTSkip` when Accessibility isn't granted or TextEdit can't be driven —
    /// so headless CI skips cleanly rather than failing.
    static func openFocusedDocument() throws -> NSRunningApplication {
        guard AXIsProcessTrusted() else {
            throw XCTSkip("Accessibility not granted — skipping real-field paste verification")
        }
        let workspace = NSWorkspace.shared
        for app in workspace.runningApplications where app.bundleIdentifier == "com.apple.TextEdit" {
            app.forceTerminate()
        }
        Thread.sleep(forTimeInterval: 0.4)

        guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            throw XCTSkip("TextEdit not found")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let semaphore = DispatchSemaphore(value: 0)
        var launched: NSRunningApplication?
        workspace.openApplication(at: url, configuration: config) { app, _ in
            launched = app
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 5.0)
        guard let app = launched else { throw XCTSkip("Failed to launch TextEdit") }
        Thread.sleep(forTimeInterval: 1.0)

        // Dismiss any open-panel, make a new document, focus the text area.
        app.activate()
        Thread.sleep(forTimeInterval: 0.3)
        sendKey(53) // esc
        Thread.sleep(forTimeInterval: 0.3)
        sendKey(45, flags: .maskCommand) // Cmd+N
        Thread.sleep(forTimeInterval: 0.8)
        focusTextArea(pid: app.processIdentifier)

        guard readValue(pid: app.processIdentifier) != nil else {
            throw XCTSkip("TextEdit text area not reachable via Accessibility in this session")
        }
        return app
    }

    static func readValue(pid: pid_t) -> String? {
        guard let textArea = textArea(pid: pid) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(textArea, kAXValueAttribute as CFString, &value) == .success,
              let string = value as? String else { return nil }
        return string
    }

    private static func focusTextArea(pid: pid_t) {
        guard let textArea = textArea(pid: pid) else { return }
        AXUIElementSetAttributeValue(textArea, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 0.3)
    }

    private static func textArea(pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement],
              let window = windows.first else { return nil }

        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXChildrenAttribute as CFString, &children) == .success,
              let windowChildren = children as? [AXUIElement] else { return nil }

        for child in windowChildren where role(of: child) == "AXScrollArea" {
            var areaChildren: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &areaChildren) == .success,
                  let scrollChildren = areaChildren as? [AXUIElement] else { continue }
            for candidate in scrollChildren where role(of: candidate) == "AXTextArea" {
                return candidate
            }
        }
        return nil
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func sendKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
