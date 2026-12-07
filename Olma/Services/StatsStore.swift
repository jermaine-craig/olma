import Foundation
import GRDB

/// The single source of truth for "which recordings feed the dashboard
/// aggregates, and how many words each contributes." Shared by the live
/// `StatsStore.recordCompletion` path and the v4 backfill so they can never
/// drift — a divergence that made reset/rebuild produce different numbers than
/// live counting (2026-06-20 gap review, rank 15).
enum StatsContribution {
    /// Both successful and failed recordings count: a failed attempt is captured
    /// audio the live path records. In-progress statuses never reach
    /// `recordCompletion`, so they never count.
    static func countsTowardDashboard(_ status: RecordingStatus) -> Bool {
        status == .completed || status == .failed
    }

    /// Word contribution. Only a completed transcript has real words; a failure's
    /// stored transcription is an error message, and the live path passes "" for
    /// it — so a failure scores zero words on both paths.
    static func wordCount(status: RecordingStatus, transcription: String) -> Int {
        guard status == .completed else { return 0 }
        return transcription.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

/// One row per local-calendar day. The `day` key is formatted as `YYYY-MM-DD`
/// using the user's calendar at write time; time-zone changes will smear a day's
/// worth of activity across two buckets, which is acceptable for a dashboard.
struct DailyStat: Codable, FetchableRecord, PersistableRecord, Equatable {
    let day: String
    var durationSeconds: Double
    var wordCount: Int
    var recordingCount: Int
    var aiMinutes: Double
    var updatedAt: Date

    static let databaseTableName = "daily_stats"

    enum Columns {
        static let day = Column("day")
        static let durationSeconds = Column("durationSeconds")
        static let wordCount = Column("wordCount")
        static let recordingCount = Column("recordingCount")
        static let aiMinutes = Column("aiMinutes")
        static let updatedAt = Column("updatedAt")
    }
}

/// Single-row aggregate. Pinned to `id = 0` via CHECK constraint so reads are
/// always one row and writes are simple UPDATEs.
struct LifetimeStat: Codable, FetchableRecord, PersistableRecord, Equatable {
    var id: Int
    var totalDurationSeconds: Double
    var totalWords: Int
    var totalRecordings: Int
    var firstRecordingAt: Date?

    static let databaseTableName = "lifetime_stats"

    static let empty = LifetimeStat(
        id: 0,
        totalDurationSeconds: 0,
        totalWords: 0,
        totalRecordings: 0,
        firstRecordingAt: nil
    )
}

/// Owns the homepage dashboard's persisted aggregates. Lifetime totals,
/// per-day buckets, and current-month usage are computed here and survive
/// deletion of the underlying `Recording` rows.
@MainActor
final class StatsStore: ObservableObject {
    static let shared = StatsStore()

    @Published private(set) var lifetime: LifetimeStat = .empty
    @Published private(set) var recent14DaysWordCounts: [Double] = Array(repeating: 0, count: 14)
    @Published private(set) var recent14DaysMinutes: [Double] = Array(repeating: 0, count: 14)
    @Published private(set) var heatmap: [Date: Double] = [:]
    @Published private(set) var monthMinutesUsed: Double = 0

    private let dbQueue: DatabaseQueue

    static let didChangeNotification = Notification.Name("StatsStore.didChange")

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init() {
        // Touch RecordingStore.shared first so its initialiser (and the v4
        // migration that creates these tables) has run before we read.
        self.dbQueue = RecordingStore.shared.sharedDatabaseQueue
        Task { await self.refreshAll() }
    }

    // MARK: - Writes

    /// Idempotent per recording id: the row's `statsRecorded` flag is the
    /// authoritative guard. Safe to call multiple times for the same recording.
    func recordCompletion(
        recordingID: UUID,
        duration: TimeInterval,
        transcription: String,
        aiMinutes: Double = 0,
        at timestamp: Date = Date()
    ) async {
        let words = transcription.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        let day = Self.dayFormatter.string(from: Calendar.current.startOfDay(for: timestamp))

        do {
            let didWrite: Bool = try await dbQueue.write { db in
                try Self.applyCompletion(
                    db,
                    recordingID: recordingID,
                    duration: duration,
                    words: words,
                    aiMinutes: aiMinutes,
                    day: day,
                    timestamp: timestamp
                )
            }

            if didWrite {
                await refreshAll()
            }
        } catch {
            SecureLogger.error("StatsStore.recordCompletion failed", metadata: ["error": error.localizedDescription])
        }
    }

    /// Pure DB-write core of `recordCompletion`, extracted so the idempotency
    /// guard and upsert accumulation can be tested against an in-memory database.
    /// Returns `true` if it wrote, `false` if the recording was already counted
    /// (the `statsRecorded` flag is the authoritative idempotency guard).
    @discardableResult
    nonisolated static func applyCompletion(
        _ db: Database,
        recordingID: UUID,
        duration: TimeInterval,
        words: Int,
        aiMinutes: Double,
        day: String,
        timestamp: Date
    ) throws -> Bool {
        // Guard against double counting via the recording's flag. If the recording
        // row hasn't been inserted yet, treat that as "not yet recorded" and
        // proceed; the caller is expected to insert the recording first.
        let flag = try Int.fetchOne(
            db,
            sql: "SELECT statsRecorded FROM \(Recording.databaseTableName) WHERE id = ?",
            arguments: [recordingID]
        )
        if flag == 1 { return false }

        try db.execute(sql: """
            INSERT INTO \(DailyStat.databaseTableName)
                (day, durationSeconds, wordCount, recordingCount, aiMinutes, updatedAt)
            VALUES (?, ?, ?, 1, ?, ?)
            ON CONFLICT(day) DO UPDATE SET
                durationSeconds = durationSeconds + excluded.durationSeconds,
                wordCount = wordCount + excluded.wordCount,
                recordingCount = recordingCount + 1,
                aiMinutes = aiMinutes + excluded.aiMinutes,
                updatedAt = excluded.updatedAt
        """, arguments: [day, duration, words, aiMinutes, timestamp])

        try db.execute(sql: """
            UPDATE \(LifetimeStat.databaseTableName)
            SET totalDurationSeconds = totalDurationSeconds + ?,
                totalWords = totalWords + ?,
                totalRecordings = totalRecordings + 1,
                firstRecordingAt = COALESCE(MIN(firstRecordingAt, ?), ?)
            WHERE id = 0
        """, arguments: [duration, words, timestamp, timestamp])

        try db.execute(
            sql: "UPDATE \(Recording.databaseTableName) SET statsRecorded = 1 WHERE id = ?",
            arguments: [recordingID]
        )
        return true
    }

    // MARK: - Reads

    private func refreshAll() async {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
        let monthStartKey = Self.dayFormatter.string(from: monthStart)

        let heatmapWindowStart = calendar.date(byAdding: .day, value: -364, to: today) ?? today
        let heatmapWindowStartKey = Self.dayFormatter.string(from: heatmapWindowStart)
        let recent14StartKey = Self.dayFormatter.string(from: calendar.date(byAdding: .day, value: -13, to: today) ?? today)

        let result: (LifetimeStat, [DailyStat], [DailyStat], Double)?
        do {
            result = try await dbQueue.read { db in
                let lifetime = try LifetimeStat.fetchOne(db, sql: "SELECT * FROM \(LifetimeStat.databaseTableName) WHERE id = 0")
                    ?? .empty

                let recent14: [DailyStat] = try DailyStat.fetchAll(
                    db,
                    sql: "SELECT * FROM \(DailyStat.databaseTableName) WHERE day >= ? ORDER BY day ASC",
                    arguments: [recent14StartKey]
                )

                let heatmapRows: [DailyStat] = try DailyStat.fetchAll(
                    db,
                    sql: "SELECT * FROM \(DailyStat.databaseTableName) WHERE day >= ? ORDER BY day ASC",
                    arguments: [heatmapWindowStartKey]
                )

                let monthMinutes = try Double.fetchOne(
                    db,
                    sql: "SELECT COALESCE(SUM(durationSeconds), 0) / 60.0 FROM \(DailyStat.databaseTableName) WHERE day >= ?",
                    arguments: [monthStartKey]
                ) ?? 0

                return (lifetime, recent14, heatmapRows, monthMinutes)
            }
        } catch {
            SecureLogger.error("StatsStore.refreshAll failed", metadata: ["error": error.localizedDescription])
            return
        }

        guard let (lifetime, recent14Rows, heatmapRows, monthMinutes) = result else { return }

        var recentWords: [Double] = Array(repeating: 0, count: 14)
        var recentMinutes: [Double] = Array(repeating: 0, count: 14)
        for row in recent14Rows {
            guard let date = Self.dayFormatter.date(from: row.day) else { continue }
            let dayStart = calendar.startOfDay(for: date)
            let offset = calendar.dateComponents([.day], from: dayStart, to: today).day ?? 0
            // Map oldest -> newest (index 0 == 13 days ago, index 13 == today).
            let index = 13 - offset
            guard index >= 0, index < 14 else { continue }
            recentWords[index] += Double(row.wordCount)
            recentMinutes[index] += row.durationSeconds / 60.0
        }

        var heatmapDict: [Date: Double] = [:]
        for row in heatmapRows {
            guard let date = Self.dayFormatter.date(from: row.day) else { continue }
            heatmapDict[calendar.startOfDay(for: date)] = row.durationSeconds / 60.0
        }

        self.lifetime = lifetime
        self.recent14DaysWordCounts = recentWords
        self.recent14DaysMinutes = recentMinutes
        self.heatmap = heatmapDict
        self.monthMinutesUsed = monthMinutes
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }
}
