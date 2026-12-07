#if DEBUG
import AppKit
import Foundation

/// Debug-only harness for autonomous pill-latency measurement. Activates when the app
/// is launched with `--measure-pill-shows N`. Fires N synthetic shows along the same
/// code path the hotkey takes (`IndicatorWindowManager.shared.show()` →
/// `DictationViewModel.startRecording()`), then exits. Combine with `log show` to
/// collect cold and warm `PillLatencyTracker` numbers without manual triggering.
@MainActor
enum PillMeasurementRunner {
    /// Time before the first synthetic show. Long enough for AppDelegate launch work
    /// (status item, prebuild, microphone enumeration) to settle so we capture a real
    /// cold show rather than measurement-tooling artefacts.
    private static let initialSettleDelay: UInt64 = 1_500_000_000

    /// Time between synthetic shows. Tight enough to keep the AppKit/CA path warm
    /// (so shows ≥2 land in the warm regime), loose enough that the previous show's
    /// CADisplayLink callback has fired and the panel has been hidden cleanly.
    private static let interShowDelay: UInt64 = 600_000_000

    /// Time after the final show before calling `exit(0)`, so the last
    /// visible-render log line and signpost interval flush to the unified log.
    private static let finalFlushDelay: UInt64 = 1_500_000_000

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--measure-pill-shows"),
              idx + 1 < args.count,
              let count = Int(args[idx + 1]),
              count > 0
        else { return }

        SecureLogger.info("PillMeasurementRunner starting", metadata: ["shows": String(count)])

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: initialSettleDelay)
            for index in 1...count {
                runOneShow(index: index)
                try? await Task.sleep(nanoseconds: interShowDelay)
            }
            try? await Task.sleep(nanoseconds: finalFlushDelay)
            SecureLogger.info("PillMeasurementRunner done")
            exit(0)
        }
    }

    private static func runOneShow(index: Int) {
        PillLatencyTracker.shared.markTrigger()
        let vm = IndicatorWindowManager.shared.show()
        vm.startRecording()
        // Hide the pill ~300ms after trigger — long enough for CADisplayLink
        // visible-render callback + a few extra vsyncs, short enough that the next
        // synthetic show lands while the panel/window-server state is still warm.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            IndicatorWindowManager.shared.stopForce()
        }
    }
}
#endif
