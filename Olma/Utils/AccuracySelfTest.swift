#if DEBUG
import AppKit
import Foundation

/// Debug-only transcription-accuracy runner. Activates when the app is launched
/// with `--accuracy-test --accuracy-manifest <path>`. The manifest is a plain
/// text file with one absolute audio-file path per line.
///
/// The runner lets the normal launch prewarm the engine, waits until it reports
/// ready, transcribes each clip with the real pipeline
/// (`TranscriptionService.transcribeAudio`), emits one
/// `ACCURACY_JSON {"audio":"…","text":"…"}` line per clip to stdout, then exits.
///
/// Drive it from `Scripts/qa/accuracy-eval.sh`, which generates the clips from
/// known reference text, collects these lines, and scores word-error-rate
/// against a committed baseline. Output goes through `DebugStdout` (not `print`)
/// to satisfy the security scan.
enum AccuracySelfTest {
    static var isRequested: Bool { CommandLine.arguments.contains("--accuracy-test") }

    private static func arg(_ name: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static func runIfRequested() {
        guard isRequested else { return }
        guard let manifestPath = arg("--accuracy-manifest"),
              let manifest = try? String(contentsOfFile: manifestPath, encoding: .utf8) else {
            DebugStdout.line("ACCURACY_ERROR missing or unreadable --accuracy-manifest")
            exit(2)
        }
        let paths = manifest
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        Task { @MainActor in
            await waitForEngineReady()
            for path in paths {
                let url = URL(fileURLWithPath: path)
                let text = (try? await TranscriptionService.shared.transcribeAudio(
                    url: url, settings: Settings())) ?? ""
                emit(audio: path, text: text)
            }
            try? await Task.sleep(nanoseconds: 200_000_000) // let the last line flush
            exit(0)
        }
    }

    /// Polls until the active engine reports its model loaded; bails after 60s so
    /// a stuck load can't hang the run. Mirrors `LatencySelfTest.waitForEngineReady`.
    @MainActor private static func waitForEngineReady() async {
        let deadline = CFAbsoluteTimeGetCurrent() + 60.0
        while !TranscriptionService.shared.isEngineReady {
            if CFAbsoluteTimeGetCurrent() > deadline { break }
            try? await Task.sleep(nanoseconds: 20_000_000) // 20ms
        }
    }

    private static func emit(audio: String, text: String) {
        let obj: [String: Any] = ["audio": audio, "text": text]
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let json = String(data: data, encoding: .utf8) else { return }
        DebugStdout.line("ACCURACY_JSON \(json)")
    }
}
#endif
