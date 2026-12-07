import AVFoundation
import Combine
import Foundation
import SwiftUI
import AppKit
import CoreAudio

class AudioRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var isPlaying = false
    @Published var currentlyPlayingURL: URL?
    @Published var canRecord = false
    @Published var isConnecting = false
    @Published var audioLevel: Float = 0.0

    /// Fires when a mic that needs connecting (Bluetooth/Continuity) never starts
    /// producing audio and the connection monitor gives up. `isConnecting` going
    /// back to `false` is ambiguous (it also happens on the normal connecting →
    /// recording transition), so consumers need this explicit terminal signal to
    /// leave the "Connecting" pill state instead of hanging on it.
    let connectionFailed = PassthroughSubject<Void, Never>()

    private var _audioRecorder: AVAudioRecorder?
    private var audioRecorder: AVAudioRecorder? {
        get { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; return _audioRecorder }
        set { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; _audioRecorder = newValue }
    }
    private var audioPlayer: AVAudioPlayer?
    private var notificationSound: NSSound?
    private var cachedStartPlayer: AVAudioPlayer?
    // Pre-decoded `AVAudioPlayer` for each fixed cue (one per `SoundCue` case
    // — 5 entries). The bound is the enum cardinality; if cues ever become
    // dynamic, swap to an LRU before letting external callers seed entries.
    private var cachedCuePlayers: [SoundCue: AVAudioPlayer] = [:]
    private var doneOverlayPlayer: AVAudioPlayer?
    private var soundsPreloaded = false
    private let temporaryDirectory: URL
    /// Guards `currentRecordingURL`, `recordingStartDate`, `audioRecorder`,
    /// `recordingDeviceID`, and `lastRecordingDuration`, which are written
    /// off-main during `startRecording`
    /// (it runs in a detached task to keep the hotkey→record path off the main
    /// thread) and read on main during `stopRecording` (and, for `audioRecorder`,
    /// from the connection-monitor and metering timer queues). The lock removes
    /// that data race without forcing start back on-main, which would regress
    /// record-start latency (audit P0.5b). It is held only for the reference
    /// read/write — never across an AVFoundation method call, which the
    /// computed-property accessors guarantee (callers read the ref under the
    /// lock into a local, then call `.record()`/`.stop()`/`.updateMeters()` on
    /// that local outside the lock).
    private let recordingStateLock = NSLock()
    private var _currentRecordingURL: URL?
    private var currentRecordingURL: URL? {
        get { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; return _currentRecordingURL }
        set { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; _currentRecordingURL = newValue }
    }
    private var notificationObserver: Any?
    private var disconnectObserver: Any?
    private var microphoneChangeObserver: Any?
    private var connectionCheckTimer: DispatchSourceTimer?
    private var meteringTimer: DispatchSourceTimer?
    private var _recordingDeviceID: AudioDeviceID?
    private var recordingDeviceID: AudioDeviceID? {
        get { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; return _recordingDeviceID }
        set { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; _recordingDeviceID = newValue }
    }
    private var _recordingStartDate: Date?
    private var recordingStartDate: Date? {
        get { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; return _recordingStartDate }
        set { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; _recordingStartDate = newValue }
    }
    private var _lastRecordingDuration: TimeInterval = 0
    private(set) var lastRecordingDuration: TimeInterval {
        get { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; return _lastRecordingDuration }
        set { recordingStateLock.lock(); defer { recordingStateLock.unlock() }; _lastRecordingDuration = newValue }
    }

    enum SoundCue {
        case start
        case stop
        case complete
        case cancel
        case error
    }

    // MARK: - Singleton Instance

    static let shared = AudioRecorder()

    override private init() {
        let tempDir = FileManager.default.temporaryDirectory
        let appTempDirectory = tempDir.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.othershapes.olma")
        temporaryDirectory = appTempDirectory.appendingPathComponent("temp_recordings")

        super.init()
        createTemporaryDirectoryIfNeeded()
        cleanupStaleTemporaryRecordings()
        setup()
    }

    deinit {
        for observer in [notificationObserver, disconnectObserver, microphoneChangeObserver] {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }

    private func setup() {
        updateCanRecordStatus()

        notificationObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateCanRecordStatus()
        }

        // Store the token explicitly — the block-based `addObserver` form
        // returns an opaque object that `removeObserver(self)` cannot remove
        // by itself. Without retaining it, the observer leaks past `deinit`
        // (singleton today, but cleaner regardless).
        disconnectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateCanRecordStatus()
        }

        microphoneChangeObserver = NotificationCenter.default.addObserver(
            forName: .microphoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateCanRecordStatus()
        }
    }

    private func updateCanRecordStatus() {
        canRecord = MicrophoneService.shared.getActiveMicrophone() != nil
    }

    private func createTemporaryDirectoryIfNeeded() {
        do {
            try SecureDirectory.create(at: temporaryDirectory)
        } catch {
            SecureLogger.error("Failed to create temporary recordings directory", metadata: ["error": error.localizedDescription])
        }
    }

    private func cleanupStaleTemporaryRecordings(maxAge: TimeInterval = 24 * 60 * 60) {
        let cutoff = Date().addingTimeInterval(-maxAge)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: temporaryDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in files {
            let modificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modificationDate < cutoff {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Pre-decodes all sound cues so first playback is zero-latency.
    /// Each cue is decoded into an `AVAudioPlayer` (lower latency than `NSSound`) and
    /// `prepareToPlay()` is called so the audio engine is staged.
    func prewarmSoundCues() {
        guard !soundsPreloaded else { return }
        soundsPreloaded = true

        if let url = Bundle.main.url(forResource: "notification", withExtension: "mp3") {
            cachedStartPlayer = try? AVAudioPlayer(contentsOf: url)
            cachedStartPlayer?.volume = 0.3
            cachedStartPlayer?.prepareToPlay()
        }

        let systemSoundsRoot = URL(fileURLWithPath: "/System/Library/Sounds")
        let mapping: [(SoundCue, String)] = [
            (.start, "Tink"),
            (.stop, "Pop"),
            (.complete, "Glass"),
            (.cancel, "Funk"),
            (.error, "Basso"),
        ]
        for (cue, name) in mapping {
            let url = systemSoundsRoot.appendingPathComponent("\(name).aiff")
            if let player = try? AVAudioPlayer(contentsOf: url) {
                player.prepareToPlay()
                cachedCuePlayers[cue] = player
            }
        }

        // Layered overlay tone for the "done" cue: a soft 720Hz sine at 80ms.
        // First-launch generation does ~7900 sin() ops + a WAV file write, so
        // we move it off the main thread. The "done" cue isn't audible for
        // many seconds anyway (recording → transcription → paste), so the
        // small async delay is invisible. Subsequent launches hit the disk
        // cache and would have been instant either way.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let overlayURL = synthesizedToneURL(frequency: 720, duration: 0.18),
                  let player = try? AVAudioPlayer(contentsOf: overlayURL) else { return }
            player.volume = 0.18
            player.prepareToPlay()
            DispatchQueue.main.async {
                self?.doneOverlayPlayer = player
            }
        }
    }

    /// Pre-warms the audio recording subsystem so the first recording incurs minimal latency.
    /// Allocates an `AVAudioRecorder` against a temp file, prepares it, then discards.
    /// This forces the OS to load the audio driver and resolve the input device early.
    func prewarm() {
        guard MicrophoneService.shared.getActiveMicrophone() != nil else { return }
        let warmupURL = temporaryDirectory.appendingPathComponent("warmup.wav")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false
        ]

        do {
            let warmupRecorder = try AVAudioRecorder(url: warmupURL, settings: settings)
            warmupRecorder.prepareToRecord()
            try? FileManager.default.removeItem(at: warmupURL)
        } catch {
            SecureLogger.info("Audio prewarm skipped")
        }
    }

    func playSoundCue(_ cue: SoundCue) {
        guard AppPreferences.shared.soundCuesEnabled else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            // Volume scaled to the system output level so cues remain proportional.
            let scale = SystemVolumeReader.scaleFactor()

            if cue == .start, let player = self.cachedStartPlayer {
                if player.isPlaying { player.stop() }
                player.currentTime = 0
                player.volume = Float(0.3 * scale)
                player.play()
                return
            }

            if let player = self.cachedCuePlayers[cue] {
                if player.isPlaying { player.stop() }
                player.currentTime = 0
                player.volume = Float(0.35 * scale)
                player.play()

                // Layer a soft synthesized tone over the "done" cue so the completion feels resolved.
                if cue == .complete, let overlay = self.doneOverlayPlayer {
                    if overlay.isPlaying { overlay.stop() }
                    overlay.currentTime = 0
                    overlay.volume = Float(0.18 * scale)
                    overlay.play()
                }
                return
            }

            // Fallback to NSSound by name if loading failed.
            let soundName: NSSound.Name = switch cue {
            case .start: .init("Tink")
            case .stop: .init("Pop")
            case .complete: .init("Glass")
            case .cancel: .init("Funk")
            case .error: .init("Basso")
            }

            if let sound = NSSound(named: soundName) {
                sound.volume = Float(0.35 * scale)
                sound.play()
                self.notificationSound = sound
            } else {
                NSSound.beep()
            }
        }
    }

    /// Starts a recording from values snapshotted on the main thread by the
    /// caller. `canRecord`/`wasRecording`/`wasConnecting` and `activeMic` are
    /// `@Published`/main-written UI state on `AudioRecorder`/`MicrophoneService`;
    /// reading them here (off-main, since this runs in a detached task) would race
    /// the main-thread writers (issues #44/#41). The caller reads them on main and
    /// passes them in, keeping the record-start path off the main thread.
    func startRecording(canRecord: Bool, wasRecording: Bool, wasConnecting: Bool, activeMic: MicrophoneService.AudioDevice?) {
        let signpost = PerformanceMetrics.begin("recording_start")
        defer { PerformanceMetrics.end("recording_start", signpost) }

        guard canRecord else {
            SecureLogger.info("Cannot start recording because no audio input is available")
            return
        }

        if wasRecording || wasConnecting {
            SecureLogger.info("Stopping active recording before starting a new one")
            if let orphanURL = stopRecording() {
                // The previous recording survives stopRecording when it's ≥1s. Since we're
                // starting fresh, remove its file so we don't leak orphan WAVs in tmp.
                try? FileManager.default.removeItem(at: orphanURL)
            }
            audioRecorder = nil
        }

        playSoundCue(.start)

        let timestamp = Int(Date().timeIntervalSince1970)
        let filename = "\(timestamp).wav"
        let fileURL = temporaryDirectory.appendingPathComponent(filename)
        currentRecordingURL = fileURL
        recordingStartDate = nil
        lastRecordingDuration = 0

        SecureLogger.info("Recording started")

        #if os(macOS)
        if let activeMic {
            if let deviceID = MicrophoneService.shared.getCoreAudioDeviceID(for: activeMic) {
                recordingDeviceID = deviceID
                if MicrophoneService.shared.getCurrentSystemDefaultInputDevice() != deviceID {
                    _ = MicrophoneService.shared.setAsSystemDefaultInput(activeMic)
                    SecureLogger.info("Selected recording microphone")
                }
            }
        }
        #endif

        let requiresConnection = activeMic.map { MicrophoneService.shared.requiresConnection($0) } ?? false
        updateRecordingState(isRecording: false, isConnecting: requiresConnection)
        startRecordingWithRecorder(fileURL: fileURL, monitorConnection: requiresConnection, activeMic: activeMic)
    }

    private func startRecordingWithRecorder(fileURL: URL, monitorConnection: Bool, activeMic: MicrophoneService.AudioDevice?) {
        if let activeMic {
            let nativeChannels = MicrophoneService.shared.getInputChannelCount(for: activeMic)
            SecureLogger.info("Recording with selected microphone", metadata: ["nativeChannels": "\(nativeChannels)"])
        }

        // Always record mono — Whisper / Parakeet expect a single-channel signal, and
        // CoreAudio downmixes stereo inputs to mono for us when AVNumberOfChannelsKey=1.
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false
        ]

        do {
            let recorder = try AudioRecorderRecoveryPolicy.makeRecorder(url: fileURL, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            recorder.record()
            audioRecorder = recorder
            recordingStartDate = Date()
            startMetering()
            if monitorConnection {
                startConnectionMonitoring()
            } else {
                updateRecordingState(isRecording: true, isConnecting: false)
            }
            SecureLogger.info("Recording file opened")
        } catch {
            SecureLogger.error("Failed to start recording", metadata: ["error": error.localizedDescription])
            currentRecordingURL = nil
            updateRecordingState(isRecording: false, isConnecting: false)
        }
    }

    func stopRecording() -> URL? {
        let duration = currentRecordingDuration()
        audioRecorder?.stop()
        lastRecordingDuration = duration
        recordingStartDate = nil
        updateRecordingState(isRecording: false, isConnecting: false)
        stopConnectionMonitoring()
        stopMetering()

        if let url = currentRecordingURL,
           duration < 1.0
        {
            try? FileManager.default.removeItem(at: url)
            currentRecordingURL = nil
            playSoundCue(.cancel)
            return nil
        }

        let url = currentRecordingURL
        currentRecordingURL = nil
        if url != nil {
            playSoundCue(.stop)
        }
        return url
    }

    func cancelRecording(playCue: Bool = true) {
        // Only a genuinely active recording should make the cancel cue. The global
        // Escape hotkey can reach here while idle (e.g. left armed after prewarm),
        // and playing the sound then surprises the user with a cue for nothing.
        // `playCue: false` lets a caller that plays its own cue (e.g. the connect
        // stall, which plays `.error`) avoid a doubled-up `.cancel` beep.
        let wasActive = isRecording || currentRecordingURL != nil

        audioRecorder?.stop()
        recordingStartDate = nil
        lastRecordingDuration = 0
        updateRecordingState(isRecording: false, isConnecting: false)
        stopConnectionMonitoring()
        stopMetering()

        if let url = currentRecordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        currentRecordingURL = nil
        if wasActive && playCue {
            playSoundCue(.cancel)
        }
    }


    func moveTemporaryRecording(from tempURL: URL, to finalURL: URL) throws {

        let directory = finalURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: directory.path) {
            try SecureDirectory.create(at: directory)
        }

        if FileManager.default.fileExists(atPath: finalURL.path) {
            try FileManager.default.removeItem(at: finalURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: finalURL)
    }

    func playRecording(url: URL) {
        // Stop current playback if any
        stopPlaying()

        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.delegate = self
            audioPlayer?.play()
            isPlaying = true
            currentlyPlayingURL = url
        } catch {
            SecureLogger.error("Failed to play recording", metadata: ["error": error.localizedDescription])
            isPlaying = false
            currentlyPlayingURL = nil
        }
    }

    func stopPlaying() {
        audioPlayer?.stop()
        audioPlayer = nil
        isPlaying = false
        currentlyPlayingURL = nil
    }

    func currentRecordingDuration() -> TimeInterval {
        guard let recordingStartDate else { return 0 }
        return max(0, Date().timeIntervalSince(recordingStartDate))
    }

    private func updateRecordingState(isRecording: Bool, isConnecting: Bool) {
        DispatchQueue.main.async {
            self.isRecording = isRecording
            self.isConnecting = isConnecting
        }
    }

    private func startConnectionMonitoring() {
        stopConnectionMonitoring()

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
        let initialFileSize: Int64 = 4096
        var growthCount = 0
        let monitoringStart = Date()
        let timeoutSeconds: TimeInterval = 5.0

        timer.setEventHandler { [weak self] in
            guard let self = self, let _ = self.audioRecorder, let url = self.currentRecordingURL else { return }

            let currentFileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            let totalGrowth = currentFileSize - initialFileSize

            if totalGrowth > 8000 {
                growthCount += 1
            }

            if growthCount >= 2 {
                self.stopConnectionMonitoring()
                self.updateRecordingState(isRecording: true, isConnecting: false)
                return
            }

            // Bail if a Bluetooth/Continuity mic disconnects mid-connect — we'd otherwise sit
            // in `.connecting` indefinitely.
            if Date().timeIntervalSince(monitoringStart) >= timeoutSeconds {
                SecureLogger.error("Connection monitor timed out, failing recording")
                self.stopConnectionMonitoring()
                self.cancelRecording()
                self.connectionFailed.send()
            }
        }
        connectionCheckTimer = timer
        timer.resume()
    }

    private func stopConnectionMonitoring() {
        connectionCheckTimer?.cancel()
        connectionCheckTimer = nil
    }

    private func startMetering() {
        stopMetering()

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: 0.05)
        timer.setEventHandler { [weak self] in
            guard let self = self, let recorder = self.audioRecorder else { return }
            recorder.updateMeters()

            let power = recorder.averagePower(forChannel: 0)
            let normalizedLevel = Self.normalizedLevel(fromDecibels: power)

            DispatchQueue.main.async {
                self.audioLevel = normalizedLevel
            }
        }

        meteringTimer = timer
        timer.resume()
    }

    private func stopMetering() {
        meteringTimer?.cancel()
        meteringTimer = nil
        DispatchQueue.main.async {
            self.audioLevel = 0
        }
    }

    private static func normalizedLevel(fromDecibels decibels: Float) -> Float {
        guard decibels.isFinite else { return 0 }
        let minimumDecibels: Float = -60
        let clamped = max(minimumDecibels, min(0, decibels))
        let linear = pow(10, clamped / 20)
        return min(1, max(0, linear * 2.2))
    }
}

