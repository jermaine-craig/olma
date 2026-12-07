import AVFoundation
import Foundation

/// Policy and helpers for recovering from transient audio-input failures
/// during recorder construction. Bluetooth devices (AirPods especially) post
/// a handshake completion notification *just before* the input is actually
/// ready to write, so the first `AVAudioRecorder(url:settings:)` call after a
/// connect event can fail with a transient OSStatus. A single short retry
/// almost always succeeds.
///
/// Mirrors the shape of TypeWhisper's `AudioEngineRecoveryPolicy` but scoped
/// to what `AVAudioRecorder` (not `AVAudioEngine`) needs.
enum AudioRecorderRecoveryPolicy {
    /// Single short retry on the main thread keeps UI responsive while
    /// absorbing the typical BT handshake hiccup.
    static let retryBackoff: [TimeInterval] = [0.05]

    /// Errors known to recover after a short wait. Pattern-matches on both
    /// localized description and `NSError` code because AVFoundation surfaces
    /// the same underlying OSStatus through different paths.
    static func isRetryable(_ error: Error) -> Bool {
        let nsError = error as NSError
        let detail = nsError.localizedDescription.lowercased()

        if detail.contains("config change pending")
            || detail.contains("format mismatch")
            || detail.contains("-10868")
            || detail.contains("-10877")
            || detail.contains("not in use") {
            return true
        }

        if nsError.domain == NSOSStatusErrorDomain {
            let osStatus = OSStatus(nsError.code)
            if osStatus == kAudioUnitErr_FormatNotSupported
                || osStatus == kAudioUnitErr_InvalidElement {
                return true
            }
        }

        return false
    }

    /// Constructs an `AVAudioRecorder` with bounded retries on transient
    /// errors. Returns the recorder on success; rethrows the final error on
    /// failure.
    static func makeRecorder(url: URL, settings: [String: Any]) throws -> AVAudioRecorder {
        var lastError: Error?
        for delay in [0.0] + retryBackoff {
            if delay > 0 {
                Thread.sleep(forTimeInterval: delay)
            }
            do {
                return try AVAudioRecorder(url: url, settings: settings)
            } catch {
                if !isRetryable(error) { throw error }
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "Olma.AudioRecorderRecovery", code: -1)
    }
}
