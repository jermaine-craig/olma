import AVFoundation
import Foundation

@MainActor
class TranscriptionService: ObservableObject {
    static let shared = TranscriptionService()

    @Published private(set) var isTranscribing = false
    @Published var isFormatting = false
    @Published private(set) var transcribedText = ""
    @Published private(set) var currentSegment = ""
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Float = 0.0
    @Published private(set) var isConverting = false
    @Published private(set) var conversionProgress: Float = 0.0
    /// True once the active engine's model is fully loaded — including Core ML's
    /// one-time ANE compile. The dashboard banner shows a "warming up" loader
    /// while this is false but the model files are present, so the user knows
    /// when Olma is ready to use (notably after a macOS update invalidates the
    /// ANE cache). See issue #25.
    @Published private(set) var isEngineReady = false

    private var currentEngine: TranscriptionEngine?
    private var currentEngineKey: String?
    private var engineLoadTask: Task<TranscriptionEngine, Error>?
    private var engineLoadKey: String?
    private var totalDuration: Float = 0.0
    private var transcriptionTask: Task<String, Error>? = nil
    private var isCancelled = false
    private var lastPublishedProgress: Float = 0.0

    init() {}

    /// Pre-load the currently-selected engine so the first transcription pays no cold-start cost.
    /// Safe to call multiple times — no-op if the engine is already loaded or loading.
    func prewarm() {
        loadEngine()
    }

    func cancelTranscription() {
        isCancelled = true
        currentEngine?.cancelTranscription()
        transcriptionTask?.cancel()
        transcriptionTask = nil

        isTranscribing = false
        isFormatting = false
        currentSegment = ""
        progress = 0.0
        lastPublishedProgress = 0.0
        // Do NOT reset isCancelled here; transcribeAudio() clears it on the next run (#43).
    }

