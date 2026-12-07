import XCTest
import FoundationModels
@testable import Olma

/// Latency bench for the on-device rewrite (Apple Foundation Models).
///
/// Formatting wall time on the small on-device model is `prefill` (processing the
/// instructions + prompt) `+ generation` (producing output tokens one at a time).
/// This bench isolates two levers against the REAL production instruction/prompt
/// builders (`LLMRewriteService.onDeviceInstructions` / `.userPrompt`):
///
///   1. Prewarm strategy — none vs bare `prewarm()` vs `prewarm(promptPrefix:)`.
///      The prefix form precomputes the instruction KV cache during the recording
///      window, so the prefill is off the critical path. Delta bare→prefix is the
///      fix-1 win.
///   2. `maximumResponseTokens` — a cap sweep proving generation time tracks the
///      token ceiling, so the cap (fix 2) bounds the tail.
///
/// It measures `respond()` wall time only (prewarm + its settle sleep are outside
/// the timed region, modelling the real recording window). Non-deterministic model
/// output means per-run variance; we report the MEDIAN of a few reps and never
/// assert on relative speed — the value is the table written to
/// `output/rewrite-latency-bench.md` (gitignored) and echoed to the run log.
///
/// FINDING (2026-07-03): on-device respond() latency here is dominated by system
/// state (thermal, memory pressure, model residency) and swings by SECONDS
/// run-to-run — a fresh run measured ~1.3–6.6s, a back-to-back run 8–30s for the
/// same work. So the sub-second prefill delta from `prewarm(promptPrefix:)` sits
/// below this bench's noise floor and can't be resolved here. Trust this bench for
/// GROSS comparisons (token-cap behaviour, warm vs cold) — not for small prewarm
/// deltas. The reliable latency levers are UX timing (the formatting floor) and
/// structural changes (model residency, streaming), not prefill-token shaving.
///
/// NOT part of the fast/CI suite: needs Apple Intelligence available + seconds per
/// call (a full run is many minutes). Skips cleanly otherwise.
///
/// Run on a capable, entitled Mac:
///   Scripts/qa/run-qa.sh RewriteLatencyBench
@available(macOS 26.0, *)
@MainActor
final class RewriteLatencyBench: XCTestCase {

    // Reps per (fixture, config). Median smooths the model's run-to-run variance
    // without ballooning wall time (each call is seconds).
    private static let reps = 6
    // Settle window after prewarm before the timed respond, matching Apple's
    // guidance (prewarm needs ≥1s to land) and the real record→transcribe gap.
    private static let prewarmSettle: UInt64 = 1_200_000_000

    private var snapshot: PreferencesSnapshot!

    override func setUp() async throws {
        try await super.setUp()
        snapshot = PreferencesSnapshot()
        // Fixed email prefs so instruction length is stable across the run.
        AppPreferences.shared.emailGreeting = "Hi"
        AppPreferences.shared.emailSignoff = "Jermaine"
    }

    override func tearDown() async throws {
        snapshot.restore()
        try await super.tearDown()
    }

    private func requireOnDeviceRewrite() throws {
        guard OnDeviceRewriteAvailability.current.isAvailable else {
            throw XCTSkip("On-device rewrite unavailable (Apple Intelligence off / ineligible) — bench needs a capable Mac")
        }
    }

    // MARK: - Fixtures

    private struct Fixture {
        let name: String
        let modeKey: String   // "email" | "formatted"
        let input: String
    }

    private static let fixtures: [Fixture] = [
        Fixture(
            name: "email — short",
            modeKey: "email",
            input: "hey can you let sarah know the q3 budget looks good but i want to double check the marketing line before friday thanks"
        ),
        Fixture(
            name: "formatted — long ramble",
            modeKey: "formatted",
            input: "so for the launch we need to do a bunch of things first the landing page needs finishing then we have to write the email sequence also line up some beta testers oh and the pricing page needs updating and i think that's everything but we should also sort out the analytics and maybe draft a short announcement for the newsletter"
        ),
    ]

    private enum Prewarm: String {
        case none = "cold (no prewarm)"
        case bare = "warm-bare prewarm()"       // current production
        case prefix = "warm-prefix prewarm(prefix:)"  // fix 1
    }

    // MARK: - Bench

