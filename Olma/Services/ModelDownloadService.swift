import Foundation
import Combine
import FluidAudio

/// App-global owner of the on-device speech-model download. Lives beyond the
/// onboarding view so the download can continue after the user skips ahead.
///
/// FluidAudio's downloader exposes no progress, so progress is estimated by
/// polling bytes-on-disk (cache dir + any in-flight CFNetworkDownload temp
/// file) against a known total, matching the approach Pad uses.
@MainActor
final class ModelDownloadService: ObservableObject {
    static let shared = ModelDownloadService()

    enum Phase: Equatable {
        case idle          // not started, model not present
        case downloading   // bytes streaming to disk
        case finishing     // files on disk, FluidAudio compiling CoreML
        case ready         // usable
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0  // 0...1

    var isReady: Bool { phase == .ready }

    /// v3 model size on disk (matches Pad's measured value). Default model is v3.
    private let expectedBytes: Int64 = 483_254_213

    private var downloadTask: Task<Void, Never>?
    private var pollTimer: Timer?

    private init() {
        // If the model is already on disk from a prior run or another FluidAudio
        // app, we're ready immediately, with no download and no banner.
        if AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v3), version: .v3) {
            phase = .ready
            progress = 1
        }
    }

    func startIfNeeded() {
        switch phase {
        case .downloading, .finishing, .ready:
            return
        case .idle, .failed:
            break
        }
        let asrVersion: AsrModelVersion = .v3
        let cacheDir = AsrModels.defaultCacheDirectory(for: asrVersion)

        if AsrModels.modelsExist(at: cacheDir, version: asrVersion) {
            phase = .ready
            progress = 1
            return
        }

        phase = .downloading
        progress = 0
        startPolling(cacheDir: cacheDir, version: asrVersion)

        downloadTask = Task { [weak self] in
            do {
                let models = try await AsrModels.downloadAndLoad(version: asrVersion)
                // Files are on disk by now; downloadAndLoad also loads/compiles.
                await MainActor.run { self?.phase = .finishing }
                let manager = AsrManager(config: .default)
                try await manager.initialize(models: models)
                await MainActor.run {
                    self?.stopPolling()
                    self?.progress = 1
                    self?.phase = .ready
                }
            } catch {
                await MainActor.run {
                    self?.stopPolling()
                    self?.phase = .failed(error.localizedDescription)
                    SecureLogger.error("Model download failed", metadata: ["error": error.localizedDescription])
                }
            }
        }
    }

    func retry() {
        phase = .idle
        startIfNeeded()
    }

    /// Called when the on-device engine FAILS TO LOAD model files we believed were
    /// present. Existence != validity: an interrupted download leaves files that
    /// pass `modelsExist` but can't load. Delete them and drop to `.failed` so the
    /// banner + the next-record `startIfNeeded` re-download a clean copy instead of
    /// wedging on a permanent "Warming up" spinner.
    func reportModelLoadFailure(_ message: String) {
        guard phase == .ready else { return }   // don't clobber an active download/finishing/idle
        downloadTask?.cancel()
        stopPolling()
        // Remove the corrupt on-disk model for the SELECTED version so the next
        // startIfNeeded's modelsExist check returns false and actually re-downloads.
        // Mirrors the version mapping the engine loads with (FluidAudioEngine.initialize)
        // and startIfNeeded; defaultCacheDirectory is version-scoped, so this only
        // touches the version that failed.
        let asrVersion: AsrModelVersion = .v3
        let cacheDir = AsrModels.defaultCacheDirectory(for: asrVersion)
        try? FileManager.default.removeItem(at: cacheDir)
        progress = 0
        phase = .failed(message)
        SecureLogger.error("Removed corrupt speech model after load failure", metadata: ["error": message])
    }

    // MARK: - Polling

    private func startPolling(cacheDir: URL, version: AsrModelVersion) {
        stopPolling()
        let total = Double(expectedBytes)
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            guard self != nil else { return }
            // All disk I/O runs off the main thread; this app is latency-sensitive.
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                // If files have fully landed, stop estimating. The Task will flip
                // us to .finishing / .ready.
                if AsrModels.modelsExist(at: cacheDir, version: version) {
                    // The `phase == .downloading` guard is load-bearing: a poll already in flight
                    // when the download Task finishes (and calls stopPolling) can still hop to the
                    // main actor here; this check drops it so we never write progress post-.ready.
                    Task { @MainActor in if self.phase == .downloading { self.progress = 0.99 } }
                    return
                }
                let onDisk = Self.directorySize(cacheDir) + Self.inFlightDownloadBytes()
                let fraction = total > 0 ? Double(onDisk) / total : 0
                let clamped = min(0.99, max(0, fraction))
                // See above: `phase == .downloading` guard is load-bearing here too.
                Task { @MainActor in
                    if self.phase == .downloading { self.progress = clamped }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Disk helpers

    nonisolated private static func directorySize(_ url: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey], options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in en {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    nonisolated private static func inFlightDownloadBytes() -> Int64 {
        let tmp = FileManager.default.temporaryDirectory
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for url in entries where url.lastPathComponent.hasPrefix("CFNetworkDownload") {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
