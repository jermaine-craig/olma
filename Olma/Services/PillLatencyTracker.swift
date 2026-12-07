import AppKit
import Foundation
import OSLog
import QuartzCore

/// Measures the latency from a user trigger (hotkey / Speak button) to the recorder pill
/// being visible and in the recording state. The first show after launch is logged as
/// `cold=true` so we can track cold-show p50 separately from warm-show p50.
///
/// Two signals are recorded per show:
/// - **trigger → recording state** (synchronous code-path latency)
/// - **trigger → next vsync** (approximate first-frame-on-screen latency via `CADisplayLink`)
///
/// Each show also opens an `OSSignposter` interval named `PillShow` with an event at the
/// state-flip and an end at the CA commit. Open Instruments → Points of Interest, filter
/// by category `PillLatency`, to inspect outliers.
///
/// Not main-actor isolated: `markTrigger()` must be callable synchronously from the
/// keypress callback before any Task hop, which would add a runloop tick to the measured
/// latency. State is protected with an `NSLock`; contention is negligible (≤3 calls per show).
final class PillLatencyTracker: @unchecked Sendable {
    static let shared = PillLatencyTracker()

    private static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "com.othershapes.olma",
        category: "PillLatency"
    )

    private let lock = NSLock()
    private var triggerTime: CFAbsoluteTime?
    private var showCount: Int = 0
    private var didMarkAppeared = false
    private var didMarkRecording = false
    private var currentSignpostID: OSSignpostID?
    private var currentSignpostState: OSSignpostIntervalState?

    private init() {}

    func markTrigger() {
        let now = CFAbsoluteTimeGetCurrent()

        // Close any interval the previous trigger left open. When a pill is aborted
        // before its probe runs (a recording-gate early-return, cancel, etc.),
        // markRecording's probe never fires, so the prior "PillShow" interval was
        // never ended. Without this, each abort leaks an unbalanced begin/end in
        // Instruments traces. (Pure tooling fidelity — no app behaviour changes.)
        lock.lock()
        let stale = currentSignpostState
        currentSignpostState = nil
        lock.unlock()
        if let stale {
            Self.signposter.endInterval("PillShow", stale)
        }

        let id = Self.signposter.makeSignpostID()
        let state = Self.signposter.beginInterval("PillShow", id: id)

        lock.lock()
        triggerTime = now
        showCount += 1
        didMarkAppeared = false
        didMarkRecording = false
        currentSignpostID = id
        currentSignpostState = state
        lock.unlock()
    }

    func markAppeared() {
        lock.lock()
        let t0 = triggerTime
        let already = didMarkAppeared
        if !already { didMarkAppeared = true }
        let count = showCount
        let id = currentSignpostID
        lock.unlock()

        guard let t0, !already else { return }
        if let id {
            Self.signposter.emitEvent("Appeared", id: id)
        }
        log(label: "Pill render latency (trigger → onAppear)", t0: t0, count: count)
    }

    func markRecording() {
        lock.lock()
        let t0 = triggerTime
        let already = didMarkRecording
        if !already { didMarkRecording = true }
        let count = showCount
        let id = currentSignpostID
        lock.unlock()

        guard let t0, !already else { return }
        if let id {
            Self.signposter.emitEvent("RecordingState", id: id)
        }
        log(label: "Pill ready-to-record latency (trigger → recording state)", t0: t0, count: count)
        scheduleVisibleRenderLog(t0: t0, count: count)
    }

    /// Schedules a one-shot `CADisplayLink` on the main screen. The callback fires on the
    /// next vsync after `markRecording()`, which is the closest we can get to "pixels on
    /// screen" without polling the window server. Avoids the trap of
    /// `CATransaction.setCompletionBlock`, which fires only after spring animations on
    /// the recording-state transition fully settle (~500ms) and so massively over-reports
    /// the user-perceived render latency.
    private func scheduleVisibleRenderLog(t0: CFAbsoluteTime, count: Int) {
        guard let screen = NSScreen.main else { return }
        DispatchQueue.main.async {
            let probe = VisibleRenderProbe(t0: t0, count: count, tracker: self)
            let link = screen.displayLink(target: probe, selector: #selector(VisibleRenderProbe.tick(_:)))
            probe.link = link
            link.add(to: .main, forMode: .common)
        }
    }

    fileprivate func endSignpostIntervalForProbe() {
        lock.lock()
        let state = currentSignpostState
        currentSignpostState = nil
        currentSignpostID = nil
        lock.unlock()

        if let state {
            Self.signposter.endInterval("PillShow", state)
        }
    }

    private func log(label: String, t0: CFAbsoluteTime, count: Int) {
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        SecureLogger.info(
            label,
            metadata: [
                "elapsed_ms": String(format: "%.1f", elapsedMs),
                "show": String(count),
                "cold": count == 1 ? "true" : "false"
            ]
        )
    }
}

private final class VisibleRenderProbe: NSObject {
    let t0: CFAbsoluteTime
    let count: Int
    weak var tracker: PillLatencyTracker?
    var link: CADisplayLink?

    init(t0: CFAbsoluteTime, count: Int, tracker: PillLatencyTracker) {
        self.t0 = t0
        self.count = count
        self.tracker = tracker
        super.init()
    }

    @objc func tick(_ sender: CADisplayLink) {
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        SecureLogger.info(
            "Pill visible-render latency (trigger → next vsync)",
            metadata: [
                "elapsed_ms": String(format: "%.1f", elapsedMs),
                "show": String(count),
                "cold": count == 1 ? "true" : "false"
            ]
        )
        tracker?.endSignpostIntervalForProbe()
        sender.invalidate()
        link = nil
    }
}
