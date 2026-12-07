import XCTest
@testable import Olma

// Locks the recording-gate precedence in `DictationViewModel.startRecording`
// (busy → model-not-ready → no-mic → record), so a reorder or an inverted guard
// can't ship green.

final class RecordingGateDecisionTests: XCTestCase {
    typealias Outcome = DictationViewModel.RecordingGateOutcome

    /// "Everything is fine" defaults; each test overrides only what it exercises.
    private func decide(
        isBusy: Bool = false,
        modelReady: Bool = true,
        hasMicrophone: Bool = true
    ) -> Outcome {
        DictationViewModel.recordingGateDecision(
            isBusy: isBusy,
            modelReady: modelReady,
            hasMicrophone: hasMicrophone
        )
    }

    // MARK: precedence

    func testBusyWinsOverEverything() {
        XCTAssertEqual(decide(isBusy: true, modelReady: false, hasMicrophone: false), .busy)
    }

    func testModelNotReadyBlocks() {
        XCTAssertEqual(decide(modelReady: false), .modelNotReady)
    }

    func testMicGateComesAfterModelGate() {
        // Model missing AND no mic → model gate wins (checked first).
        XCTAssertEqual(decide(modelReady: false, hasMicrophone: false), .modelNotReady)
    }

    func testNoMicrophoneBlocksWhenOtherwiseClear() {
        XCTAssertEqual(decide(modelReady: true, hasMicrophone: false), .noMicrophone)
    }

    // MARK: happy path

    func testAllClearProceeds() {
        XCTAssertEqual(decide(), .proceed)
    }
}