extension AudioRecorder: AVAudioRecorderDelegate {
    // AVFoundation invokes delegate methods from internal queues, NOT the main
    // thread. Mutating @Published from here drops a SwiftUI runtime warning
    // and races with main-thread readers. Hop to main before touching state.
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !flag {
                self.currentRecordingURL = nil
            }
        }
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        SecureLogger.error(
            "AVAudioRecorder encode error",
            metadata: ["error": error?.localizedDescription ?? "unknown"]
        )
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Treat encode failure (disk full, FS revoked) as a recording
            // failure: tear down state so the UI doesn't sit in `.recording`
            // forever. `cancelRecording` will also stop metering + monitor.
            self.cancelRecording()
        }
    }
}

extension AudioRecorder: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.currentlyPlayingURL = nil
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        SecureLogger.error(
            "AVAudioPlayer decode error",
            metadata: ["error": error?.localizedDescription ?? "unknown"]
        )
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.currentlyPlayingURL = nil
        }
    }
}

/// Reads the default audio output device's volume so cue playback can scale proportionally.
/// Cached briefly to avoid hitting the HAL on every cue.
private enum SystemVolumeReader {
    private static var cachedScale: Double = 1.0
    private static var cachedAt: Date = .distantPast
    private static let queue = DispatchQueue(label: "olma.system-volume", qos: .utility)
    private static var refreshInFlight = false

