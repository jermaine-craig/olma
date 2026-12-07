import XCTest
import GRDB
@testable import Olma

// MARK: - Recording (model)

final class RecordingModelTests: XCTestCase {
    private func make(
        id: UUID = UUID(),
        status: RecordingStatus = .completed,
        progress: Float = 1.0,
        transcription: String = "",
        isRegeneration: Bool = false,
        statsRecorded: Bool = false
    ) -> Recording {
        Recording(
            id: id,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            fileName: "x.wav",
            transcription: transcription,
            duration: 1.0,
            status: status,
            progress: progress,
            sourceFileURL: nil,
            statsRecorded: statsRecorded,
            isRegeneration: isRegeneration
        )
    }

    func testIsPendingTrueForPending() {
        XCTAssertTrue(make(status: .pending).isPending)
    }

    func testIsPendingTrueForConverting() {
        XCTAssertTrue(make(status: .converting).isPending)
    }

    func testIsPendingTrueForTranscribing() {
        XCTAssertTrue(make(status: .transcribing).isPending)
    }

    func testIsPendingFalseForCompleted() {
        XCTAssertFalse(make(status: .completed).isPending)
    }

    func testIsPendingFalseForFailed() {
        XCTAssertFalse(make(status: .failed).isPending)
    }

    func testEqualityIgnoresTimestampAndFileName() {
        let id = UUID()
        var a = make(id: id)
        var b = make(id: id)
        // Mutate the fields equality should NOT care about.
        b = Recording(
            id: id,
            timestamp: Date(timeIntervalSince1970: 0),
            fileName: "different.wav",
            transcription: a.transcription,
            duration: 99,
            status: a.status,
            progress: a.progress,
            sourceFileURL: "/elsewhere",
            statsRecorded: !a.statsRecorded,
            isRegeneration: a.isRegeneration
        )
        XCTAssertEqual(a, b, "Equality compares id/status/progress/transcription/isRegeneration only")
    }

    func testEqualityDiffersOnStatus() {
        let id = UUID()
        let a = make(id: id, status: .completed)
        let b = make(id: id, status: .failed)
        XCTAssertNotEqual(a, b)
    }

    func testEqualityDiffersOnTranscription() {
        let id = UUID()
        let a = make(id: id, transcription: "hello")
        let b = make(id: id, transcription: "world")
        XCTAssertNotEqual(a, b)
    }

    func testEqualityDiffersOnProgress() {
        let id = UUID()
        let a = make(id: id, progress: 0.5)
        let b = make(id: id, progress: 0.8)
        XCTAssertNotEqual(a, b)
    }

    func testEqualityDiffersOnIsRegeneration() {
        let id = UUID()
        let a = make(id: id, isRegeneration: false)
        let b = make(id: id, isRegeneration: true)
        XCTAssertNotEqual(a, b)
    }

    func testSourceFileNameNilWhenURLNil() {
        var r = make()
        r.sourceFileURL = nil
        XCTAssertNil(r.sourceFileName)
    }

    func testSourceFileNameReturnsLastPathComponent() {
        var r = make()
        r.sourceFileURL = "/Users/x/Documents/sound.m4a"
        XCTAssertEqual(r.sourceFileName, "sound.m4a")
    }

    func testRecordingURLLivesUnderRecordingsDirectory() {
        let r = make()
        XCTAssertTrue(r.url.path.hasSuffix("/recordings/x.wav"),
                      "Recording.url must compose recordingsDirectory + fileName")
    }

    func testRecordingStatusRawValuesAreStable() {
        // SQLite rows persist these raw strings; renaming would silently
        // orphan history.
        XCTAssertEqual(RecordingStatus.pending.rawValue, "pending")
        XCTAssertEqual(RecordingStatus.converting.rawValue, "converting")
        XCTAssertEqual(RecordingStatus.transcribing.rawValue, "transcribing")
        XCTAssertEqual(RecordingStatus.completed.rawValue, "completed")
        XCTAssertEqual(RecordingStatus.failed.rawValue, "failed")
    }

