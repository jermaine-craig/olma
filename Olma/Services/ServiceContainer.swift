import AVFoundation
import Foundation

/// Single typed registry of app-wide services and a centralised startup path.
///
/// The accessors resolve to the existing `.shared` singletons, so adopting the
/// container is a non-breaking step. The value is in having one file that
/// enumerates every service, one place that runs startup, and a seam future
/// tests can override.
@MainActor
final class ServiceContainer {
    static let shared = ServiceContainer()
    private init() {}

    let events = EventBus()

    var appPreferences: AppPreferences { .shared }
    var secretsStore: SecretsStore { .shared }
    var microphone: MicrophoneService { .shared }
    var modeStore: ModeStore { .shared }
    var audioRecorder: AudioRecorder { .shared }
    var transcription: TranscriptionService { .shared }
    var recordingStore: RecordingStore { .shared }
    var outputProcessor: OutputProcessor { .shared }
    var llmRewrite: LLMRewriteService { .shared }
    var shortcutManager: ShortcutManager { .shared }
    var indicatorWindow: IndicatorWindowManager { .shared }

    private var didBootstrap = false

    /// Synchronous early-touch run from `OlmaApp.init()` before first paint.
    /// Force-instantiates services whose constructors must run before user
    /// interaction (hotkeys, microphone device list, dictation modes).
    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        _ = shortcutManager
        _ = microphone
        _ = modeStore
    }

    /// Post-launch prewarm called from `applicationDidFinishLaunching`.
    /// Pre-decodes sound buffers and, after a short delay, primes the audio
    /// recorder and transcription engine so the first hotkey hit has zero
    /// cold-start cost.
    func prewarmAfterLaunch() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            // We don't need the granted/denied bool here, but PermissionsManager
            // does — post a notification so the home banner clears the moment the
            // user dismisses the prompt instead of waiting for the 5s poll.
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .permissionsMayHaveChanged, object: nil)
                }
            }
        }
        audioRecorder.prewarmSoundCues()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.audioRecorder.prewarm()
            guard self.appPreferences.hasCompletedOnboarding else { return }
            #if DEBUG
            // Cold-latency runs measure the first transcribe paying the model
            // load itself, so don't pre-load the engine here.
            if LatencySelfTest.shouldSkipAutoPrewarm { return }
            #endif
            Task { @MainActor in
                self.transcription.prewarm()
            }
        }
    }
}
