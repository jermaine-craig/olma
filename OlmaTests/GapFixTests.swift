import XCTest
@testable import Olma

// Regression tests for a ship-blocking gap found in the 2026-06-20
// full-codebase gap review:
//   #1 the no-speech sentinel leaking into the user's field

// MARK: - Bug #1: empty / no-speech transcript must never reach the user's field

/// The on-device engine used to substitute the literal string
/// "No speech detected in the audio" for an empty result, which then got
/// post-processed, pasted into the focused field, saved to History, and
/// counted in stats. An empty result must stay empty so the pipeline drops it.
final class TranscriptNormalizationTests: XCTestCase {
    func testEmptyResultStaysEmpty() {
        XCTAssertEqual(FluidAudioEngine.normalizeTranscript("", useAsianAutocorrect: false), "")
    }

    func testWhitespaceOnlyResultStaysEmpty() {
        XCTAssertEqual(FluidAudioEngine.normalizeTranscript("   \n\t  ", useAsianAutocorrect: false), "")
    }

    func testNeverFabricatesAHumanReadableSentinel() {
        // The exact regression: no placeholder sentence is invented for silence.
        let out = FluidAudioEngine.normalizeTranscript("", useAsianAutocorrect: false)
        XCTAssertFalse(out.lowercased().contains("no speech"),
                       "Engine must not fabricate a placeholder sentence for silence")
    }

    func testRealSpeechIsTrimmedButPreserved() {
        XCTAssertEqual(FluidAudioEngine.normalizeTranscript("  hello world  ", useAsianAutocorrect: false),
                       "hello world")
    }
}

/// The view model must treat empty/whitespace transcripts as "no speech":
/// not insertable, so it skips the paste + persistence + stats writes.
final class InsertableTranscriptTests: XCTestCase {
    func testEmptyIsNotInsertable() {
        XCTAssertFalse(DictationViewModel.isInsertableTranscript(""))
    }

    func testWhitespaceOnlyIsNotInsertable() {
        XCTAssertFalse(DictationViewModel.isInsertableTranscript("  \n  \t"))
    }

    func testRealTextIsInsertable() {
        XCTAssertTrue(DictationViewModel.isInsertableTranscript("hello"))
    }

    func testTextWithLeadingWhitespaceIsInsertable() {
        XCTAssertTrue(DictationViewModel.isInsertableTranscript("  hello"))
    }
}

/// The `.noSpeech` pill state must have a defined layout width — a regression
/// guard that the exhaustive `RecordingState` switches keep handling it.
@MainActor
final class NoSpeechPillLayoutTests: XCTestCase {
    func testNoSpeechHasPositivePillWidth() {
        XCTAssertGreaterThan(IndicatorWindowLayout.pillWidth(for: .noSpeech, isMinimal: false), 0)
    }
}

// MARK: - Bug #3: a transcription failure must surface a pill, not vanish silently

/// When transcription throws, the catch block plays an error beep and writes a
/// failed History row — but the terminal block used to only ever show `.done`
/// (for a completion notice) or silently dismiss. A failure hit neither, so the
/// pill just disappeared and a paying user got no feedback that dictation broke.
/// The terminal outcome is now a pure decision: failure outranks completion
/// notices (a failed run has nothing to "note"), which outrank a clean dismiss.
final class TerminalPillOutcomeTests: XCTestCase {
    typealias Outcome = DictationViewModel.TerminalPillOutcome

    private func outcome(
        failed: Bool = false,
        saveFailed: Bool = false,
        insertFailed: Bool = false,
        insertSkippedAccessibility: Bool = false,
        rewriteSkipped: Bool = false
    ) -> Outcome {
        DictationViewModel.terminalPillOutcome(
            transcriptionFailed: failed,
            saveFailed: saveFailed,
            insertFailed: insertFailed,
            insertSkippedAccessibility: insertSkippedAccessibility,
            rewriteSkipped: rewriteSkipped
        )
    }

    func testFailureShowsFailedPill() {
        XCTAssertEqual(outcome(failed: true), .failed)
    }

    func testFailureWinsOverCompletionNotices() {
        // A run that threw has no transcript to report a notice about — failure wins.
        XCTAssertEqual(
            outcome(failed: true, insertSkippedAccessibility: true, rewriteSkipped: true),
            .failed)
    }