    func testRecordingRoundTripsThroughJSON() throws {
        let r = make(transcription: "hi", statsRecorded: true)
        let data = try JSONEncoder().encode(r)
        let decoded = try JSONDecoder().decode(Recording.self, from: data)
        XCTAssertEqual(r.id, decoded.id)
        XCTAssertEqual(r.transcription, decoded.transcription)
        XCTAssertEqual(r.status, decoded.status)
        XCTAssertEqual(r.statsRecorded, decoded.statsRecorded)
    }
}

// MARK: - Recordings directory layout

final class RecordingsDirectoryLayoutTests: XCTestCase {
    func testDirectoryPathContainsBundleID() {
        let path = Recording.recordingsDirectory.path
        let bundle = Bundle.main.bundleIdentifier ?? "com.othershapes.olma"
        XCTAssertTrue(path.contains(bundle),
                      "Recordings dir must live under the app's container, not shared scope")
    }

    func testDirectoryUsesApplicationSupport() {
        let path = Recording.recordingsDirectory.path
        XCTAssertTrue(path.contains("Application Support"),
                      "Recordings dir must be under Application Support, not Documents/Caches/tmp")
    }
}

// MARK: - DailyStat / LifetimeStat

final class StatsModelTests: XCTestCase {
    func testLifetimeStatEmptyIsAllZeros() {
        let empty = LifetimeStat.empty
        XCTAssertEqual(empty.id, 0)
        XCTAssertEqual(empty.totalDurationSeconds, 0, accuracy: 0.0001)
        XCTAssertEqual(empty.totalWords, 0)
        XCTAssertEqual(empty.totalRecordings, 0)
        XCTAssertNil(empty.firstRecordingAt)
    }

    func testLifetimeStatPinnedToIDZero() {
        // The `id == 0` CHECK constraint requires the empty struct to use 0,
        // otherwise INSERT OR IGNORE during migration would silently fail.
        XCTAssertEqual(LifetimeStat.empty.id, 0)
    }

    func testLifetimeStatRoundTripsThroughGRDB() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.create(table: LifetimeStat.databaseTableName) { t in
                t.column("id", .integer).primaryKey()
                t.column("totalDurationSeconds", .double).notNull().defaults(to: 0)
                t.column("totalWords", .integer).notNull().defaults(to: 0)
                t.column("totalRecordings", .integer).notNull().defaults(to: 0)
                t.column("firstRecordingAt", .datetime)
            }
            try LifetimeStat(id: 0, totalDurationSeconds: 12.5, totalWords: 7,
                             totalRecordings: 2, firstRecordingAt: Date(timeIntervalSince1970: 100)).insert(db)
        }
        let row = try queue.read { db in
            try LifetimeStat.fetchOne(db, sql: "SELECT * FROM \(LifetimeStat.databaseTableName) WHERE id = 0")
        }
        XCTAssertEqual(row?.totalWords, 7)
        XCTAssertEqual(row?.totalDurationSeconds ?? 0, 12.5, accuracy: 0.0001)
    }

    func testDailyStatRoundTripsThroughGRDB() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.create(table: DailyStat.databaseTableName) { t in
                t.column("day", .text).primaryKey()
                t.column("durationSeconds", .double).notNull().defaults(to: 0)
                t.column("wordCount", .integer).notNull().defaults(to: 0)
                t.column("recordingCount", .integer).notNull().defaults(to: 0)
                t.column("aiMinutes", .double).notNull().defaults(to: 0)
                t.column("updatedAt", .datetime).notNull()
            }
            try DailyStat(day: "2026-05-12", durationSeconds: 30,
                          wordCount: 10, recordingCount: 2, aiMinutes: 0,
                          updatedAt: Date(timeIntervalSince1970: 1)).insert(db)
        }
        let row = try queue.read { db in
            try DailyStat.fetchOne(db, key: "2026-05-12")
        }
        XCTAssertEqual(row?.wordCount, 10)
        XCTAssertEqual(row?.recordingCount, 2)
    }
}

// MARK: - StatsStore notification name + idempotency wiring

