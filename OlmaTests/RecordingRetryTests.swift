import XCTest
@testable import Olma

final class RecordingRetryTests: XCTestCase {

    // MARK: canRetry
    func testCanRetryOnlyWhenFailedAndAudioExists() {
        XCTAssertTrue(ContentViewModel.canRetry(status: .failed, audioExists: true))
        XCTAssertFalse(ContentViewModel.canRetry(status: .failed, audioExists: false)) // audio gone
        XCTAssertFalse(ContentViewModel.canRetry(status: .completed, audioExists: true)) // not failed
        XCTAssertFalse(ContentViewModel.canRetry(status: .transcribing, audioExists: true)) // mid-run
        XCTAssertFalse(ContentViewModel.canRetry(status: .pending, audioExists: true))
        XCTAssertFalse(ContentViewModel.canRetry(status: .converting, audioExists: true))
    }

    // MARK: retryRowUpdate
    func testRetryRowUpdateSuccessNonBlankCompletes() {
        let u = ContentViewModel.retryRowUpdate(for: .success("hello world"))
        XCTAssertEqual(u, ContentViewModel.RetryRowUpdate(transcription: "hello world", progress: 1.0, status: .completed))
    }

    func testRetryRowUpdateBlankBecomesNoSpeechFailure() {
        let u = ContentViewModel.retryRowUpdate(for: .success("   "))
        XCTAssertEqual(u.status, .failed)
        XCTAssertEqual(u.progress, 0)
        XCTAssertEqual(u.transcription, "No speech detected")
    }

    func testRetryRowUpdateErrorBecomesFailureWithMessage() {
        struct Boom: LocalizedError { var errorDescription: String? { "engine exploded" } }
        let u = ContentViewModel.retryRowUpdate(for: .failure(Boom()))
        XCTAssertEqual(u.status, .failed)
        XCTAssertEqual(u.progress, 0)
        XCTAssertTrue(u.transcription.contains("engine exploded"))
    }
}
