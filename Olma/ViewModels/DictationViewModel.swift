import AppKit
import Combine
import Foundation
import SwiftUI

enum RecordingState {
    case idle
    case connecting
    case recording
    case decoding
    case transcribing
    case formatting
    case done
    case busy
    case tooShort
    /// The recording held long enough but contained no speech (silence, a muted
    /// mic, an accidental hotkey press). Transient terminal state like `.tooShort`:
    /// nothing is pasted, persisted, or counted — the user just sees the notice.
    case noSpeech
    /// Transcription threw (engine error, network/key failure on the BYOK path).
    /// A failed row is written to History; the pill surfaces this transient notice
    /// and auto-dismisses, rather than vanishing with only an error beep.
    case failed
    /// Transcription succeeded and the text WAS pasted, but persisting the row to
    /// History failed (disk full, SQLite locked). Rendered like `.failed` but with
    /// accurate copy ("Couldn't save to History") so we don't wrongly tell the user
    /// the transcription failed — only the save did. Stats are not advanced (issue #29).
    case saveFailed
    /// Transcription succeeded and the row was saved to History, but the pasteboard
    /// write itself failed (`ClipboardUtil.InsertResult.failed`), so the text never
    /// reached the clipboard or the focused field. Rendered like `.failed` but with
    /// accurate copy ("Couldn't paste" / "Saved to History") so the user knows to
    /// recover the text from History rather than thinking the dictation succeeded
    /// (issue #30).
    case pasteFailed
}

@MainActor
protocol DictationViewDelegate: AnyObject {
    func didFinishDecoding()
}

@MainActor
class DictationViewModel: ObservableObject {
    @Published var state: RecordingState = .idle
    @Published var isBlinking = false
    @Published var recorder: AudioRecorder
    /// Starts `false` so the entry scale+fade spring fires on first show. The pill
    /// `onAppear` flips this to `true`. The hide-animation flips it back to `false`.
    @Published var isVisible = false

    /// Gates the state-driven width morph until the pill has settled into its first
    /// recording state. Without this, the pill would animate from idle (210pt) to
    /// recording (450pt) during entry — visually a "left-to-right" sweep as the
    /// right-side content unfurls. Reset in `resetForReuse` so every new session
    /// gets the same instant-to-recording entry.
    private var isInInitialEntryPhase = true

    var delegate: DictationViewDelegate?
    private var blinkTimer: Timer?
    private var hideTimer: Timer?
    private var maxRecordingTimer: Timer?
    /// Ticks ~once a second while the speech model is warming during transcription
    /// (`modelWarmingDuringDecode`) so a long warm-up shows elapsed seconds and never
    /// looks stuck (issue #25). Started in `startDecoding`, torn down whenever warming
    /// ends. Surfaced via `warmingElapsedLabel` only past `warmingCounterThreshold`.
    private var warmingTimer: Timer?
    private var warmingStartedAt: Date?
    private var decodingTask: Task<Void, Never>?
    private var connectingWatchdog: Timer?
    /// Max time the `.connecting` pill may sit before we treat the mic handshake
    /// as stalled and recover. AirPods/Bluetooth/Continuity mics can hang
    /// mid-connect and emit neither `isRecording` nor `connectionFailed`, which
    /// would otherwise strand the pill on "Connecting" forever.
    private let connectingTimeout: TimeInterval = 8
    private var cancellables = Set<AnyCancellable>()
    /// Mutable so a single VM can be reused across recordings — the
    /// `IndicatorWindowManager` prewarm path keeps one alive after the
    /// window-server handshake instead of allocating a fresh VM on every
    /// hotkey press. Each `show()` updates this with the focused-app pid.
    private(set) var insertionTargetProcessIdentifier: pid_t?

    private let preferences: AppPreferences
    private let microphone: MicrophoneService
    private let modeStore: ModeStore
    private let outputProcessor: OutputProcessor
    private let recordingStore: RecordingStore
    private let transcriptionService: TranscriptionService
    private let events: EventBus

    convenience init(insertionTargetProcessIdentifier: pid_t? = nil) {
        self.init(
            insertionTargetProcessIdentifier: insertionTargetProcessIdentifier,
            container: .shared
        )
    }