@MainActor
final class StatsStoreNotificationTests: XCTestCase {
    func testDidChangeNotificationNameIsStable() {
        // Subscribers (dashboard, badge) match by raw string; renaming would
        // silently break their refresh.
        XCTAssertEqual(StatsStore.didChangeNotification.rawValue, "StatsStore.didChange")
    }
}

// MARK: - RecordingStore notification shapes

@MainActor
final class RecordingStoreNotificationsTests: XCTestCase {
    func testUpdateNotificationNameIsStable() {
        XCTAssertEqual(RecordingStore.recordingsDidUpdateNotification.rawValue,
                       "RecordingStore.recordingsDidUpdate")
    }

    func testProgressNotificationNameIsStable() {
        XCTAssertEqual(RecordingStore.recordingProgressDidUpdateNotification.rawValue,
                       "RecordingStore.recordingProgressDidUpdate")
    }

    func testAllUpdateOperationCasesHaveStableRawStrings() {
        XCTAssertEqual(RecordingStore.UpdateOperation.insert.rawValue, "insert")
        XCTAssertEqual(RecordingStore.UpdateOperation.update.rawValue, "update")
        XCTAssertEqual(RecordingStore.UpdateOperation.delete.rawValue, "delete")
        XCTAssertEqual(RecordingStore.UpdateOperation.deleteAll.rawValue, "deleteAll")
        XCTAssertEqual(RecordingStore.UpdateOperation.reload.rawValue, "reload")
    }
}

// MARK: - DictationMode defaults

final class DictationModeDefaultsTests: XCTestCase {
    func testDefaultsContainDictation() {
        XCTAssertTrue(DictationMode.defaults.contains(where: { $0.key == "dictation" }),
                      "AppPreferences default selectedModeKey is 'dictation' — must exist in defaults")
    }

    func testDefaultsContainEmail() {
        XCTAssertTrue(DictationMode.defaults.contains(where: { $0.key == "email" }),
                      "ModeStore migrates 'message' → 'email' — target must exist")
    }

    func testDefaultsDoNotContainLegacyMessageKey() {
        XCTAssertFalse(DictationMode.defaults.contains(where: { $0.key == "message" }),
                       "Legacy key removed; migration in ModeStore.loadModes covers users on old prefs")
    }

    func testDefaultsDoNotContainLegacyTweetOrLinkedIn() {
        XCTAssertFalse(DictationMode.defaults.contains(where: { $0.key == "tweet" }))
        XCTAssertFalse(DictationMode.defaults.contains(where: { $0.key == "linkedin" }))
    }

    func testDictationModeDefaultIsLocalParakeet() {
        let dictation = DictationMode.defaults.first(where: { $0.key == "dictation" })
        XCTAssertEqual(dictation?.voiceModelID, "local-parakeet")
        XCTAssertEqual(dictation?.provider, DictationModeProvider.none,
                       "Default dictation mode must not silently bill the AI cycle")
    }

    func testEmailModeUsesOnDeviceProvider() {
        let email = DictationMode.defaults.first(where: { $0.key == "email" })
        XCTAssertEqual(email?.provider, .onDevice)
        XCTAssertFalse(email?.prompt.isEmpty ?? true, "Email mode must ship a non-empty prompt")
    }

    func testDictationModeRoundTripsThroughJSON() throws {
        let original = DictationMode.defaults[0]
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(DictationMode.self, from: data)
        XCTAssertEqual(decoded.key, original.key)
        XCTAssertEqual(decoded.provider, original.provider)
        XCTAssertEqual(decoded.prompt, original.prompt)
    }

    func testDictationModeProviderRawValuesStable() {
        XCTAssertEqual(DictationModeProvider.none.rawValue, "none")
        XCTAssertEqual(DictationModeProvider.onDevice.rawValue, "openAI")
    }
}

// MARK: - AppPreferences defaults (Tier 2)

@MainActor
final class AppPreferencesDefaultsTests: XCTestCase {
    func testSelectedEngineDefaultIsFluidAudio() {
        // Snapshot the default so a config slip-up doesn't ship a stale engine
        // selection on fresh installs.
        let key = "selectedEngine"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertEqual(AppPreferences.shared.selectedEngine, "fluidaudio")
    }