    static func scaleFactor() -> Double {
        let isFresh = Date().timeIntervalSince(cachedAt) < 1.5
        if !isFresh {
            scheduleBackgroundRefresh()
        }
        return cachedScale
    }

    private static func scheduleBackgroundRefresh() {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        queue.async {
            let value = readVolume()
            DispatchQueue.main.async {
                cachedScale = value
                cachedAt = Date()
                refreshInFlight = false
            }
        }
    }

    private static func readVolume() -> Double {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID
        ) == noErr else { return 1.0 }

        var volume: Float32 = 1.0
        var volumeSize = UInt32(MemoryLayout<Float32>.size)
        var volumeAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &volumeAddr, 0, nil, &volumeSize, &volume) == noErr else {
            return 1.0
        }
        // Clamp to a reasonable range so cues are still audible at very low system volumes.
        return max(0.25, min(1.0, Double(volume)))
    }
}

/// Generates a short sine tone WAV at the requested frequency and writes it to the temp directory.
/// Used for layered "done" cue overlays. Cached on disk after first generation.
private func synthesizedToneURL(frequency: Double, duration: Double) -> URL? {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.othershapes.olma")
        .appendingPathComponent("synth")
    // Route through `SecureDirectory.create` so the synth cache dir gets the
    // same 0o700 permissions as every other Olma temp dir (matches the
    // pattern used for `AudioRecorder.temporaryDirectory`).
    try? SecureDirectory.create(at: tempDir)

    let filename = String(format: "tone_%.0fhz_%.0fms.wav", frequency, duration * 1000)
    let url = tempDir.appendingPathComponent(filename)
    if FileManager.default.fileExists(atPath: url.path) {
        return url
    }

    let sampleRate: Double = 44_100
    let totalSamples = Int(sampleRate * duration)
    var samples: [Int16] = []
    samples.reserveCapacity(totalSamples)

    let attackSamples = Int(sampleRate * 0.005)
    let releaseSamples = Int(sampleRate * 0.08)

    for index in 0..<totalSamples {
        let t = Double(index) / sampleRate
        let theta = 2.0 * .pi * frequency * t
        var amp = sin(theta) * 0.5

        // Linear attack/release envelope to avoid clicks.
        if index < attackSamples {
            amp *= Double(index) / Double(attackSamples)
        } else if index > totalSamples - releaseSamples {
            amp *= Double(totalSamples - index) / Double(releaseSamples)
        }

        let value = Int16(max(-1.0, min(1.0, amp)) * Double(Int16.max))
        samples.append(value)
    }

    var data = Data()
    let byteRate = UInt32(sampleRate) * 2
    let dataSize = UInt32(samples.count * 2)
    data.append("RIFF".data(using: .ascii)!)
    data.append(uint32LE(36 + dataSize))
    data.append("WAVE".data(using: .ascii)!)
    data.append("fmt ".data(using: .ascii)!)
    data.append(uint32LE(16))           // chunk size
    data.append(uint16LE(1))            // PCM format
    data.append(uint16LE(1))            // mono
    data.append(uint32LE(UInt32(sampleRate)))
    data.append(uint32LE(byteRate))
    data.append(uint16LE(2))            // block align
    data.append(uint16LE(16))           // bits per sample
    data.append("data".data(using: .ascii)!)
    data.append(uint32LE(dataSize))
    samples.withUnsafeBufferPointer { ptr in
        if let baseAddress = ptr.baseAddress {
            data.append(Data(bytes: baseAddress, count: ptr.count * MemoryLayout<Int16>.size))
        }
    }

    do {
        try data.write(to: url)
        return url
    } catch {
        return nil
    }
}

private func uint16LE(_ value: UInt16) -> Data {
    var v = value.littleEndian
    return Data(bytes: &v, count: 2)
}

private func uint32LE(_ value: UInt32) -> Data {
    var v = value.littleEndian
    return Data(bytes: &v, count: 4)
}
