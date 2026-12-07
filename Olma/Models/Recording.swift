import Foundation
import GRDB

enum RecordingStatus: String, Codable {
    case pending
    case converting
    case transcribing
    case completed
    case failed
}

struct Recording: Identifiable, Codable, FetchableRecord, PersistableRecord, Equatable {
    let id: UUID
    let timestamp: Date
    let fileName: String
    var transcription: String
    let duration: TimeInterval
    var status: RecordingStatus
    var progress: Float
    var sourceFileURL: String?
    var statsRecorded: Bool = false

    var isRegeneration: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, timestamp, fileName, transcription, duration, status, progress, sourceFileURL, statsRecorded
    }

    static func == (lhs: Recording, rhs: Recording) -> Bool {
        return lhs.id == rhs.id &&
               lhs.status == rhs.status &&
               lhs.progress == rhs.progress &&
               lhs.transcription == rhs.transcription &&
               lhs.isRegeneration == rhs.isRegeneration
    }

    static var recordingsDirectory: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!
        let appDirectory = applicationSupport.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.othershapes.olma")
        return appDirectory.appendingPathComponent("recordings")
    }

    var url: URL {
        Self.recordingsDirectory.appendingPathComponent(fileName)
    }

    var isPending: Bool {
        status == .pending || status == .converting || status == .transcribing
    }

    var sourceFileName: String? {
        guard let sourceFileURL = sourceFileURL else { return nil }
        return URL(fileURLWithPath: sourceFileURL).lastPathComponent
    }

    static let databaseTableName = "recordings"

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let timestamp = Column(CodingKeys.timestamp)
        static let fileName = Column(CodingKeys.fileName)
        static let transcription = Column(CodingKeys.transcription)
        static let duration = Column(CodingKeys.duration)
        static let status = Column(CodingKeys.status)
        static let progress = Column(CodingKeys.progress)
        static let sourceFileURL = Column(CodingKeys.sourceFileURL)
        static let statsRecorded = Column(CodingKeys.statsRecorded)
    }
}

@MainActor
class RecordingStore: ObservableObject {
    static let shared = RecordingStore()

    @Published private(set) var recordings: [Recording] = []
    private let dbQueue: DatabaseQueue

    /// Exposed so `StatsStore` can share the same SQLite connection rather than
    /// opening a second handle against the same file.
    nonisolated var sharedDatabaseQueue: DatabaseQueue { dbQueue }

    private init() {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!
        let appDirectory = applicationSupport.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.othershapes.olma")
        let dbPath = appDirectory.appendingPathComponent("recordings.sqlite")

        SecureLogger.info("Recording database initialising")

        do {
            try SecureDirectory.create(at: appDirectory)
        } catch {
            // No usable Application Support directory — disk full, sandbox revoked,
            // or filesystem broken. Genuinely unrecoverable.
            fatalError("Failed to create app support directory: \(error)")
        }

        dbQueue = Self.openWithRecovery(at: dbPath)
    }

    /// Open the recordings DB, salvaging the file once if migration/open fails.
    /// A corrupt SQLite (force-quit during write, FS damage) used to fatal-loop
    /// the app on every launch; instead we quarantine the bad files and start
    /// fresh, surfacing a flag for the UI to acknowledge later.
    private static func openWithRecovery(at dbPath: URL) -> DatabaseQueue {
        do {
            let queue = try DatabaseQueue(path: dbPath.path)
            try Self.runMigrations(on: queue)
            return queue
        } catch {
            SecureLogger.error(
                "Recording database failed to open; quarantining and recreating",
                metadata: ["error": error.localizedDescription]
            )
            Self.quarantineCorruptFiles(at: dbPath)
            do {
                let queue = try DatabaseQueue(path: dbPath.path)
                try Self.runMigrations(on: queue)
                AppPreferences.shared.didRecoverFromDatabaseCorruption = true
                AppPreferences.shared.lastDatabaseRecoveryAt = Date()
                return queue
            } catch {
                // Quarantine succeeded but we still can't open the new file:
                // disk full or write-denied. Surfacing the original error is
                // pointless because we've already moved the old file away.
                fatalError("Failed to recreate database after recovery: \(error)")
            }
        }
    }

