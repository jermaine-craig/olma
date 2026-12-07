import Foundation
import AVFoundation
import FluidAudio
import os

class FluidAudioEngine: TranscriptionEngine {
    var engineName: String { "FluidAudio" }

    private var asrManager: AsrManager?
    private var asrModels: AsrModels?

    // `isCancelled`, the progress-monitor task, and the progress callback are
    // touched from two threads: `TranscriptionService` (@MainActor) sets the
    // callback and calls `cancelTranscription()` on the main actor, while
    // `transcribeAudio` and its detached `progressTask` read/write them on a
    // background executor. The class is not `Sendable`, so guard all three behind
    // one unfair lock to stop a cancel racing the background reads/writes.
    private let stateLock = OSAllocatedUnfairLock()
    private var _isCancelled = false
    private var _progressTask: Task<Void, Never>?
    private var _onProgressUpdate: ((Float) -> Void)?

    private var isCancelled: Bool {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _isCancelled }
        set { stateLock.lock(); defer { stateLock.unlock() }; _isCancelled = newValue }
    }
    private var progressTask: Task<Void, Never>? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _progressTask }
        set { stateLock.lock(); defer { stateLock.unlock() }; _progressTask = newValue }
    }
    // Protocol-required. Always read under the lock and invoked *outside* it
    // (callers snapshot into a local first), so user code never runs while locked.
    var onProgressUpdate: ((Float) -> Void)? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _onProgressUpdate }
        set { stateLock.lock(); defer { stateLock.unlock() }; _onProgressUpdate = newValue }
    }

    var isModelLoaded: Bool {
        asrManager != nil
    }

    func initialize() async throws {
        let manager = try await PerformanceMetrics.measure("fluidaudio_model_load") { () -> AsrManager in
            let version: AsrModelVersion = .v3

            let models = try await AsrModels.downloadAndLoad(version: version)
            let manager = AsrManager(config: .default)
            try await manager.initialize(models: models)

            self.asrModels = models
            return manager
        }

        // Warm the Core ML graph with one throwaway inference before publishing the
        // manager as ready. `downloadAndLoad` + `initialize` only load/compile the
        // four models — the first *prediction* is where Core ML pays graph
        // specialization + ANE program load, so without this the first real
        // recording is cold. Running it here moves that cost into launch prewarm.
        // Best-effort and silent; `asrManager` stays nil until it completes, so no
        // real transcription can race the warmup on the shared manager.
        await warmUpInference(manager: manager)
        asrManager = manager
    }

    /// One throwaway inference over a short silent clip to force Core ML's
    /// first-prediction cold work up front. See `initialize()`.
    private func warmUpInference(manager: AsrManager) async {
        guard let url = Self.makeSilentWarmupFile() else { return }
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try? await PerformanceMetrics.measure("fluidaudio_warmup") {
            try await manager.transcribe(url)
        }
    }

    /// Writes a ~1s silent 16 kHz mono WAV to temp for the warmup pass. Returns
    /// nil on any failure (warmup is best-effort and must never block readiness).
    private static func makeSilentWarmupFile() -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("olma-asr-warmup.wav")
        // On-disk format: 16 kHz mono Int16 PCM WAV.
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            // The write buffer MUST be in the file's *processing* format (Float32),
            // not the on-disk Int16 settings. Feeding a mismatched buffer traps
            // inside the CoreAudio converter — an abort we can't catch — which
            // crashed the app on launch. Using `file.processingFormat` guarantees
            // they match.
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: 16000
            ) else { return nil }
            buffer.frameLength = buffer.frameCapacity
            // Zero for clean silence (the buffer is not zero-initialised).
            if let data = buffer.floatChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    memset(data[channel], 0, Int(buffer.frameLength) * MemoryLayout<Float>.size)
                }
            }
            try file.write(from: buffer)
            return url
        } catch {
            return nil
        }
    }

    func transcribeAudio(url: URL, settings: Settings) async throws -> String {
        guard let asrManager = asrManager else {
            throw TranscriptionError.contextInitializationFailed
        }

        isCancelled = false

        // Notify start
        onProgressUpdate?(0.02)

        guard !isCancelled else {
            throw CancellationError()
        }

        // Start progress monitoring task using FluidAudio's transcriptionProgressStream
        let onProgress = onProgressUpdate
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            guard let self = self else { return }

            do {
                // Get the real progress stream from FluidAudio
                let progressStream = await asrManager.transcriptionProgressStream

                for try await progress in progressStream {
                    guard !Task.isCancelled, !self.isCancelled else { break }

                    // FluidAudio reports 0.0-1.0, we map to 0.05-0.95
                    let scaledProgress = 0.05 + Float(progress) * 0.90

                    await MainActor.run {
                        onProgress?(scaledProgress)
                    }
                }
            } catch {
                // Stream finished or error
            }
        }

        defer {
            progressTask?.cancel()
            progressTask = nil
        }

        // Perform actual transcription - FluidAudio will emit progress automatically
        let result = try await PerformanceMetrics.measure("fluidaudio_transcribe") {
            try await asrManager.transcribe(url)
        }

        guard !isCancelled else {
            throw CancellationError()
        }

        // Finalize
        onProgressUpdate?(0.95)

        let processedText = Self.normalizeTranscript(
            result.text,
            useAsianAutocorrect: settings.useAsianAutocorrect
        )

        onProgressUpdate?(1.0)

        return processedText
    }

    /// Final normalization of a raw ASR result. An empty result stays empty —
    /// we must never substitute a human-readable sentinel, which would then be
    /// pasted into the user's focused field, saved to History, and counted in
    /// stats. The caller (`DictationViewModel`) drops an empty transcript and
    /// shows a "No speech detected" notice instead.
    ///
    /// The Asian (CJK) text-spacing cleanup is applied only when the transcript
    /// actually contains CJK characters *and* the user toggle is on. Parakeet v3
    /// auto-detects the spoken language, so we key off the produced text rather
    /// than a manual language setting — CJK speakers get the cleanup with no
    /// configuration, and everyone else is untouched.
    static func normalizeTranscript(_ raw: String, useAsianAutocorrect: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let applyAsianAutocorrect = useAsianAutocorrect && containsCJK(trimmed)
        return applyAsianAutocorrect ? AutocorrectWrapper.format(trimmed) : trimmed
    }

    /// True if `text` contains any character in the common CJK Unicode ranges:
    /// Japanese kana + CJK symbols/punctuation (U+3000–U+30FF), CJK unified
    /// ideographs incl. Extension A (U+3400–U+9FFF), Hangul syllables
    /// (U+AC00–U+D7AF), and fullwidth/halfwidth forms (U+FF00–U+FFEF).
    static func containsCJK(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3000...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7AF, 0xFF00...0xFFEF:
                return true
            default:
                continue
            }
        }
        return false
    }

    func cancelTranscription() {
        isCancelled = true
        progressTask?.cancel()
        progressTask = nil
    }
}