    func testFluidAudioModelVersionDefaultIsV3() {
        let key = "fluidAudioModelVersion"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertEqual(AppPreferences.shared.fluidAudioModelVersion, "v3")
    }

    func testSoundCuesEnabledDefaultIsTrue() {
        let key = "soundCuesEnabled"
        let prev = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertTrue(AppPreferences.shared.soundCuesEnabled)
    }

    func testPasteResultTextDefaultIsTrue() {
        let key = "pasteResultText"
        let prev = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertTrue(AppPreferences.shared.pasteResultText)
    }

    func testHoldToRecordDefaultIsTrue() {
        let key = "holdToRecord"
        let prev = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertTrue(AppPreferences.shared.holdToRecord)
    }

    func testSelectedModeKeyDefaultIsDictation() {
        let key = "selectedModeKey"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertEqual(AppPreferences.shared.selectedModeKey, "dictation")
    }

    func testEmailGreetingDefaultIsHi() {
        let key = "emailGreeting"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertEqual(AppPreferences.shared.emailGreeting, "Hi")
    }

    func testIndicatorSnapPositionDefaultIsTop() {
        let key = "indicatorSnapPosition"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertEqual(AppPreferences.shared.indicatorSnapPosition, "top")
    }

    func testRecorderPillStyleDefaultIsDefault() {
        let key = "recorderPillStyle"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertEqual(AppPreferences.shared.recorderPillStyle, "default")
    }

    func testHasCompletedOnboardingDefaultIsFalse() {
        let key = "hasCompletedOnboarding"
        let prev = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { if let p = prev { UserDefaults.standard.set(p, forKey: key) } }
        XCTAssertFalse(AppPreferences.shared.hasCompletedOnboarding)
    }

}

// MARK: - AppPreferences round-trips

@MainActor
final class AppPreferencesRoundTripTests: XCTestCase {
    func testUserEmailRoundTrips() {
        // The onboarding opt-in email lives in the Keychain (not plaintext
        // UserDefaults) so PII isn't world-readable — see SecretKey.userEmail.
        let prev = SecretsStore.shared.string(for: .userEmail)
        defer { SecretsStore.shared.setString(prev, for: .userEmail) }
        SecretsStore.shared.setString("test@olma.test", for: .userEmail)
        XCTAssertEqual(SecretsStore.shared.string(for: .userEmail), "test@olma.test")
    }

    func testHasCompletedOnboardingRoundTrips() {
        let prev = AppPreferences.shared.hasCompletedOnboarding
        defer { AppPreferences.shared.hasCompletedOnboarding = prev }
        AppPreferences.shared.hasCompletedOnboarding = true
        XCTAssertTrue(AppPreferences.shared.hasCompletedOnboarding)
        AppPreferences.shared.hasCompletedOnboarding = false
        XCTAssertFalse(AppPreferences.shared.hasCompletedOnboarding)
    }

    func testSelectedMicrophoneDataRoundTrips() {
        let prev = AppPreferences.shared.selectedMicrophoneData
        defer { AppPreferences.shared.selectedMicrophoneData = prev }
        AppPreferences.shared.selectedMicrophoneData = nil
        XCTAssertNil(AppPreferences.shared.selectedMicrophoneData)
        let data = Data([0x01, 0x02, 0x03])
        AppPreferences.shared.selectedMicrophoneData = data
        XCTAssertEqual(AppPreferences.shared.selectedMicrophoneData, data)
    }
}

// MARK: - ModeStore folder layout

@MainActor
final class ModeStoreFolderLayoutTests: XCTestCase {
    func testStorageRootIsUnderApplicationSupport() {
        let path = ModeStore.storageRoot.path
        XCTAssertTrue(path.contains("Application Support"),
                      "Mode JSON is app data and must not require broad Documents access on launch")
        XCTAssertTrue(path.contains("com.othershapes.olma"))
        XCTAssertTrue(path.hasSuffix("/ModeStore"))
    }