    /// Move `recordings.sqlite` (+ `-wal`, `-shm`, `-journal` siblings) aside
    /// with a timestamped suffix so the next open creates a fresh DB. We never
    /// delete user data here — quarantine, in case anything is recoverable by
    /// hand later.
    private static func quarantineCorruptFiles(at dbPath: URL) {
        let fm = FileManager.default
        let timestamp = Int(Date().timeIntervalSince1970)
        let dir = dbPath.deletingLastPathComponent()
        let base = dbPath.lastPathComponent
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let src = dir.appendingPathComponent("\(base)\(suffix)")
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = dir.appendingPathComponent("\(base)\(suffix).corrupt-\(timestamp)")
            do {
                try fm.moveItem(at: src, to: dst)
                SecureLogger.info(
                    "Quarantined corrupt DB file",
                    metadata: ["name": "\(base)\(suffix)"]
                )
            } catch {
                try? fm.removeItem(at: src)
                SecureLogger.error(
                    "Could not quarantine corrupt DB file; deleted",
                    metadata: ["name": "\(base)\(suffix)", "error": error.localizedDescription]
                )
            }
        }
    }

    private static func runMigrations(on dbQueue: DatabaseQueue) throws {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1") { db in
            try db.create(table: Recording.databaseTableName, ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("timestamp", .datetime).notNull().indexed()
                t.column("fileName", .text).notNull()
                t.column("transcription", .text).notNull().indexed().collate(.nocase)
                t.column("duration", .double).notNull()
            }
        }

        migrator.registerMigration("v2_add_status") { db in
            let columns = try db.columns(in: Recording.databaseTableName)
            let columnNames = columns.map { $0.name }

            if !columnNames.contains("status") {
                try db.alter(table: Recording.databaseTableName) { t in
                    t.add(column: "status", .text).notNull().defaults(to: "completed")
                }
            }
            if !columnNames.contains("progress") {
                try db.alter(table: Recording.databaseTableName) { t in
                    t.add(column: "progress", .double).notNull().defaults(to: 1.0)
                }
            }
            if !columnNames.contains("sourceFileURL") {
                try db.alter(table: Recording.databaseTableName) { t in
                    t.add(column: "sourceFileURL", .text)
                }
            }
        }

        migrator.registerMigration("v3_full_text_search") { db in
            try db.create(virtualTable: "recordings_fts", ifNotExists: true, using: FTS5()) { t in
                t.synchronize(withTable: Recording.databaseTableName)
                t.column("transcription")
            }
        }

        migrator.registerMigration("v4_dashboard_stats") { db in
            let columns = try db.columns(in: Recording.databaseTableName)
            let columnNames = columns.map { $0.name }
            if !columnNames.contains("statsRecorded") {
                try db.alter(table: Recording.databaseTableName) { t in
                    t.add(column: "statsRecorded", .boolean).notNull().defaults(to: false)
                }
            }

            try db.create(table: "daily_stats", ifNotExists: true) { t in
                t.column("day", .text).primaryKey()
                t.column("durationSeconds", .double).notNull().defaults(to: 0)
                t.column("wordCount", .integer).notNull().defaults(to: 0)
                t.column("recordingCount", .integer).notNull().defaults(to: 0)
                t.column("aiMinutes", .double).notNull().defaults(to: 0)
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "lifetime_stats", ifNotExists: true) { t in
                t.column("id", .integer).primaryKey()
                t.column("totalDurationSeconds", .double).notNull().defaults(to: 0)
                t.column("totalWords", .integer).notNull().defaults(to: 0)
                t.column("totalRecordings", .integer).notNull().defaults(to: 0)
                t.column("firstRecordingAt", .datetime)
                t.check(Column("id") == 0)
            }
            try db.execute(sql: """
                INSERT OR IGNORE INTO lifetime_stats (id, totalDurationSeconds, totalWords, totalRecordings)
                VALUES (0, 0, 0, 0)
            """)

            // Backfill: walk every completed recording, aggregate per local-calendar
            // day, write daily + lifetime totals, then mark the rows as accounted for.
            // All inside the same migration transaction.
            let dayFormatter = DateFormatter()
            dayFormatter.locale = Locale(identifier: "en_US_POSIX")
            dayFormatter.dateFormat = "yyyy-MM-dd"
            let calendar = Calendar.current

            struct DayBucket { var duration: Double = 0; var words: Int = 0; var count: Int = 0 }
            var buckets: [String: DayBucket] = [:]
            var totalDuration: Double = 0
            var totalWords: Int = 0
            var totalRecordings: Int = 0
            var earliest: Date?

            // Count the same set the live `StatsStore.recordCompletion` path does:
            // completed AND failed (failed audio is captured audio). Before this the
            // backfill counted completed-only, so a rebuild diverged from live
            // numbers (2026-06-20 gap review, rank 15).
            let rows = try Row.fetchAll(db, sql: """
                SELECT timestamp, transcription, duration, status
                FROM \(Recording.databaseTableName)
                WHERE status IN (?, ?) AND (statsRecorded IS NULL OR statsRecorded = 0)
            """, arguments: [RecordingStatus.completed.rawValue, RecordingStatus.failed.rawValue])

            for row in rows {
                let timestamp: Date = row["timestamp"]
                let transcription: String = row["transcription"] ?? ""
                let duration: Double = row["duration"] ?? 0
                let status = RecordingStatus(rawValue: row["status"] ?? "") ?? .completed
                // Failures score zero words (their stored text is an error message),
                // matching the live path's empty transcription.
                let words = StatsContribution.wordCount(status: status, transcription: transcription)
                let day = dayFormatter.string(from: calendar.startOfDay(for: timestamp))

                var bucket = buckets[day] ?? DayBucket()
                bucket.duration += duration
                bucket.words += words
                bucket.count += 1
                buckets[day] = bucket

                totalDuration += duration
                totalWords += words
                totalRecordings += 1
                if earliest == nil || timestamp < earliest! { earliest = timestamp }
            }

            let now = Date()
            for (day, bucket) in buckets {
                try db.execute(sql: """
                    INSERT INTO daily_stats (day, durationSeconds, wordCount, recordingCount, aiMinutes, updatedAt)
                    VALUES (?, ?, ?, ?, 0, ?)
                    ON CONFLICT(day) DO UPDATE SET
                      durationSeconds = daily_stats.durationSeconds + excluded.durationSeconds,
                      wordCount = daily_stats.wordCount + excluded.wordCount,
                      recordingCount = daily_stats.recordingCount + excluded.recordingCount,
                      updatedAt = excluded.updatedAt
                """, arguments: [day, bucket.duration, bucket.words, bucket.count, now])
            }

            if totalRecordings > 0 {
                try db.execute(sql: """
                    UPDATE lifetime_stats
                    SET totalDurationSeconds = totalDurationSeconds + ?,
                        totalWords = totalWords + ?,
                        totalRecordings = totalRecordings + ?,
                        firstRecordingAt = COALESCE(MIN(firstRecordingAt, ?), ?)
                    WHERE id = 0
                """, arguments: [totalDuration, totalWords, totalRecordings, earliest, earliest])
            }

            try db.execute(sql: """
                UPDATE \(Recording.databaseTableName)
                SET statsRecorded = 1
                WHERE status IN (?, ?)
            """, arguments: [RecordingStatus.completed.rawValue, RecordingStatus.failed.rawValue])
        }

        try migrator.migrate(dbQueue)
    }

    private nonisolated func fetchAllRecordings() async throws -> [Recording] {
        try await dbQueue.read { db in
            try PerformanceMetrics.measure("recordings_fetch_all") {
                try Recording
                    .order(Recording.Columns.timestamp.desc)
                    .fetchAll(db)
            }
        }
    }

    nonisolated func fetchRecordings(limit: Int, offset: Int) async throws -> [Recording] {
        try await dbQueue.read { db in
            try PerformanceMetrics.measure("recordings_fetch_page") {
                try Recording
                    .order(Recording.Columns.timestamp.desc)
                    .limit(limit, offset: offset)
                    .fetchAll(db)
            }
        }
    }

    func getPendingRecordings() -> [Recording] {
        do {
            return try dbQueue.read { db in
                try Recording
                    .filter([RecordingStatus.pending.rawValue, RecordingStatus.converting.rawValue, RecordingStatus.transcribing.rawValue].contains(Recording.Columns.status))
                    .order(Recording.Columns.timestamp.asc)
                    .fetchAll(db)
            }
        } catch {
            SecureLogger.error("Failed to get pending recordings", metadata: ["error": error.localizedDescription])
            return []
        }
    }

    func getNextPendingRecording() -> Recording? {
        do {
            return try dbQueue.read { db in
                try Recording
                    .filter([RecordingStatus.pending.rawValue, RecordingStatus.converting.rawValue, RecordingStatus.transcribing.rawValue].contains(Recording.Columns.status))
                    .order(Recording.Columns.timestamp.asc)
                    .limit(1)
                    .fetchOne(db)
            }
        } catch {
            SecureLogger.error("Failed to get next pending recording", metadata: ["error": error.localizedDescription])
            return nil
        }
    }

    /// Any `.pending` / `.converting` / `.transcribing` row at launch time is
    /// orphaned — the previous session was force-quit or crashed before
    /// transcription completed. They used to sit in the sidebar forever
    /// because nothing claimed them; now we mark them `.failed` on app start
    /// so the user can see + retry.
    nonisolated func sweepOrphanedInProgress() async {
        do {
            try await dbQueue.write { db in
                try db.execute(sql: """
                    UPDATE \(Recording.databaseTableName)
                    SET status = ?, progress = 0
                    WHERE status IN (?, ?, ?)
                """, arguments: [
                    RecordingStatus.failed.rawValue,
                    RecordingStatus.pending.rawValue,
                    RecordingStatus.converting.rawValue,
                    RecordingStatus.transcribing.rawValue
                ])
            }
            SecureLogger.info("Swept orphaned in-progress recordings on launch")
            await MainActor.run {
                NotificationCenter.default.post(
                    name: Self.recordingsDidUpdateNotification,
                    object: nil,
                    userInfo: ["operation": UpdateOperation.reload.rawValue]
                )
            }
        } catch {
            SecureLogger.error(
                "Failed to sweep orphaned recordings",
                metadata: ["error": error.localizedDescription]
            )
        }
    }

    static let recordingsDidUpdateNotification = Notification.Name("RecordingStore.recordingsDidUpdate")

    /// `userInfo` keys: `operation` ∈ {"insert","update","delete","deleteAll","reload"}.
    /// `insert`/`update` also carry `"recording": Recording`; `delete` carries
    /// `"id": UUID`. Subscribers fall back to a full reload when `operation`
    /// is missing, which keeps any unaware caller correct.
    enum UpdateOperation: String {
        case insert, update, delete, deleteAll, reload
    }

    func addRecording(_ recording: Recording) {
        Task {
            do {
                try await insertRecording(recording)
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: Self.recordingsDidUpdateNotification,
                        object: nil,
                        userInfo: [
                            "operation": UpdateOperation.insert.rawValue,
                            "recording": recording
                        ]
                    )
                }
            } catch {
                SecureLogger.error("Failed to add recording", metadata: ["error": error.localizedDescription])
            }
        }
    }

    func addRecordingSync(_ recording: Recording) async throws {
        try await insertRecording(recording)
        await MainActor.run {
            NotificationCenter.default.post(
                name: Self.recordingsDidUpdateNotification,
                object: nil,
                userInfo: [
                    "operation": UpdateOperation.insert.rawValue,
                    "recording": recording
                ]
            )
        }
    }

    private nonisolated func insertRecording(_ recording: Recording) async throws {
        try await dbQueue.write { db in
            try recording.insert(db)
        }
    }

    func updateRecording(_ recording: Recording) {
        Task {
            do {
                try await updateRecordingInDB(recording)
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: Self.recordingsDidUpdateNotification,
                        object: nil,
                        userInfo: [
                            "operation": UpdateOperation.update.rawValue,
                            "recording": recording
                        ]
                    )
                }
            } catch {
                SecureLogger.error("Failed to update recording", metadata: ["error": error.localizedDescription])
            }
        }
    }

    func updateRecordingSync(_ recording: Recording) async throws {
        try await updateRecordingInDB(recording)
        await MainActor.run {
            NotificationCenter.default.post(
                name: Self.recordingsDidUpdateNotification,
                object: nil,
                userInfo: [
                    "operation": UpdateOperation.update.rawValue,
                    "recording": recording
                ]
            )
        }
    }

    func updateRecordingProgressOnly(_ id: UUID, transcription: String, progress: Float, status: RecordingStatus) {
        Task {
            await updateRecordingProgressOnlySync(id, transcription: transcription, progress: progress, status: status)
        }
    }

    static let recordingProgressDidUpdateNotification = Notification.Name("RecordingStore.recordingProgressDidUpdate")

    func updateRecordingProgressOnlySync(_ id: UUID, transcription: String, progress: Float, status: RecordingStatus, isRegeneration: Bool? = nil) async {
        do {
            _ = try await dbQueue.write { db -> Int in
                try PerformanceMetrics.measure("recording_progress_write") {
                    try Recording
                        .filter(Recording.Columns.id == id)
                        .updateAll(db, [
                            Recording.Columns.transcription.set(to: transcription),
                            Recording.Columns.progress.set(to: progress),
                            Recording.Columns.status.set(to: status.rawValue)
                        ])
                }
            }
            if let index = recordings.firstIndex(where: { $0.id == id }) {
                var updated = recordings[index]
                updated.transcription = transcription
                updated.progress = progress
                updated.status = status
                if let isRegeneration = isRegeneration {
                    updated.isRegeneration = isRegeneration
                }
                recordings[index] = updated
            }

            var userInfo: [String: Any] = [
                "id": id,
                "transcription": transcription,
                "progress": progress,
                "status": status
            ]
            if let isRegeneration = isRegeneration {
                userInfo["isRegeneration"] = isRegeneration
            }

            await MainActor.run {
                NotificationCenter.default.post(name: Self.recordingProgressDidUpdateNotification, object: nil, userInfo: userInfo)
            }
        } catch {
            SecureLogger.error("Failed to update recording progress", metadata: ["error": error.localizedDescription])
        }
    }

    nonisolated func updateSourceFileURL(_ id: UUID, sourceURL: String) async throws {
        try await dbQueue.write { db in
            try Recording
                .filter(Recording.Columns.id == id)
                .updateAll(db, [
                    Recording.Columns.sourceFileURL.set(to: sourceURL)
                ])
        }
    }

    func updateRecordingStatusOnly(_ id: UUID, progress: Float, status: RecordingStatus, isRegeneration: Bool? = nil) async {
        do {
            _ = try await dbQueue.write { db -> Int in
                try PerformanceMetrics.measure("recording_status_write") {
                    try Recording
                        .filter(Recording.Columns.id == id)
                        .updateAll(db, [
                            Recording.Columns.progress.set(to: progress),
                            Recording.Columns.status.set(to: status.rawValue)
                        ])
                }
            }
            if let index = recordings.firstIndex(where: { $0.id == id }) {
                var updated = recordings[index]
                updated.progress = progress
                updated.status = status
                if let isRegeneration = isRegeneration {
                    updated.isRegeneration = isRegeneration
                }
                recordings[index] = updated
            }

            var userInfo: [String: Any] = [
                "id": id,
                "progress": progress,
                "status": status
            ]
            if let isRegeneration = isRegeneration {
                userInfo["isRegeneration"] = isRegeneration
            }

            await MainActor.run {
                NotificationCenter.default.post(name: Self.recordingProgressDidUpdateNotification, object: nil, userInfo: userInfo)
            }
        } catch {
            SecureLogger.error("Failed to update recording status", metadata: ["error": error.localizedDescription])
        }
    }

    private nonisolated func updateRecordingInDB(_ recording: Recording) async throws {
        try await dbQueue.write { db in
            try recording.update(db)
        }
    }

    func deleteRecording(_ recording: Recording) {
        Task {
            do {
                try await deleteRecordingFromDB(recording)
                try? FileManager.default.removeItem(at: recording.url)
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: Self.recordingsDidUpdateNotification,
                        object: nil,
                        userInfo: [
                            "operation": UpdateOperation.delete.rawValue,
                            "id": recording.id
                        ]
                    )
                }
            } catch {
                SecureLogger.error("Failed to delete recording", metadata: ["error": error.localizedDescription])
            }
        }
    }

    private nonisolated func deleteRecordingFromDB(_ recording: Recording) async throws {
        try await dbQueue.write { db in
            _ = try recording.delete(db)
        }
    }

    func deleteAllRecordings() {
        Task {
            do {
                let allRecordings = try await fetchAllRecordings()
                for recording in allRecordings {
                    try? FileManager.default.removeItem(at: recording.url)
                }
                try await deleteAllRecordingsFromDB()
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: Self.recordingsDidUpdateNotification,
                        object: nil,
                        userInfo: ["operation": UpdateOperation.deleteAll.rawValue]
                    )
                }
            } catch {
                SecureLogger.error("Failed to delete all recordings", metadata: ["error": error.localizedDescription])
            }
        }
    }

    private nonisolated func deleteAllRecordingsFromDB() async throws {
        try await dbQueue.write { db in
            _ = try Recording.deleteAll(db)
        }
    }

    func searchRecordings(query: String) -> [Recording] {
        do {
            return try dbQueue.read { db in
                guard let pattern = FTS5Pattern(matchingAllPrefixesIn: query) else {
                    return []
                }
                return try Self.fetchSearchResults(db: db, pattern: pattern, limit: 100, offset: 0)
            }
        } catch {
            SecureLogger.error("Failed to search recordings", metadata: ["error": error.localizedDescription])
            return []
        }
    }

    nonisolated func searchRecordingsAsync(query: String, limit: Int = 100, offset: Int = 0) async -> [Recording] {
        do {
            return try await dbQueue.read { db in
                guard let pattern = FTS5Pattern(matchingAllPrefixesIn: query) else {
                    return []
                }
                return try Self.fetchSearchResults(db: db, pattern: pattern, limit: limit, offset: offset)
            }
        } catch {
            SecureLogger.error("Failed to search recordings", metadata: ["error": error.localizedDescription])
            return []
        }
    }

    private nonisolated static func fetchSearchResults(db: Database, pattern: FTS5Pattern, limit: Int, offset: Int) throws -> [Recording] {
        try PerformanceMetrics.measure("recordings_fts_search") {
            try Recording.fetchAll(
                db,
                sql: """
                SELECT recordings.*
                FROM recordings
                JOIN recordings_fts
                    ON recordings_fts.rowid = recordings.rowid
                    AND recordings_fts MATCH ?
                ORDER BY recordings.timestamp DESC
                LIMIT ? OFFSET ?
                """,
                arguments: [pattern, limit, offset]
            )
        }
    }
}