    /// Fix 1: prewarm strategy — bare `prewarm()` vs `prewarm(promptPrefix:)`,
    /// measured in STEADY STATE. The two configs are interleaved and the order is
    /// alternated every rep, so neither is systematically warmer (an earlier,
    /// fixed-order version made the last-run config look faster — a warm-up
    /// artefact, not a real win). Reports median + spread so noise is visible.
    func testPrewarmStrategy() async throws {
        try requireOnDeviceRewrite()
        // Two warm-ups to reach steady state before any measured call, so the
        // one-time model spin-up doesn't land on the first config.
        try await warmUpProcess()
        try await warmUpProcess()

        var table = "# Rewrite latency bench — prewarm strategy (steady state)\n\n"
        table += "\(Self.reps) reps · respond() wall time (ms) · interleaved + order-alternated · lower is better\n\n"
        table += "| fixture | \(Prewarm.bare.rawValue) median (min–max) | \(Prewarm.prefix.rawValue) median (min–max) | bare→prefix |\n"
        table += "|---|---:|---:|---:|\n"

        for fixture in Self.fixtures {
            let mode = try modeFor(fixture)
            var bare: [Double] = []
            var prefix: [Double] = []
            for rep in 0..<Self.reps {
                // Alternate which config runs first each rep to cancel any
                // "the second call is warmer" bias.
                if rep % 2 == 0 {
                    bare.append(try await respondOnce(mode: mode, text: fixture.input, prewarm: .bare, maxTokens: nil).0)
                    prefix.append(try await respondOnce(mode: mode, text: fixture.input, prewarm: .prefix, maxTokens: nil).0)
                } else {
                    prefix.append(try await respondOnce(mode: mode, text: fixture.input, prewarm: .prefix, maxTokens: nil).0)
                    bare.append(try await respondOnce(mode: mode, text: fixture.input, prewarm: .bare, maxTokens: nil).0)
                }
            }
            let mb = median(bare), mp = median(prefix)
            let delta = mb - mp
            let pct = mb > 0 ? (delta / mb) * 100 : 0
            table += String(
                format: "| %@ | %.0f (%.0f–%.0f) | %.0f (%.0f–%.0f) | %.0f (%.0f%%) |\n",
                fixture.name,
                mb, bare.min() ?? 0, bare.max() ?? 0,
                mp, prefix.min() ?? 0, prefix.max() ?? 0,
                delta, pct
            )
        }

        writeCapture(table, to: "rewrite-latency-prewarm.md")
        NSLog("\n%@", table)   // echo to the xcodebuild log so the runner can read it
    }

    /// Fix 2: token cap. On one fixture, median respond() ms + output length for
    /// maximumResponseTokens ∈ {64, 256, uncapped}. Time tracking the cap proves
    /// the knob bounds generation time (the tail-latency guard).
    func testTokenCapSweep() async throws {
        try requireOnDeviceRewrite()
        try await warmUpProcess()

        let fixture = Self.fixtures[1]   // the long one, most generation to bound
        let mode = try modeFor(fixture)

        var table = "# Rewrite latency bench — token cap sweep\n\n"
        table += "Fixture: \(fixture.name) · warm-prefix · median of \(Self.reps) reps\n\n"
        table += "| maximumResponseTokens | respond ms | output chars |\n"
        table += "|---|---:|---:|\n"

        for cap in [64, 256, nil] as [Int?] {
            var msTotal = 0.0
            var charsTotal = 0
            var samples: [Double] = []
            for _ in 0..<Self.reps {
                let (ms, chars) = try await respondOnce(mode: mode, text: fixture.input, prewarm: .prefix, maxTokens: cap)
                samples.append(ms)
                msTotal += ms
                charsTotal += chars
            }
            let label = cap.map(String.init) ?? "uncapped"
            table += String(
                format: "| %@ | %.0f | %d |\n",
                label, median(samples), charsTotal / Self.reps
            )
        }

        writeCapture(table, to: "rewrite-latency-tokencap.md")
        NSLog("\n%@", table)
    }

    // MARK: - Measurement

    /// One measured rewrite: builds a fresh session with the real production
    /// instructions, applies the prewarm strategy (settle sleep outside the timed
    /// region), then times `respond()`. Returns (respond ms, output char count).
    private func respondOnce(mode: DictationMode, text: String, prewarm: Prewarm, maxTokens: Int?) async throws -> (Double, Int) {
        let instructions = LLMRewriteService.onDeviceInstructions(for: mode)
        let session = LanguageModelSession(instructions: instructions)

        switch prewarm {
        case .none:
            break
        case .bare:
            session.prewarm()
            try await Task.sleep(nanoseconds: Self.prewarmSettle)
        case .prefix:
            // "Dictation:\n" is the stable head of the non-relay prompt
            // (`LLMRewriteService.userPrompt`), so caching it plus the instructions
            // covers everything up to the dictated words.
            session.prewarm(promptPrefix: Prompt("Dictation:\n"))
            try await Task.sleep(nanoseconds: Self.prewarmSettle)
        }

        let options: GenerationOptions = maxTokens.map {
            GenerationOptions(temperature: 0.2, maximumResponseTokens: $0)
        } ?? GenerationOptions(temperature: 0.2)

        let prompt = LLMRewriteService.userPrompt(text: text, mode: mode)
        let start = Date()
        let response = try await session.respond(to: prompt, options: options)
        let ms = Date().timeIntervalSince(start) * 1000
        return (ms, response.content.count)
    }

    /// One throwaway model call so the process-wide one-time model load doesn't
    /// land inside a measured config and skew the first comparison.
    private func warmUpProcess() async throws {
        let mode = try modeFor(Self.fixtures[0])
        _ = try await respondOnce(mode: mode, text: "warm up the model", prewarm: .none, maxTokens: 64)
    }

    // MARK: - Helpers

    private func modeFor(_ fixture: Fixture) throws -> DictationMode {
        guard let mode = DictationMode.defaults.first(where: { $0.key == fixture.modeKey }) else {
            throw XCTSkip("Mode '\(fixture.modeKey)' not found")
        }
        return mode
    }

    private func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    private func writeCapture(_ text: String, to fileName: String) {
        let outputDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // OlmaTests
            .deletingLastPathComponent()   // project root
            .appendingPathComponent("output", isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        try? text.write(to: outputDir.appendingPathComponent(fileName), atomically: true, encoding: .utf8)
    }
}
