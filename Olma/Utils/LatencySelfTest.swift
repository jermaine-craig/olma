#if DEBUG
import AppKit
import Foundation

/// Debug-only latency benchmark runner. Activates when the app is launched with
/// `--latency-test <cold|warm> --latency-audio <path>`. Measures startup +
/// first-transcribe latency on a fixed audio clip, prints one `LATENCY_JSON …`
/// line to stdout, then exits.
///
/// Modes:
///   cold — the automatic transcription prewarm is skipped (see
///          `ServiceContainer.prewarmAfterLaunch`), then ONE transcribe runs, so
///          it pays the lazy model load + cold Core ML cost.
///   warm — normal prewarm runs; after the engine reports loaded, TWO transcribes
///          run against the already-warm model.
///
/// Pill-render latency (metric 5) is measured separately via `--measure-pill-shows`
/// (`PillMeasurementRunner`). Drive all of it from `Scripts/qa/latency-bench.sh`.
/// Timestamps: epoch (`timeIntervalSince1970`) for cross-process milestones the
/// harness diffs against its own launch stamp; `CFAbsoluteTime` for in-process
/// transcribe durations.
enum LatencySelfTest {
    enum Mode: String { case cold, warm }

    static var mode: Mode? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--latency-test"), i + 1 < a.count else { return nil }
        return Mode(rawValue: a[i + 1])
    }

    /// `ServiceContainer` skips the automatic transcription prewarm in cold mode so
    /// the cold transcribe owns the model load. Reads CommandLine — safe anywhere.
    static var shouldSkipAutoPrewarm: Bool { mode == .cold }

    private static func arg(_ name: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static func runIfRequested() {
        guard let mode else { return }
        let appReadyEpoch = Date().timeIntervalSince1970
        guard let audioPath = arg("--latency-audio") else {
            DebugStdout.line("LATENCY_ERROR missing --latency-audio")
            exit(2)
        }
        let audioURL = URL(fileURLWithPath: audioPath)

        Task { @MainActor in
            var out: [String: Any] = ["mode": mode.rawValue, "appReadyEpoch": appReadyEpoch]
            switch mode {
            case .cold:
                // Let launch settle briefly so model-load + transcribe aren't
                // fighting first-frame work; prewarm is already skipped for cold.
                try? await Task.sleep(nanoseconds: 500_000_000)
                out["coldTranscribeMs"] = await timeTranscribe(audioURL)
            case .warm:
                out["prewarmCompleteEpoch"] = await waitForEngineReady()
                out["warmTranscribeMs"] = [
                    await timeTranscribe(audioURL),
                    await timeTranscribe(audioURL),
                ]
            }
            emit(out)
            try? await Task.sleep(nanoseconds: 200_000_000) // flush
            exit(0)
        }
    }

    /// Runs one transcribe and returns its wall-clock duration in ms.
    @MainActor private static func timeTranscribe(_ url: URL) async -> Double {
        let t0 = CFAbsoluteTimeGetCurrent()
        _ = try? await TranscriptionService.shared.transcribeAudio(url: url, settings: Settings())
        return (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
    }

    /// Polls until the active engine reports its model loaded, returning the epoch
    /// at which it did. Bails after 60s so a stuck load can't hang the run.
    @MainActor private static func waitForEngineReady() async -> Double {
        let deadline = CFAbsoluteTimeGetCurrent() + 60.0
        while !TranscriptionService.shared.isEngineReady {
            if CFAbsoluteTimeGetCurrent() > deadline { break }
            try? await Task.sleep(nanoseconds: 20_000_000) // 20ms
        }
        return Date().timeIntervalSince1970
    }

    private static func emit(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let json = String(data: data, encoding: .utf8) else { return }
        // FileHandle write goes straight to the fd (no stdio buffer to flush).
        DebugStdout.line("LATENCY_JSON \(json)")
    }
}
#endif
