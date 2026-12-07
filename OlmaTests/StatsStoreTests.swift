import XCTest
import GRDB
@testable import Olma

// 2026-06-20 gap review, ranks 6 & 15.
//
// Rank 15: the live `recordCompletion` path counts both completed AND failed
// recordings into the dashboard aggregates (failed audio is captured audio),
// but the v4 backfill counted completed-only — so a
// rebuild diverged from the live numbers. Both paths now share one predicate.
//
// Rank 6: `recordCompletion`'s idempotency guard + upsert accumulation had no
// test.

/// Shared, pure contribution predicate so the live path and the backfill agree.
final class StatsContributionTests: XCTestCase {
    func testCompletedCounts() {
        XCTAssertTrue(StatsContribution.countsTowardDashboard(.completed))
    }

    func testFailedCounts() {
        // Failed attempts are captured audio the live path records, so the backfill
        // must include them too — that is the alignment fix.
        XCTAssertTrue(StatsContribution.countsTowardDashboard(.failed))
    }

    func testInProgressStatusesDoNotCount() {
        XCTAssertFalse(StatsContribution.countsTowardDashboard(.pending))
        XCTAssertFalse(StatsContribution.countsTowardDashboard(.converting))
        XCTAssertFalse(StatsContribution.countsTowardDashboard(.transcribing))
    }

    func testCompletedWordCountSplitsTranscript() {
        XCTAssertEqual(StatsContribution.wordCount(status: .completed, transcription: "hello there world"), 3)
    }

    func testFailedContributesZeroWords() {
        // The stored transcription for a failure is an error message; the live path
        // passes "" (0 words), so the backfill must score a failure 0 words too.
        XCTAssertEqual(
            StatsContribution.wordCount(status: .failed, transcription: "Failed to transcribe: timeout"), 0)
    }

    func testCompletedBlankTranscriptIsZeroWords() {
        XCTAssertEqual(StatsContribution.wordCount(status: .completed, transcription: "   \n "), 0)
    }
}

/// Idempotency + accumulation of the real DB-write core, against an in-memory DB.
final class StatsApplyCompletionTests: XCTestCase {
    private func makeDB() throws -> DatabaseQueue {
        let q = try DatabaseQueue()
        try q.write { db in
            try db.create(table: Recording.databaseTableName) { t in
                t.column("id", .blob).primaryKey()
                t.column("statsRecorded", .integer).notNull().defaults(to: 0)
            }
            try db.create(table: DailyStat.databaseTableName) { t in
                t.column("day", .text).primaryKey()
                t.column("durationSeconds", .double).notNull().defaults(to: 0)
                t.column("wordCount", .integer).notNull().defaults(to: 0)
                t.column("recordingCount", .integer).notNull().defaults(to: 0)
                t.column("aiMinutes", .double).notNull().defaults(to: 0)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: LifetimeStat.databaseTableName) { t in
                t.column("id", .integer).primaryKey()
                t.column("totalDurationSeconds", .double).notNull().defaults(to: 0)
                t.column("totalWords", .integer).notNull().defaults(to: 0)
                t.column("totalRecordings", .integer).notNull().defaults(to: 0)
                t.column("firstRecordingAt", .datetime)
            }
            try LifetimeStat.empty.insert(db)
        }
        return q
    }

    private func seedRecording(_ q: DatabaseQueue, _ id: UUID) throws {
        try q.write { db in
            try db.execute(
                sql: "INSERT INTO \(Recording.databaseTableName) (id, statsRecorded) VALUES (?, 0)",
                arguments: [id])
        }
    }

    func testRecordsOnceThenIsIdempotent() throws {
        let q = try makeDB()
        let id = UUID()
        try seedRecording(q, id)
        let ts = Date(timeIntervalSince1970: 1_700_000_000)

        let first = try q.write { db in
            try StatsStore.applyCompletion(db, recordingID: id, duration: 60, words: 5,
                                           aiMinutes: 2, day: "2026-06-20", timestamp: ts)
        }
        let second = try q.write { db in
            try StatsStore.applyCompletion(db, recordingID: id, duration: 60, words: 5,
                                           aiMinutes: 2, day: "2026-06-20", timestamp: ts)
        }
        XCTAssertTrue(first, "First call must write")
        XCTAssertFalse(second, "Second call for the same id must be a no-op")

        let (life, daily, flag): (LifetimeStat, DailyStat?, Int?) = try q.read { db in
            let l = try LifetimeStat.fetchOne(db, sql: "SELECT * FROM \(LifetimeStat.databaseTableName) WHERE id = 0")!
            let d = try DailyStat.fetchOne(db, key: "2026-06-20")
            let f = try Int.fetchOne(db, sql: "SELECT statsRecorded FROM \(Recording.databaseTableName) WHERE id = ?", arguments: [id])
            return (l, d, f)
        }
        XCTAssertEqual(life.totalRecordings, 1, "Idempotent: counted exactly once")
        XCTAssertEqual(life.totalWords, 5)
        XCTAssertEqual(life.totalDurationSeconds, 60, accuracy: 0.001)
        XCTAssertEqual(daily?.recordingCount, 1)
        XCTAssertEqual(daily?.wordCount, 5)
        XCTAssertEqual(flag, 1, "Recording flagged as stats-recorded")
    }

    func testAccumulatesDistinctRecordingsSameDay() throws {
        let q = try makeDB()
        let id1 = UUID(), id2 = UUID()
        try seedRecording(q, id1)
        try seedRecording(q, id2)
        let ts = Date(timeIntervalSince1970: 1_700_000_000)

        try q.write { db in
            _ = try StatsStore.applyCompletion(db, recordingID: id1, duration: 30, words: 4,
                                               aiMinutes: 0, day: "2026-06-20", timestamp: ts)
            _ = try StatsStore.applyCompletion(db, recordingID: id2, duration: 30, words: 6,
                                               aiMinutes: 0, day: "2026-06-20", timestamp: ts)
        }
        let daily = try q.read { db in try DailyStat.fetchOne(db, key: "2026-06-20") }
        XCTAssertEqual(daily?.recordingCount, 2)
        XCTAssertEqual(daily?.wordCount, 10)
        XCTAssertEqual(daily?.durationSeconds ?? 0, 60, accuracy: 0.001)
    }
}
