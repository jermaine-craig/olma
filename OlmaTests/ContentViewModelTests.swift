import XCTest
@testable import Olma

// Locks the Recordings-list pagination dedup (2026-06-20 gap review, rank 10).
// Offset-based paging plus a blind `append(contentsOf:)` meant a mid-session
// insert shifted the DB offset window, so the next page re-delivered a row already
// held in memory. Appending it duplicated the row and broke ForEach identity
// (wrong row highlighted/deleted). The append now drops ids already present.
final class ContentViewModelPaginationTests: XCTestCase {
    private func rec(_ id: UUID) -> Recording {
        Recording(id: id, timestamp: Date(), fileName: "\(id).wav",
                  transcription: "x", duration: 1, status: .completed,
                  progress: 1, sourceFileURL: nil)
    }

    func testAppendDropsAlreadyHeldRows() {
        let a = rec(UUID()), b = rec(UUID()), c = rec(UUID())
        // `b` straddles the page boundary after an insert — must not duplicate.
        let merged = ContentViewModel.mergeAppending(existing: [a, b], incoming: [b, c])
        XCTAssertEqual(merged.map(\.id), [a.id, b.id, c.id])
    }

    func testAppendWithNoOverlapAppendsAll() {
        let a = rec(UUID()), b = rec(UUID())
        let merged = ContentViewModel.mergeAppending(existing: [a], incoming: [b])
        XCTAssertEqual(merged.map(\.id), [a.id, b.id])
    }

    func testAppendWithFullOverlapIsNoOp() {
        let a = rec(UUID()), b = rec(UUID())
        let merged = ContentViewModel.mergeAppending(existing: [a, b], incoming: [a, b])
        XCTAssertEqual(merged.map(\.id), [a.id, b.id])
    }

    func testAppendPreservesIncomingOrderForNewRows() {
        let a = rec(UUID()), b = rec(UUID()), c = rec(UUID())
        let merged = ContentViewModel.mergeAppending(existing: [a], incoming: [b, c])
        XCTAssertEqual(merged.map(\.id), [a.id, b.id, c.id])
    }
}

// Rank 7: the surgical in-place list mutations (insert/update/delete/progress)
// drive the Recordings list off DB notifications and had no coverage. Extracted
// as pure list transforms so the identity-preserving behaviour is locked.
final class ContentViewModelMutationTests: XCTestCase {
    private func rec(_ id: UUID, status: RecordingStatus = .completed,
                    transcription: String = "x", progress: Float = 1) -> Recording {
        Recording(id: id, timestamp: Date(), fileName: "\(id).wav",
                  transcription: transcription, duration: 1, status: status,
                  progress: progress, sourceFileURL: nil)
    }

    func testInsertingNewRowGoesToFront() {
        let a = rec(UUID()), b = rec(UUID())
        XCTAssertEqual(ContentViewModel.inserting(b, into: [a]).map(\.id), [b.id, a.id])
    }

    func testInsertingExistingIdReplacesInPlace() {
        let id = UUID()
        let old = rec(id, transcription: "old")
        let updated = rec(id, transcription: "new")
        let result = ContentViewModel.inserting(updated, into: [rec(UUID()), old])
        XCTAssertEqual(result.count, 2)                       // not duplicated
        XCTAssertEqual(result.last?.transcription, "new")     // replaced in place
    }

    func testUpdatingExistingReplaces() {
        let id = UUID()
        let result = ContentViewModel.updating(rec(id, transcription: "new"), in: [rec(id, transcription: "old")])
        XCTAssertEqual(result.first?.transcription, "new")
    }

    func testUpdatingAbsentIdIsNoOp() {
        let a = rec(UUID())
        let result = ContentViewModel.updating(rec(UUID()), in: [a])
        XCTAssertEqual(result.map(\.id), [a.id])
    }

    func testRemovingById() {
        let a = rec(UUID()), b = rec(UUID())
        XCTAssertEqual(ContentViewModel.removing(id: a.id, from: [a, b]).map(\.id), [b.id])
    }

    func testRemovingAbsentIdIsNoOp() {
        let a = rec(UUID())
        XCTAssertEqual(ContentViewModel.removing(id: UUID(), from: [a]).map(\.id), [a.id])
    }

    func testApplyingProgressMutatesFields() {
        let id = UUID()
        let result = ContentViewModel.applyingProgress(
            to: [rec(id, status: .transcribing, transcription: "", progress: 0)],
            id: id, transcription: "hello", progress: 0.5, status: .completed, isRegeneration: true)
        XCTAssertEqual(result.first?.transcription, "hello")
        XCTAssertEqual(result.first?.progress ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(result.first?.status, .completed)
        XCTAssertEqual(result.first?.isRegeneration, true)
    }

    func testApplyingProgressKeepsTranscriptionWhenNil() {
        // A progress tick with no transcription must not wipe the existing text.
        let id = UUID()
        let result = ContentViewModel.applyingProgress(
            to: [rec(id, transcription: "keep me", progress: 0.2)],
            id: id, transcription: nil, progress: 0.8, status: .transcribing, isRegeneration: nil)
        XCTAssertEqual(result.first?.transcription, "keep me")
        XCTAssertEqual(result.first?.progress ?? -1, 0.8, accuracy: 0.0001)
    }

    func testApplyingProgressToAbsentIdIsNoOp() {
        let a = rec(UUID())
        let result = ContentViewModel.applyingProgress(
            to: [a], id: UUID(), transcription: "x", progress: 1, status: .completed, isRegeneration: nil)
        XCTAssertEqual(result, [a])
    }
}
