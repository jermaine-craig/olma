import AVFoundation
import ApplicationServices
import XCTest
@testable import Olma

/// End-to-end QA harness: drives the real product loop (scripted speech →
/// transcription plumbing → post-processing → output) and asserts the exact text
/// a user would get. Run on every feature build. Add coverage by appending to
/// `scenarios` — one line per feature.
///
/// Run just this suite:
///   Scripts/qa/run-qa.sh
/// or:
///   xcodebuild test -scheme Olma -destination 'platform=macOS,arch=arm64' \
///     -only-testing:OlmaTests/OlmaQAScenarioTests
@MainActor
final class OlmaQAScenarioTests: XCTestCase {

    private var snapshot: PreferencesSnapshot!
    private var fixtureAudio: URL!

    override func setUp() async throws {
        try await super.setUp()
        snapshot = PreferencesSnapshot()
        fixtureAudio = try OlmaQAHarness.makeSilentFixtureAudio()
    }

    override func tearDown() async throws {
        snapshot.restore()
        if let fixtureAudio { try? FileManager.default.removeItem(at: fixtureAudio) }
        try await super.tearDown()
    }

    // MARK: - Scenarios (add a feature → add a line)

    private static let scenarios: [QAScenario] = [
        QAScenario(
            name: "plain dictation autocapitalises the first word",
            spoken: "hello world",
            expect: "Hello world"
        ),
        QAScenario(
            name: "already-capitalised text is left intact",
            spoken: "Olma pastes text",
            expect: "Olma pastes text"
        ),
        QAScenario(
            name: "empty transcript yields empty output without crashing",
            spoken: "",
            expect: ""
        ),
        QAScenario(
            name: "find/replace pair is applied before capitalisation",
            spoken: "i love olama",
            replacements: ["olama": "Olma"],
            expect: "I love Olma"
        ),
        QAScenario(
            name: "find/replace fixes a mis-transcription mid-sentence",
            spoken: "teh cat sat down",
            replacements: ["teh": "the"],
            expect: "The cat sat down"
        ),
        QAScenario(
            name: "vocabulary hint normalises casing of a known term",
            spoken: "i pushed to github today",
            vocabulary: ["GitHub"],
            expect: "I pushed to GitHub today"
        ),
    ]

    // MARK: - The harness pass

    func testAllScenariosProduceExpectedOutput() async throws {
        for scenario in Self.scenarios {
            snapshot.apply(scenario)
            let output = try await OlmaQAHarness.runPipeline(scenario, fixtureAudio: fixtureAudio)

            XCTContext.runActivity(named: scenario.name) { _ in
                XCTAssertEqual(
                    output.rawTranscript, scenario.spokenTranscript,
                    "[\(scenario.name)] transcription plumbing changed the raw transcript"
                )
                XCTAssertEqual(
                    output.processedText, scenario.expectedOutput,
                    "[\(scenario.name)] post-processing produced unexpected text"
                )
                XCTAssertFalse(
                    output.failedSteps.contains("llm"),
                    "[\(scenario.name)] a non-rewriting mode should never run (or fail) the LLM step"
                )
            }
        }
    }

    // MARK: - Failure handling

    func testTranscriptionFailureSurfacesAsThrownError() async throws {
        snapshot.apply(Self.scenarios[0])
        TranscriptionService.shared.installEngineForTesting(
            FakeTranscriptionEngine(throwing: FakeTranscriptionEngine.Failure.engineExploded)
        )
        do {
            _ = try await TranscriptionService.shared.transcribeAudio(
                url: fixtureAudio, settings: Settings()
            )
            XCTFail("A throwing engine must surface as a thrown error, not a silent empty transcript")
        } catch {
            // Expected: the error propagates so DictationViewModel can show the
            // failure pill instead of pasting nothing.
        }
    }