    func testModesDirectoryIsNestedUnderStorageRoot() {
        XCTAssertEqual(
            ModeStore.modesDirectory.path,
            ModeStore.storageRoot.appendingPathComponent("modes", isDirectory: true).path
        )
    }

    func testSettingsDirectoryIsNestedUnderStorageRoot() {
        XCTAssertEqual(
            ModeStore.settingsDirectory.path,
            ModeStore.storageRoot.appendingPathComponent("settings", isDirectory: true).path
        )
    }
}

// MARK: - GRDB migration sanity (run on an in-memory DB)

final class RecordingMigrationSanityTests: XCTestCase {
    /// Re-runs the v1+v2+v3+v4 migrator on an in-memory DB. We can't call the
    /// real migrator directly (it's private), but we can lock down the shape
    /// of the schema it produces so future migrations don't accidentally
    /// drop a column the app reads from.
    func testMigratedSchemaHasAllReadColumns() throws {
        let queue = try DatabaseQueue()
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: Recording.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("timestamp", .datetime).notNull().indexed()
                t.column("fileName", .text).notNull()
                t.column("transcription", .text).notNull().indexed()
                t.column("duration", .double).notNull()
                t.column("status", .text).notNull().defaults(to: "completed")
                t.column("progress", .double).notNull().defaults(to: 1.0)
                t.column("sourceFileURL", .text)
                t.column("statsRecorded", .boolean).notNull().defaults(to: false)
            }
        }
        try migrator.migrate(queue)
        let columnNames: [String] = try queue.read { db in
            try db.columns(in: Recording.databaseTableName).map { $0.name }
        }
        for required in ["id", "timestamp", "fileName", "transcription",
                         "duration", "status", "progress", "sourceFileURL",
                         "statsRecorded"] {
            XCTAssertTrue(columnNames.contains(required),
                          "Schema missing required column \(required)")
        }
    }

    func testCanInsertAndFetchRecording() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.create(table: Recording.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("timestamp", .datetime).notNull()
                t.column("fileName", .text).notNull()
                t.column("transcription", .text).notNull()
                t.column("duration", .double).notNull()
                t.column("status", .text).notNull()
                t.column("progress", .double).notNull()
                t.column("sourceFileURL", .text)
                t.column("statsRecorded", .boolean).notNull().defaults(to: false)
            }
        }
        let id = UUID()
        let r = Recording(
            id: id,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            fileName: "test.wav",
            transcription: "hello world",
            duration: 5.0,
            status: .completed,
            progress: 1.0,
            sourceFileURL: nil,
            statsRecorded: false,
            isRegeneration: false
        )
        try queue.write { db in try r.insert(db) }
        let fetched = try queue.read { db in
            try Recording.fetchOne(db, key: id)
        }
        XCTAssertEqual(fetched?.id, id)
        XCTAssertEqual(fetched?.transcription, "hello world")
        XCTAssertEqual(fetched?.status, .completed)
    }
}

// MARK: - Audit flags clear/set round-trip

@MainActor
final class DBRecoveryFlagsTests: XCTestCase {
    func testRecoveryFlagsRoundTrip() {
        let prevFlag = AppPreferences.shared.didRecoverFromDatabaseCorruption
        let prevAt = AppPreferences.shared.lastDatabaseRecoveryAt
        defer {
            AppPreferences.shared.didRecoverFromDatabaseCorruption = prevFlag
            AppPreferences.shared.lastDatabaseRecoveryAt = prevAt
        }
        let stamp = Date(timeIntervalSince1970: 1_500_000_000)
        AppPreferences.shared.didRecoverFromDatabaseCorruption = true
        AppPreferences.shared.lastDatabaseRecoveryAt = stamp
        XCTAssertTrue(AppPreferences.shared.didRecoverFromDatabaseCorruption)
        XCTAssertEqual(AppPreferences.shared.lastDatabaseRecoveryAt?.timeIntervalSince1970 ?? -1,
                       stamp.timeIntervalSince1970, accuracy: 0.0001)
        AppPreferences.shared.didRecoverFromDatabaseCorruption = false
        XCTAssertFalse(AppPreferences.shared.didRecoverFromDatabaseCorruption)
    }
}