    private func loadEngine() {
        let selectedEngine = AppPreferences.shared.selectedEngine
        let key = engineKey(for: selectedEngine)

        if currentEngine != nil, currentEngineKey == key {
            return
        }

        if engineLoadTask != nil, engineLoadKey == key {
            return
        }

        engineLoadTask?.cancel()
        currentEngine?.cancelTranscription()
        currentEngine = nil
        currentEngineKey = nil

        SecureLogger.info("Loading transcription engine", metadata: ["engine": selectedEngine])

        isLoading = true
        isEngineReady = false
        engineLoadKey = key

        let task = Task.detached(priority: .userInitiated) { () throws -> TranscriptionEngine in
            let signpost = PerformanceMetrics.begin("transcription_engine_load")
            defer { PerformanceMetrics.end("transcription_engine_load", signpost) }

            let engine: TranscriptionEngine = FluidAudioEngine()

            try Task.checkCancellation()
            try await engine.initialize()
            try Task.checkCancellation()
            return engine
        }

        engineLoadTask = task

        Task {
            do {
                let engine = try await task.value

                await MainActor.run {
                    guard self.engineLoadKey == key else { return }
                    self.currentEngine = engine
                    self.currentEngineKey = key
                    self.isLoading = false
                    self.isEngineReady = true
                    self.engineLoadTask = nil
                    self.engineLoadKey = nil
                    SecureLogger.info("Transcription engine loaded", metadata: ["engine": selectedEngine])
                }
            } catch {
                await MainActor.run {
                    guard self.engineLoadKey == key else { return }
                    self.isLoading = false
                    self.isEngineReady = false
                    self.engineLoadTask = nil
                    self.engineLoadKey = nil
                    SecureLogger.error("Failed to load transcription engine", metadata: ["error": error.localizedDescription])
                    // A load failure on files we believed were present means the on-disk
                    // model is corrupt (existence != validity). Tell the downloader to
                    // delete them and drop out of `.ready` so the banner recovers and the
                    // next record re-downloads a clean copy. Skip cancellations: a
                    // superseded/cancelled reload must NOT wipe a good model.
                    if !(error is CancellationError) {
                        ModelDownloadService.shared.reportModelLoadFailure(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func engineForTranscription() async throws -> TranscriptionEngine {
        let key = engineKey(for: AppPreferences.shared.selectedEngine)

        if let engine = currentEngine, currentEngineKey == key {
            return engine
        }

        if let task = engineLoadTask, engineLoadKey == key {
            let engine = try await task.value
            // Re-check the load key after the await — reloadEngine() may have cancelled
            // the task and switched to a different engine while we were suspended.
            guard engineLoadKey == key else {
                throw TranscriptionError.contextInitializationFailed
            }
            currentEngine = engine
            currentEngineKey = key
            isLoading = false
            engineLoadTask = nil
            engineLoadKey = nil
            return engine
        }

        loadEngine()
        guard let task = engineLoadTask else {
            throw TranscriptionError.contextInitializationFailed
        }
        let engine = try await task.value
        // Re-check the load key after the await — reloadEngine() may have cancelled
        // the task and switched engine/model while we were suspended (mirrors the
        // branch above; without it a superseded load installs a stale engine).
        guard engineLoadKey == key else {
            throw TranscriptionError.contextInitializationFailed
        }
        currentEngine = engine
        currentEngineKey = key
        isLoading = false
        engineLoadTask = nil
        engineLoadKey = nil
        return engine
    }

    func reloadEngine() {
        currentEngine?.cancelTranscription()
        currentEngine = nil
        currentEngineKey = nil
        engineLoadTask?.cancel()
        engineLoadTask = nil
        engineLoadKey = nil
        isLoading = false
        isEngineReady = false
    }

    #if DEBUG
    /// Test-only seam for the QA harness. Installs a stub engine keyed to the
    /// currently-selected engine so the very next `transcribeAudio` call returns
    /// scripted output instead of loading FluidAudio or touching the network.
    /// Lets `OlmaQAScenarioTests` drive the transcribe → post-process → paste
    /// loop deterministically — the human's *speech* is represented by the
    /// stub's scripted transcript. Never compiled into Release.
    func installEngineForTesting(_ engine: TranscriptionEngine) {
        engineLoadTask?.cancel()
        engineLoadTask = nil
        engineLoadKey = nil
        isLoading = false
        currentEngine = engine
        currentEngineKey = engineKey(for: AppPreferences.shared.selectedEngine)
        isEngineReady = engine.isModelLoaded
    }
    #endif

    func transcribeAudio(url: URL, settings: Settings) async throws -> String {
        await MainActor.run {
            self.progress = 0.0
            self.lastPublishedProgress = 0.0
            self.conversionProgress = 0.0
            self.isConverting = true
            self.isTranscribing = true
            self.transcribedText = ""
            self.currentSegment = ""
            self.isCancelled = false
        }

        defer {
            // Flip synchronously on the MainActor so the next show() doesn't catch
            // isTranscribing as still true after the task body has actually returned.
            self.isTranscribing = false
            self.isConverting = false
            self.currentSegment = ""
            if !self.isCancelled {
                self.publishProgress(1.0, force: true)
            }
            self.transcriptionTask = nil
        }

        let durationInSeconds: Float = await (try? PerformanceMetrics.measure("audio_duration_load") {
            try await Task.detached(priority: .userInitiated) {
                let asset = AVURLAsset(url: url)
                let duration = try await asset.load(.duration)
                return Float(CMTimeGetSeconds(duration))
            }.value
        }) ?? 0.0

        await MainActor.run {
            self.totalDuration = durationInSeconds
        }

        var engine = try await engineForTranscription()

        engine.onProgressUpdate = { [weak self] newProgress in
            Task { @MainActor in
                guard let self = self, !self.isCancelled else { return }
                self.publishProgress(newProgress)
            }
        }

        let task = Task.detached(priority: .userInitiated) { [weak self] in
            try Task.checkCancellation()

            let cancelled = await MainActor.run {
                guard let self = self else { return true }
                return self.isCancelled
            }

            guard !cancelled else {
                throw CancellationError()
            }

            let result = try await PerformanceMetrics.measure("transcription_total") {
                try await engine.transcribeAudio(url: url, settings: settings)
            }

            try Task.checkCancellation()

            let finalCancelled = await MainActor.run {
                guard let self = self else { return true }
                return self.isCancelled
            }

            await MainActor.run {
                guard let self = self, !self.isCancelled else { return }
                self.transcribedText = result
                self.publishProgress(1.0, force: true)
            }

            guard !finalCancelled else {
                throw CancellationError()
            }

            return result
        }

        await MainActor.run {
            self.transcriptionTask = task
        }

        do {
            return try await task.value
        } catch is CancellationError {
            await MainActor.run {
                self.isCancelled = true
            }
            // Re-throw as a cancellation, not a failure: the caller's
            // `catch is CancellationError` branch cleans up quietly (no error
            // pill, no History row). Relabelling this as `processingFailed` is
            // what produced the spurious "Transcription failed" notice + junk
            // History row on user cancel (issues #56/#64/#66).
            throw CancellationError()
        }
    }

    private func engineKey(for selectedEngine: String) -> String {
        ["fluidaudio", AppPreferences.shared.fluidAudioModelVersion].joined(separator: "|")
    }

    private func publishProgress(_ newProgress: Float, force: Bool = false) {
        let clamped = max(0.0, min(1.0, newProgress))
        guard force || clamped >= 1.0 || clamped - lastPublishedProgress >= 0.01 else { return }
        lastPublishedProgress = clamped
        progress = clamped
    }
}

enum TranscriptionError: Error {
    case contextInitializationFailed
    case audioConversionFailed
    case processingFailed
}

extension TranscriptionError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .contextInitializationFailed:
            return "Olma could not load the selected transcription engine."
        case .audioConversionFailed:
            return "Olma could not read this recording."
        case .processingFailed:
            return "Olma could not finish the transcription."
        }
    }
}