    /// A user cancel (Escape / stopForce) surfaces a `CancellationError` from the
    /// transcription work. `transcribeAudio` must re-throw it *as* a cancellation,
    /// not relabel it `TranscriptionError.processingFailed`. Otherwise the caller's
    /// `catch is CancellationError` cleanup branch never runs and an Esc-to-cancel
    /// is wrongly treated as a failure: spurious "Transcription failed" pill + error
    /// sound and a junk History row (issues #56/#64/#66).
    func testCancellationSurfacesAsCancellationNotFailure() async throws {
        snapshot.apply(Self.scenarios[0])
        TranscriptionService.shared.installEngineForTesting(
            FakeTranscriptionEngine(throwing: CancellationError())
        )
        do {
            _ = try await TranscriptionService.shared.transcribeAudio(
                url: fixtureAudio, settings: Settings()
            )
            XCTFail("A cancelled transcription must throw, not return a transcript")
        } catch is CancellationError {
            // Expected: the cancel flows through as a cancellation, so the caller
            // cleans up quietly (no failure pill, no History row).
        } catch {
            XCTFail("A user cancel must surface as CancellationError, not \(type(of: error)) (\(error))")
        }
    }

    // MARK: - Rewrite-mode integration (graceful degradation)

    /// A rewriting mode (Email/Formatted) runs the on-device model when Apple
    /// Intelligence is available, and otherwise falls back to the raw transcript. Either way the pipeline must
    /// never crash or drop the user's words. The model's actual wording is
    /// non-deterministic, so we assert the *wiring*, not the content.
    func testRewriteModeNeverDropsTextAndDegradesGracefully() async throws {
        let rewriteScenario = QAScenario(
            name: "rewrite mode",
            spoken: "hello there team",
            modeKey: "formatted",
            expect: "" // unused — assertions are hardware-aware below
        )
        snapshot.apply(rewriteScenario)

        guard ModeStore.shared.selectedMode.key == "formatted",
              ModeStore.shared.selectedMode.provider != .none else {
            throw XCTSkip("Formatted rewriting mode not present in this install")
        }

        let output = try await OlmaQAHarness.runPipeline(rewriteScenario, fixtureAudio: fixtureAudio)

        // Rewriting is free and uncapped — it runs whenever the on-device
        // model is available.
        let rewriteCouldRun = OnDeviceRewriteAvailability.current.isAvailable

        XCTAssertFalse(
            output.processedText.isEmpty,
            "Rewrite mode must never paste empty text"
        )
        if !rewriteCouldRun {
            // No rewrite path available → must fall back to the raw transcript,
            // autocapitalised. The user still gets their words verbatim.
            XCTAssertEqual(
                output.processedText, "Hello there team",
                "When the on-device rewrite can't run, the raw transcript must survive unchanged"
            )
        }
    }

    // MARK: - True end-to-end: text lands in a real field

    /// The deterministic scenarios above stop at the processed string. This one
    /// goes the last mile a human sees: paste the harness output into a live
    /// TextEdit window and read it back via accessibility. Skipped automatically
    /// when Accessibility isn't granted (headless CI), since the
    /// `ClipboardUtilPasteIntegrationTests` matrix already covers paste mechanics.
    func testHarnessOutputLandsInRealTextField() async throws {
        let scenario = Self.scenarios[0] // "hello world" → "Hello world"
        snapshot.apply(scenario)
        let output = try await OlmaQAHarness.runPipeline(scenario, fixtureAudio: fixtureAudio)

        let textEdit = try TextEditProbe.openFocusedDocument() // throws XCTSkip if untrusted
        defer { textEdit.forceTerminate() }

        let result = ClipboardUtil.insertText(
            output.processedText, targetProcessIdentifier: textEdit.processIdentifier
        )
        guard result == .pasted else {
            throw XCTSkip("Paste not performed (\(result)) — covered by ClipboardUtilPasteIntegrationTests")
        }
        Thread.sleep(forTimeInterval: 0.6)

        let pasted = TextEditProbe.readValue(pid: textEdit.processIdentifier)
        XCTAssertEqual(
            pasted, output.processedText,
            "The text a user dictates must appear verbatim in the focused field"
        )
    }
}