    func testSaveFailureShowsSaveFailedPill() {
        // Transcription succeeded and pasted, but the History save threw — distinct
        // from a transcription failure so the copy isn't misleading (issue #29).
        XCTAssertEqual(outcome(saveFailed: true), .saveFailed)
    }

    func testTranscriptionFailureOutranksSaveFailure() {
        // A thrown transcription never reaches the save, so transcription failure wins.
        XCTAssertEqual(outcome(failed: true, saveFailed: true), .failed)
    }

    func testSaveFailureOutranksCompletionNotices() {
        // The user should know their text isn't in History before a softer notice.
        XCTAssertEqual(
            outcome(saveFailed: true, insertSkippedAccessibility: true, rewriteSkipped: true),
            .saveFailed)
    }

    func testInsertFailureShowsPasteFailedPill() {
        // The pasteboard write failed, so the text never landed — surface it
        // distinctly instead of a false "Done" (issue #30).
        XCTAssertEqual(outcome(insertFailed: true), .pasteFailed)
    }

    func testSaveFailureOutranksPasteFailure() {
        // Both the save and the paste failed: don't claim "Saved to History" when the
        // row never saved — the save-failure pill wins (issue #29 + #30 precedence).
        XCTAssertEqual(outcome(saveFailed: true, insertFailed: true), .saveFailed)
    }

    func testTranscriptionFailureOutranksPasteFailure() {
        // A thrown transcription never reaches the paste, so transcription failure wins.
        XCTAssertEqual(outcome(failed: true, insertFailed: true), .failed)
    }

    func testPasteFailureOutranksCompletionNotices() {
        // Text that didn't land at all is more important than a softer AX/rewrite hint.
        XCTAssertEqual(
            outcome(insertFailed: true, insertSkippedAccessibility: true, rewriteSkipped: true),
            .pasteFailed)
    }

    func testAccessibilitySkipShowsCompletionNotice() {
        XCTAssertEqual(outcome(insertSkippedAccessibility: true), .completionNotice)
    }

    func testRewriteSkipShowsCompletionNotice() {
        XCTAssertEqual(outcome(rewriteSkipped: true), .completionNotice)
    }

    func testCleanSuccessDismisses() {
        XCTAssertEqual(outcome(), .dismiss)
    }
}

/// The `.failed` pill state must have a defined layout width — regression guard
/// that the exhaustive `RecordingState` switches keep handling it.
@MainActor
final class FailedPillLayoutTests: XCTestCase {
    func testFailedHasPositivePillWidth() {
        XCTAssertGreaterThan(IndicatorWindowLayout.pillWidth(for: .failed, isMinimal: false), 0)
    }

    func testSaveFailedHasPositivePillWidth() {
        // The save-failure pill state (issue #29) must be handled by every exhaustive
        // `RecordingState` switch, including the layout width mapping.
        XCTAssertGreaterThan(IndicatorWindowLayout.pillWidth(for: .saveFailed, isMinimal: false), 0)
    }

    func testPasteFailedHasPositivePillWidth() {
        // The paste-failure pill state (issue #30) must be handled by every exhaustive
        // `RecordingState` switch, including the layout width mapping.
        XCTAssertGreaterThan(IndicatorWindowLayout.pillWidth(for: .pasteFailed, isMinimal: false), 0)
    }
}

/// The elapsed-seconds counter on a long model warm-up ("Warming up Olma… 12s",
/// issue #25): hidden for quick warm-ups, then whole seconds once past the
/// threshold so a long first-after-update transcribe never looks stuck.
final class WarmingElapsedLabelTests: XCTestCase {
    func testNoLabelBelowThreshold() {
        XCTAssertNil(DictationViewModel.warmingElapsedLabel(forElapsed: 0))
        XCTAssertNil(DictationViewModel.warmingElapsedLabel(forElapsed: 3.9))
    }

    func testLabelAtAndPastThreshold() {
        XCTAssertEqual(DictationViewModel.warmingElapsedLabel(forElapsed: 4), "4s")
        XCTAssertEqual(DictationViewModel.warmingElapsedLabel(forElapsed: 12.7), "12s")
        XCTAssertEqual(DictationViewModel.warmingElapsedLabel(forElapsed: 59), "59s")
    }
}