    init(
        insertionTargetProcessIdentifier: pid_t?,
        container: ServiceContainer
    ) {
        self.insertionTargetProcessIdentifier = insertionTargetProcessIdentifier
        self.preferences = container.appPreferences
        self.microphone = container.microphone
        self.modeStore = container.modeStore
        self.outputProcessor = container.outputProcessor
        self.recordingStore = container.recordingStore
        self.transcriptionService = container.transcription
        self.events = container.events
        self.recorder = container.audioRecorder

        // `DispatchQueue.main` delivers on the next runloop drain (~immediate),
        // not the next runloop iteration like `RunLoop.main` (which adds 8-16
        // ms per hop and surfaces in pill-latency traces). The hop is needed
        // only because the upstream publisher mutates on the main thread
        // already; we just want to inherit that without scheduling delay.
        recorder.$isConnecting
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isConnecting in
                guard let self = self else { return }
                if isConnecting {
                    self.writeState(.connecting)
                    self.stopBlinking()
                }
            }
            .store(in: &cancellables)

        recorder.$isRecording
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRecording in
                guard let self = self else { return }
                if isRecording {
                    self.writeState(.recording)
                    self.startBlinking()
                    PillLatencyTracker.shared.markRecording()
                }
            }
            .store(in: &cancellables)

        // A mic that needs connecting never produced audio: drop out of the
        // "Connecting" pill state instead of hanging on it forever.
        recorder.connectionFailed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self = self else { return }
                self.stopBlinking()
                self.writeState(.idle)
                self.delegate?.didFinishDecoding()
            }
            .store(in: &cancellables)
    }

    /// Single funnel for state writes. During `isInInitialEntryPhase` (set true on init
    /// and every `resetForReuse`), wraps the write in `disablesAnimations` so the pill
    /// renders at its first active width with no morph — the only entry motion we want
    /// is the scale+fade spring on `isVisible`. The gate flips off once `.recording` is
    /// reached, so subsequent in-session transitions (recording → transcribing → done)
    /// animate normally.
    private func writeState(_ newState: RecordingState) {
        // The model-warm elapsed counter only runs while we're sitting in
        // `.transcribing` waiting on a warming engine. Any other state means warming
        // has ended (engine ready → formatting/done, or the run was cancelled/failed),
        // so stop ticking and clear the counter. Guarded on `state` here, BEFORE the
        // write, so we tear down only on a real transition away from `.transcribing`.
        if newState != .transcribing && state == .transcribing {
            stopWarmingTimer()
        }
        if isInInitialEntryPhase {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state = newState
            }
            if newState == .recording {
                isInInitialEntryPhase = false
            }
        } else {
            state = newState
        }
        // Every transition funnels through here, so arm the connect-phase
        // watchdog on entry to `.connecting` and cancel it the moment we leave.
        armOrCancelConnectingWatchdog(for: newState)
    }

    /// Bounds the `.connecting` phase. A mic that needs connecting can stall
    /// mid-handshake and emit neither `isRecording` nor `connectionFailed`,
    /// leaving the pill stuck on "Connecting". Arm a one-shot watchdog on entry;
    /// any non-`.connecting` transition cancels it. See `connectingTimeout`.
    private func armOrCancelConnectingWatchdog(for newState: RecordingState) {
        connectingWatchdog?.invalidate()
        connectingWatchdog = nil
        guard newState == .connecting else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: connectingTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .connecting else { return }
                SecureLogger.info("Mic connect stalled — aborting")
                self.handleConnectStall()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        connectingWatchdog = timer
    }

    /// Recover from a stalled mic handshake: tear down the stuck attempt and
    /// return to idle, the same end state as a reported `connectionFailed`, plus
    /// an audible error cue so the user knows the start didn't take.
    private func handleConnectStall() {
        // Suppress the inner `.cancel` cue: this path plays its own `.error` cue
        // below, and a `.connecting` teardown is otherwise treated as active
        // (currentRecordingURL is set), so the two cues would stack up.
        cancelRecording(playCue: false)
        stopBlinking()
        writeState(.idle)
        recorder.playSoundCue(.error)
        delegate?.didFinishDecoding()
    }

    var isTranscriptionBusy: Bool {
        transcriptionService.isTranscribing
    }

    /// Whether a (post-)transcription string represents real dictated speech
    /// worth inserting + persisting. Empty / whitespace-only output (silence, a
    /// muted mic, an accidental hotkey press) must NOT be pasted into the user's
    /// field, saved to History, or counted in stats.
    nonisolated static func isInsertableTranscript(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The ordered outcome of the recording gate. Pure precedence, so it can be
    /// table-tested independently of the side effects in `startRecording`.
    enum RecordingGateOutcome: Equatable {
        case busy
        case modelNotReady
        case noMicrophone
        case proceed
    }

    /// Evaluate the recording gate.
    nonisolated static func recordingGateDecision(
        isBusy: Bool,
        modelReady: Bool,
        hasMicrophone: Bool
    ) -> RecordingGateOutcome {
        if isBusy { return .busy }
        if !modelReady { return .modelNotReady }
        if !hasMicrophone { return .noMicrophone }
        return .proceed
    }

    /// What the pill should do once a decoding task finishes. Pure precedence so
    /// it can be table-tested independently of the side effects in `startDecoding`.
    enum TerminalPillOutcome: Equatable {
        case failed
        /// Transcription succeeded and pasted, but the History save threw — distinct
        /// copy from `.failed` so we don't mislabel a save failure as a transcription
        /// failure (issue #29).
        case saveFailed
        /// Transcription succeeded and saved, but the pasteboard write itself failed,
        /// so the text never landed — distinct copy ("Couldn't paste / Saved to
        /// History") so the user can recover it rather than seeing a false success
        /// (issue #30).
        case pasteFailed
        case completionNotice
        case dismiss
    }

    /// Decide the terminal pill outcome. A thrown transcription outranks everything
    /// (a failed run has nothing to "note", save, or paste); a save failure outranks
    /// a paste failure (if the row never saved we can't truthfully say "Saved to
    /// History"); a paste failure outranks a softer notice (the text didn't land at
    /// all); a notice outranks a clean dismiss. Keep the side effects in
    /// `startDecoding` in sync.
    nonisolated static func terminalPillOutcome(
        transcriptionFailed: Bool,
        saveFailed: Bool = false,
        insertFailed: Bool = false,
        insertSkippedAccessibility: Bool,
        rewriteSkipped: Bool
    ) -> TerminalPillOutcome {
        if transcriptionFailed { return .failed }
        if saveFailed { return .saveFailed }
        if insertFailed { return .pasteFailed }
        if insertSkippedAccessibility || rewriteSkipped { return .completionNotice }
        return .dismiss
    }

    func showBusyMessage() {
        writeState(.busy)
        scheduleAutoDismiss(after: 2.0)
    }

    func showTooShort() {
        writeState(.tooShort)
        recorder.playSoundCue(.cancel)
        scheduleAutoDismiss(after: 1.5)
    }

    /// Transcription produced no usable speech. Surface a brief notice instead of
    /// pasting a placeholder / persisting a junk row, then auto-dismiss.
    func showNoSpeech() {
        writeState(.noSpeech)
        recorder.playSoundCue(.cancel)
        scheduleAutoDismiss(after: 1.6)
    }

    private func scheduleAutoDismiss(after seconds: TimeInterval) {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.delegate?.didFinishDecoding()
            }
        }
    }

    /// The current gate outcome computed from currently-known info.
    private func currentGateOutcome() -> RecordingGateOutcome {
        Self.recordingGateDecision(
            isBusy: isTranscriptionBusy,
            modelReady: ModelDownloadService.shared.isReady,
            hasMicrophone: microphone.getActiveMicrophone() != nil && recorder.canRecord
        )
    }

    func startRecording() {
        // The precedence is pinned by `RecordingGateDecisionTests`; keep the side
        // effects below in sync.
        switch currentGateOutcome() {
        case .busy:
            showBusyMessage()
            return
        case .modelNotReady:
            // The on-device model must be present before we can transcribe. If it's
            // still downloading (e.g. the user skipped ahead in onboarding), show the
            // existing "One moment" pill and make sure the download is running, rather
            // than triggering an uncontrolled inline download mid-session. The main-app
            // banner shows the actual percentage.
            SecureLogger.info("Recording blocked: model not ready")
            ModelDownloadService.shared.startIfNeeded()
            showBusyMessage()
            return
        case .noMicrophone:
            writeState(.idle)
            recorder.playSoundCue(.error)
            delegate?.didFinishDecoding()
            return
        case .proceed:
            break
        }

        if microphone.isActiveMicrophoneRequiresConnection() {
            writeState(.connecting)
            stopBlinking()
        } else {
            writeState(.recording)
            startBlinking()
            PillLatencyTracker.shared.markRecording()
        }

        // Snapshot the main-written UI state here, on the main actor, so the
        // detached start path never reads it off-main (issues #44/#41). Only
        // these trivial reads happen on main; all heavy work stays detached.
        let canRec = recorder.canRecord
        let wasRec = recorder.isRecording
        let wasConn = recorder.isConnecting
        let activeMic = microphone.getActiveMicrophone()
        Task.detached { [recorder] in
            recorder.startRecording(canRecord: canRec, wasRecording: wasRec, wasConnecting: wasConn, activeMic: activeMic)
        }
        scheduleMaxRecordingStop()
        events.emit(.recordingStarted)

        // Warm the on-device rewrite model now, while the user is dictating, so
        // the first rewrite after transcription doesn't pay the model cold-load.
        // No-ops for non-rewriting modes / unavailable hardware.
        LLMRewriteService.shared.prewarmIfNeeded(for: modeStore.selectedMode)
        LLMRewriteService.shared.prewarmTranslateIfNeeded()
    }

    func startDecoding() {
        stopBlinking()
        maxRecordingTimer?.invalidate()
        maxRecordingTimer = nil

        if isTranscriptionBusy {
            recorder.cancelRecording()
            showBusyMessage()
            return
        }

        // Sample engine readiness once, here, so the pill can show "Warming up
        // Olma…" if the transcribe has to wait on a still-compiling model.
        modelWarmingDuringDecode = !transcriptionService.isEngineReady
        if modelWarmingDuringDecode {
            startWarmingTimer()
        }
        writeState(.transcribing)
        let transcribingStart = Date()
        events.emit(.transcriptionStarted)

        guard let tempURL = recorder.stopRecording() else {
            // stopRecording returns nil for sub-1s clips. Surface a "Too short" hint
            // instead of dismissing silently.
            showTooShort()
            return
        }
        let duration = recorder.lastRecordingDuration
        decodingTask = Task { [weak self] in
                guard let self = self else { return }

                var transcriptionFailed = false
                // Set when transcription succeeded and pasted but the History save
                // threw — distinct from `transcriptionFailed` so the terminal pill
                // shows accurate "Couldn't save to History" copy (issue #29).
                var saveFailed = false
                do {
                    SecureLogger.info("Starting transcription")
                    let rawText = try await transcriptionService.transcribeAudio(url: tempURL, settings: Settings())
                    try Task.checkCancellation()

                    // No usable speech (silence, muted mic, accidental press). The
                    // engine returns an empty string for this — never paste a
                    // placeholder, persist a junk row, count it in stats, or run the
                    // rewrite LLM over nothing. Drop the audio and tell the user.
                    if !Self.isInsertableTranscript(rawText) {
                        try? FileManager.default.removeItem(at: tempURL)
                        await MainActor.run {
                            self.decodingTask = nil
                            self.transcriptionService.isFormatting = false
                            self.showNoSpeech()
                        }
                        return
                    }

                    // Pad transcribing state so users see the transition even on instant transcriptions.
                    let transcribingElapsed = Date().timeIntervalSince(transcribingStart)
                    let minTranscribing: TimeInterval = 1.0
                    if transcribingElapsed < minTranscribing {
                        try await Task.sleep(nanoseconds: UInt64((minTranscribing - transcribingElapsed) * 1_000_000_000))
                    }
                    try Task.checkCancellation()

                    // Only show .formatting + the formatting pad when an LLM rewrite is
                    // actually going to run. Otherwise OutputProcessor just runs
                    // vocab/replacements/autocap, which is sub-millisecond and doesn't
                    // deserve a "Formatting words" pill state.
                    let mode = modeStore.selectedMode
                    // Rewriting runs on-device (Apple Foundation Models) at no cost,
                    // so it's free and uncapped.
                    // Mirrors the runtime guard in `LLMRewriteService.rewrite`.
                    let modeWantsRewrite = mode.provider != .none
                        && !mode.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    // The mode wants to rewrite but the on-device model can't run right
                    // now: skip the formatting pill/pad AND flag it so we tell the user
                    // the raw transcript was pasted, rather than silently no-opping.
                    let rewriteUnavailable = modeWantsRewrite && !OnDeviceRewriteAvailability.current.isAvailable
                    let willRewrite = modeWantsRewrite && !rewriteUnavailable

                    if willRewrite {
                        await MainActor.run {
                            self.writeState(.formatting)
                            self.transcriptionService.isFormatting = true
                        }
                    }
                    let formattingStart = Date()
                    let processingResult = await outputProcessor.processDetailed(rawText, durationSeconds: duration)
                    let text = processingResult.text
                    let llmRewriteFailed = willRewrite && processingResult.failedSteps.contains("llm")
                    let translateFailed = processingResult.failedSteps.contains("translate")
                    try Task.checkCancellation()
                    await MainActor.run { [llmRewriteFailed, rewriteUnavailable, translateFailed] in
                        // "Pasted raw" notice fires when the rewrite failed, or when the
                        // on-device model wasn't available to run it at all.
                        self.lastRewriteSkipped = llmRewriteFailed || rewriteUnavailable
                        self.lastTranslateSkipped = translateFailed
                    }
                    if willRewrite {
                        let formattingElapsed = Date().timeIntervalSince(formattingStart)
                        // Small floor so the "Formatting" pill registers without
                        // flashing; a finished rewrite then pastes promptly instead of
                        // waiting out a long fixed pad. Kept just above the perception
                        // threshold (~0.5s) so short rewrites paste as soon as they're
                        // done — the floor only pads text that formats faster than this.
                        let minFormatting: TimeInterval = 0.5
                        if formattingElapsed < minFormatting {
                            try await Task.sleep(nanoseconds: UInt64((minFormatting - formattingElapsed) * 1_000_000_000))
                        }
                        try Task.checkCancellation()
                        await MainActor.run {
                            self.transcriptionService.isFormatting = false
                        }
                    }

                    // Create a new Recording instance
                    let timestamp = Date()
                    let recordingId = UUID()
                    let fileName = "\(Int(timestamp.timeIntervalSince1970))-\(recordingId.uuidString.prefix(8)).wav"

                    // Audio is transient: once we have the transcript we drop the raw
                    // recording instead of persisting it, so audio never accumulates on
                    // disk (privacy + space). We keep the transcript row; the Recordings
                    // list gates playback on file existence (`canPlay`), so these simply
                    // show no play button.
                    try? FileManager.default.removeItem(at: tempURL)

                    // Save the recording to store, then record dashboard stats.
                    // Use the sync flavor so the row exists before StatsStore
                    // toggles its `statsRecorded` flag inside the same DB.
                    let completedRecording = Recording(
                        id: recordingId,
                        timestamp: timestamp,
                        fileName: fileName,
                        transcription: text,
                        duration: duration,
                        status: .completed,
                        progress: 1.0,
                        sourceFileURL: nil
                    )
                    // Persist the row before stats so stats only ever advance for
                    // a row that was actually saved. A mid-session write failure
                    // (disk full, SQLite locked) must NOT fall through to stats —
                    // that would count a recording the user can't see, leaving
                    // History and stats permanently out of sync.
                    do {
                        try await self.recordingStore.addRecordingSync(completedRecording)
                    } catch {
                        saveFailed = true
                        SecureLogger.error("Failed to persist completed recording", metadata: ["error": error.localizedDescription])
                    }

                    // The transcript still pastes into the focused field on a save
                    // failure (the user's immediate work isn't lost), but we skip
                    // stats so an unsaved row isn't counted,
                    // and the terminal pill surfaces a `.saveFailed` notice below.
                    if !saveFailed {
                        // Record AI minutes as a usage statistic when an on-device rewrite
                        // actually ran (no longer gates anything — rewriting is uncapped).
                        // Local-only jobs (no rewriting mode, or a skip) don't count.
                        let chargedAIMinutes: Double = await MainActor.run {
                            LLMRewriteService.shared.lastRewriteUsedOnDevice ? duration / 60.0 : 0
                        }
                        await StatsStore.shared.recordCompletion(
                            recordingID: recordingId,
                            duration: duration,
                            transcription: text,
                            aiMinutes: chargedAIMinutes,
                            at: timestamp
                        )
                    }

                    await insertText(text)
                    // `insertText` set `lastInsertFailed` if the pasteboard write
                    // failed; an error cue then matches the `.pasteFailed` pill below.
                    let pasteFailed = lastInsertFailed
                    recorder.playSoundCue(saveFailed || pasteFailed ? .error : .complete)
                    SecureLogger.redacted("Transcription completed")
                    if !saveFailed {
                        await MainActor.run {
                            self.events.emit(.transcriptionCompleted(text: text, duration: duration))
                        }
                    }
                } catch is CancellationError {
                    SecureLogger.info("Transcription cancelled by user")
                    try? FileManager.default.removeItem(at: tempURL)
                    await MainActor.run {
                        self.transcriptionService.isFormatting = false
                        self.events.emit(.transcriptionCancelled)
                    }
                } catch {
                    transcriptionFailed = true
                    SecureLogger.error("Transcription failed", metadata: ["error": error.localizedDescription])
                    await self.addFailedRecording(from: tempURL, duration: duration, error: error)
                    recorder.playSoundCue(.error)
                    await MainActor.run {
                        self.events.emit(.transcriptionFailed)
                    }
                }

            await MainActor.run { [transcriptionFailed, saveFailed] in
                self.decodingTask = nil
                // Decide the terminal pill: a thrown transcription surfaces a
                // `.failed` notice (previously it vanished with only an error beep);
                // a save failure surfaces a distinct `.saveFailed` notice (text
                // pasted, but it isn't in History); a paste-write failure surfaces a
                // `.pasteFailed` notice (text didn't land, but it's in History);
                // otherwise a `.done` notice when the user should know something
                // (copied-but-not-pasted, or rewrite skipped); otherwise hide
                // immediately — the clean-success hot path is unchanged.
                switch Self.terminalPillOutcome(
                    transcriptionFailed: transcriptionFailed,
                    saveFailed: saveFailed,
                    insertFailed: self.lastInsertFailed,
                    insertSkippedAccessibility: self.lastInsertSkippedAccessibility,
                    rewriteSkipped: self.lastRewriteSkipped
                ) {
                case .failed:
                    self.writeState(.failed)
                    self.scheduleAutoDismiss(after: 4.0)
                case .saveFailed:
                    self.writeState(.saveFailed)
                    self.scheduleAutoDismiss(after: 4.0)
                case .pasteFailed:
                    self.writeState(.pasteFailed)
                    self.scheduleAutoDismiss(after: 4.0)
                case .completionNotice:
                    self.writeState(.done)
                    self.scheduleAutoDismiss(after: self.lastInsertSkippedAccessibility ? 4.5 : 3.0)
                case .dismiss:
                    self.delegate?.didFinishDecoding()
                }
            }
        }
    }

    private func addFailedRecording(from tempURL: URL, duration: TimeInterval, error: Error) async {
        let timestamp = Date()
        let recordingId = UUID()
        let fileName = "\(Int(timestamp.timeIntervalSince1970))-\(recordingId.uuidString.prefix(8)).wav"
        let message = "Failed to transcribe: \(error.localizedDescription)"
        var failedRecording = Recording(
            id: recordingId,
            timestamp: timestamp,
            fileName: fileName,
            transcription: message,
            duration: duration,
            status: .failed,
            progress: 0.0,
            sourceFileURL: nil
        )

        do {
            try recorder.moveTemporaryRecording(from: tempURL, to: failedRecording.url)
        } catch {
            failedRecording.transcription = "\(message)\nCould not save the recording audio."
            SecureLogger.error("Failed to save failed recording", metadata: ["error": error.localizedDescription])
        }

        await MainActor.run {
            self.recordingStore.addRecording(failedRecording)
        }

        // Stats reflect captured audio, not transcription success, so a failed
        // attempt still counts. Zero AI-minutes here because no rewrite ran;
        // only local audio capture happened.
        await StatsStore.shared.recordCompletion(
            recordingID: failedRecording.id,
            duration: duration,
            transcription: "",
            at: timestamp
        )
    }

    /// Set to `true` when the most recent transcription landed on the
    /// clipboard but the auto-paste was skipped because Accessibility trust
    /// isn't granted. The pill reads this to surface a hint instead of
    /// showing the default "Done" state.
    @Published var lastInsertSkippedAccessibility: Bool = false

    /// Set to `true` when the most recent paste failed at the pasteboard write
    /// itself (`ClipboardUtil.InsertResult.failed`) — the text reached neither the
    /// clipboard nor the focused field. The terminal pill reads this to surface a
    /// `.pasteFailed` notice ("Couldn't paste" / "Saved to History") instead of a
    /// false "Done", so the user knows to recover the text from History (issue #30).
    @Published var lastInsertFailed: Bool = false

    /// Set to `true` when the most recent mode wanted an LLM rewrite but the
    /// rewrite step threw (rate limit, bad API key, network). Pill surfaces
    /// "Rewrite skipped" so the user can tell raw text shipped vs. polished.
    @Published var lastRewriteSkipped: Bool = false
    /// Translate-to-English step threw (Apple Intelligence unavailable). Pill
    /// surfaces "Translate skipped" so the user knows the raw text shipped.
    @Published var lastTranslateSkipped: Bool = false
    /// True when transcription began before the engine finished warming (e.g. the
    /// one-time Core ML/ANE compile after a macOS update — see issue #25). The
    /// pill then shows "Warming up Olma…" instead of "Transcribing your speech",
    /// so a long first-after-update transcribe doesn't look stuck. Sampled once at
    /// decode start to avoid re-rendering the latency-sensitive pill per tick.
    @Published var modelWarmingDuringDecode: Bool = false

    /// Elapsed-seconds suffix for a LONG model warm-up (e.g. "12s"), shown after the
    /// warm-up has run past `warmingCounterThreshold`. Nil for the first few seconds
    /// so a quick warm-up shows no counter, and whenever warming isn't running. The
    /// pill renders it as "Warming up Olma… 12s".
    @Published var warmingElapsedLabel: String?

    /// Only surface the elapsed counter once a warm-up has clearly outlasted a quick
    /// compile, so the common fast path shows a plain "Warming up Olma…" with no
    /// distracting counter.
    private static let warmingCounterThreshold: TimeInterval = 4

    /// The elapsed-seconds label for a given warm-up duration: nil below the
    /// threshold (quick warm-ups show no counter), else whole seconds like "12s".
    /// Pure so the threshold/format is table-tested.
    nonisolated static func warmingElapsedLabel(forElapsed elapsed: TimeInterval) -> String? {
        elapsed >= warmingCounterThreshold ? "\(Int(elapsed))s" : nil
    }

    func insertText(_ text: String) async {
        guard preferences.pasteResultText else { return }
        // Capture the inputs on the main actor, then run ONLY the blocking
        // `ClipboardUtil.insertText` off it. When the paste target isn't already
        // frontmost, `ensureTargetFrontmost` polls with `usleep` (up to ~500ms);
        // doing that synchronously on the main thread beachballed the UI (issue
        // #49). Awaiting a detached task frees the main run loop during the poll
        // — and finally lets ClipboardUtil's `DispatchQueue.main.sync` activation
        // hop run. The fast already-frontmost path returns before any sleep, so
        // it pays only the hop, not the freeze.
        let prepared = TextUtil.prepareForInsertion(text)
        let target = insertionTargetProcessIdentifier
        let result = await Task.detached(priority: .userInitiated) {
            ClipboardUtil.insertText(prepared, targetProcessIdentifier: target)
        }.value
        switch result {
        case .pasted:
            lastInsertSkippedAccessibility = false
            lastInsertFailed = false
        case .failed:
            // The pasteboard write itself failed, so the text never reached the
            // clipboard or the focused field. Surface this distinctly (issue #30)
            // instead of treating it as a clean paste — the terminal pill then tells
            // the user the text is recoverable from History. ClipboardUtil already
            // logged the underlying failure via SecureLogger.
            lastInsertSkippedAccessibility = false
            lastInsertFailed = true
        case .copiedOnly(.accessibilityNotTrusted):
            lastInsertSkippedAccessibility = true
            lastInsertFailed = false
        case .copiedOnly(.targetNotFrontmost):
            // Text is on the clipboard; we deliberately skipped pasting to avoid
            // the wrong app. Not an accessibility issue, so no accessibility hint.
            lastInsertSkippedAccessibility = false
            lastInsertFailed = false
        }
    }

    /// Begin timing a model warm-up. Ticks ~1s and, once past
    /// `warmingCounterThreshold`, publishes an elapsed-seconds label the pill appends
    /// to "Warming up Olma…". The counter stays hidden for quick warm-ups.
    private func startWarmingTimer() {
        warmingTimer?.invalidate()
        warmingStartedAt = Date()
        warmingElapsedLabel = nil
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.warmingStartedAt else { return }
                let elapsed = Date().timeIntervalSince(start)
                self.warmingElapsedLabel = Self.warmingElapsedLabel(forElapsed: elapsed)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        warmingTimer = timer
    }

    /// Stop the warm-up timer and clear the elapsed label.
    private func stopWarmingTimer() {
        warmingTimer?.invalidate()
        warmingTimer = nil
        warmingStartedAt = nil
        warmingElapsedLabel = nil
    }

    private func startBlinking() {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.isBlinking.toggle()
            }
        }
    }

    private func stopBlinking() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        isBlinking = false
    }

    func cleanup() {
        stopBlinking()
        stopWarmingTimer()
        hideTimer?.invalidate()
        hideTimer = nil
        maxRecordingTimer?.invalidate()
        maxRecordingTimer = nil
        decodingTask?.cancel()
        decodingTask = nil
        cancellables.removeAll()
    }

    /// Soft reset for VM reuse across recordings. Unlike `cleanup()` this
    /// KEEPS the Combine sinks on `recorder.$isRecording` / `$isConnecting`
    /// so the reused VM continues to track audio state correctly. Use only
    /// from `IndicatorWindowManager` when the VM is in a terminal idle/done
    /// state and the panel is about to host a fresh session.
    func resetForReuse(targetingProcess pid: pid_t?) {
        stopBlinking()
        stopWarmingTimer()
        connectingWatchdog?.invalidate(); connectingWatchdog = nil
        hideTimer?.invalidate(); hideTimer = nil
        maxRecordingTimer?.invalidate(); maxRecordingTimer = nil
        decodingTask?.cancel(); decodingTask = nil
        // Arm the entry-phase gate before resetting state so the next show's
        // `idle → recording` transition skips the width morph. The reset itself
        // is wrapped in disablesAnimations so any leftover spring from the
        // previous session's terminal state doesn't bleed into the off-screen reset.
        isInInitialEntryPhase = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            state = .idle
            isVisible = false
        }
        isBlinking = false
        lastInsertSkippedAccessibility = false
        lastInsertFailed = false
        lastRewriteSkipped = false
        lastTranslateSkipped = false
        modelWarmingDuringDecode = false
        insertionTargetProcessIdentifier = pid
    }

    func cancelRecording(playCue: Bool = true) {
        stopWarmingTimer()
        connectingWatchdog?.invalidate()
        connectingWatchdog = nil
        hideTimer?.invalidate()
        hideTimer = nil
        maxRecordingTimer?.invalidate()
        maxRecordingTimer = nil
        decodingTask?.cancel()
        decodingTask = nil
        transcriptionService.cancelTranscription()
        transcriptionService.isFormatting = false
        recorder.cancelRecording(playCue: playCue)
    }

    private func scheduleMaxRecordingStop() {
        maxRecordingTimer?.invalidate()

        let limit = RecordingGuardrails.maxRecordingDuration

        maxRecordingTimer = Timer.scheduledTimer(withTimeInterval: limit, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.recorder.isRecording else { return }
                SecureLogger.info("Max recording duration reached — auto-stopping")
                self.recorder.playSoundCue(.complete)
                self.startDecoding()
            }
        }
        if let maxRecordingTimer {
            RunLoop.main.add(maxRecordingTimer, forMode: .common)
        }
    }

    @MainActor
    func hideWithAnimation() async {
        await withCheckedContinuation { continuation in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                self.isVisible = false
            } completion: {
                continuation.resume()
            }
        }
    }
}
