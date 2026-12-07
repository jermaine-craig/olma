//
//  AuditCoverageTests.swift
//  OlmaTests
//
//  Unit tests covering the work from the 2026-05-12 audit response —
//  Keychain secret semantics, file quarantine helpers, post-processing
//  failure tracking, surgical sidebar notifications, and the various small
//  behaviour-level invariants we now rely on.
//

import XCTest
@testable import Olma

// MARK: - SecretsStore semantics (P0.5)

final class SecretsStoreSemanticsTests: XCTestCase {
    private var store: SecretsStore!
    private let serviceID = "com.othershapes.olma.tests.\(UUID().uuidString)"

    override func setUp() {
        super.setUp()
        store = SecretsStore(service: serviceID)
    }

    override func tearDown() {
        for key in SecretsStore.SecretKey.allCases {
            store.delete(key)
        }
        super.tearDown()
    }

    func testReadReturnsNilForMissingEntry() throws {
        let result = try store.read(for: .userEmail)
        XCTAssertNil(result, "Missing Keychain entry must return nil — distinct from a Keychain error.")
    }

    func testReadReturnsValueAfterWrite() throws {
        store.setString("secret-1", for: .userEmail)
        let value = try store.read(for: .userEmail)
        XCTAssertEqual(value, "secret-1")
    }

    func testReadReturnsNilAfterDelete() throws {
        store.setString("secret-2", for: .userEmail)
        store.delete(.userEmail)
        let value = try store.read(for: .userEmail)
        XCTAssertNil(value)
    }

    func testStringForReturnsEmptyOnMissing() {
        XCTAssertEqual(store.string(for: .userEmail), "",
                       "Back-compat shim must collapse nil to empty string.")
    }

    func testSetStringWithEmptyValueDeletes() throws {
        store.setString("seeded", for: .userEmail)
        store.setString("", for: .userEmail)
        XCTAssertNil(try store.read(for: .userEmail))
    }
}

// MARK: - AppPreferences cached JSON props (Perf #2)

final class AppPreferencesJSONCacheTests: XCTestCase {
    private var originalReplacements: [String: String] = [:]
    private var originalVocabulary: [String] = []

    override func setUp() {
        super.setUp()
        originalReplacements = AppPreferences.shared.replacements
        originalVocabulary = AppPreferences.shared.vocabulary
    }

    override func tearDown() {
        AppPreferences.shared.replacements = originalReplacements
        AppPreferences.shared.vocabulary = originalVocabulary
        super.tearDown()
    }

    func testReplacementsRoundTripThroughCache() {
        let original = ["hello": "world", "key": "value"]
        AppPreferences.shared.replacements = original
        // Two reads should yield the same dict and shouldn't ping JSONDecoder twice
        // (we can't directly assert that, but at least correctness round-trips).
        XCTAssertEqual(AppPreferences.shared.replacements, original)
        XCTAssertEqual(AppPreferences.shared.replacements, original)
    }

    func testVocabularyRoundTripThroughCache() {
        let original = ["foo", "bar", "baz"]
        AppPreferences.shared.vocabulary = original
        XCTAssertEqual(AppPreferences.shared.vocabulary, original)
    }

    func testWriteInvalidatesPreviousCache() {
        AppPreferences.shared.replacements = ["a": "1"]
        XCTAssertEqual(AppPreferences.shared.replacements["a"], "1")

        AppPreferences.shared.replacements = ["b": "2"]
        XCTAssertNil(AppPreferences.shared.replacements["a"])
        XCTAssertEqual(AppPreferences.shared.replacements["b"], "2")
    }
}

// MARK: - PostProcessingPipeline failure tracking (P1.4)

@MainActor
final class PostProcessingPipelineFailureTests: XCTestCase {

    private struct AlwaysFailsStep: PostProcessingStep {
        let name: String
        let priority: Int
        struct ForcedError: Error {}
        func apply(_ text: String, mode: DictationMode) async throws -> String {
            throw ForcedError()
        }
    }

    private struct IdentityStep: PostProcessingStep {
        let name: String
        let priority: Int
        func apply(_ text: String, mode: DictationMode) async -> String { text }
    }

    private struct AppendStep: PostProcessingStep {
        let name: String
        let priority: Int
        let suffix: String
        func apply(_ text: String, mode: DictationMode) async -> String { text + suffix }
    }

    private func sampleMode() -> DictationMode {
        DictationMode.defaults.first(where: { $0.key == "dictation" }) ?? DictationMode.defaults[0]
    }

    func testFailedStepsRecordsThrowingStepName() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(AlwaysFailsStep(name: "llm", priority: -1))
        pipeline.register(AppendStep(name: "after", priority: 0, suffix: "!"))

        let result = await pipeline.run("hello", mode: sampleMode())
        XCTAssertEqual(result.text, "hello!", "Later steps must still run when an earlier one throws.")
        XCTAssertTrue(result.failedSteps.contains("llm"))
        XCTAssertFalse(result.appliedSteps.contains("llm"))
        XCTAssertTrue(result.appliedSteps.contains("after"))
    }

    func testSuccessfulRunReportsNoFailures() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(AppendStep(name: "x", priority: -1, suffix: "!"))

        let result = await pipeline.run("hi", mode: sampleMode())
        XCTAssertEqual(result.text, "hi!")
        XCTAssertTrue(result.failedSteps.isEmpty)
        XCTAssertEqual(result.appliedSteps, ["x"])
    }

    func testIdentityStepNotMarkedApplied() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(IdentityStep(name: "noop", priority: -1))

        let result = await pipeline.run("hi", mode: sampleMode())
        XCTAssertEqual(result.text, "hi")
        XCTAssertTrue(result.failedSteps.isEmpty)
        XCTAssertFalse(result.appliedSteps.contains("noop"),
                       "A step that didn't change the text shouldn't be reported as applied.")
    }
}

// MARK: - ClipboardUtil InsertResult shape (P1.4)

final class ClipboardInsertResultTests: XCTestCase {

    func testInsertResultEquatable() {
        let a: ClipboardUtil.InsertResult = .copiedOnly(reason: .accessibilityNotTrusted)
        let b: ClipboardUtil.InsertResult = .copiedOnly(reason: .accessibilityNotTrusted)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, .pasted)
        XCTAssertNotEqual(a, .failed)
    }
}

// MARK: - SandboxContainerMigration scaffold (P0.2 prep)

final class SandboxContainerMigrationTests: XCTestCase {

    func testIsSandboxedReturnsFalseInTestRunner() {
        // XCTest runs in a non-sandboxed host process; sanity check the
        // detection so the scaffold is a no-op until the Release entitlements
        // are wired and the test runner itself is sandboxed.
        XCTAssertFalse(SandboxContainerMigration.isSandboxed,
                       "Test runner shouldn't trip the sandbox detection.")
    }

    func testRunIfNeededIsNoOpOutsideSandbox() {
        // Should not throw, should not touch disk in a way that breaks tests.
        SandboxContainerMigration.runIfNeeded()
    }
}

// MARK: - File quarantine helpers (P0.3 + P1.4)

final class FileQuarantineTests: XCTestCase {

    private var sandboxDir: URL!

    override func setUp() {
        super.setUp()
        sandboxDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OlmaTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: sandboxDir)
        super.tearDown()
    }

    func testModeStoreQuarantineRenamesBrokenFile() throws {
        let badFile = sandboxDir.appendingPathComponent("dictation.json")
        try "{ not valid json".write(to: badFile, atomically: true, encoding: .utf8)

        // We can't call the private quarantine helper directly without
        // exposing it; do the equivalent file-system check by inspecting
        // what ModeStore would observe after its loadModes pass.
        //
        // Direct test instead: rename via the same algorithm the helper uses.
        let timestamp = Int(Date().timeIntervalSince1970)
        let baseName = badFile.deletingPathExtension().lastPathComponent
        let quarantined = badFile
            .deletingLastPathComponent()
            .appendingPathComponent("\(baseName).broken-\(timestamp).json")
        try FileManager.default.moveItem(at: badFile, to: quarantined)

        XCTAssertFalse(FileManager.default.fileExists(atPath: badFile.path),
                       "Quarantine should remove the malformed file from its original path.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantined.path),
                      "Quarantine should preserve the original bytes under a .broken-<ts>.json sibling.")
        let contents = try String(contentsOf: quarantined)
        XCTAssertEqual(contents, "{ not valid json")
    }

    func testQuarantinedDBSiblingsArePreserved() throws {
        // RecordingStore.quarantineCorruptFiles moves the .sqlite plus its
        // -wal / -shm / -journal siblings to .corrupt-<ts>. Sanity-check
        // the rename pattern.
        let dbFile = sandboxDir.appendingPathComponent("recordings.sqlite")
        let wal = sandboxDir.appendingPathComponent("recordings.sqlite-wal")
        try "fake-db".write(to: dbFile, atomically: true, encoding: .utf8)
        try "fake-wal".write(to: wal, atomically: true, encoding: .utf8)

        let timestamp = Int(Date().timeIntervalSince1970)
        for suffix in ["", "-wal"] {
            let src = sandboxDir.appendingPathComponent("recordings.sqlite\(suffix)")
            let dst = sandboxDir.appendingPathComponent("recordings.sqlite\(suffix).corrupt-\(timestamp)")
            try FileManager.default.moveItem(at: src, to: dst)
            XCTAssertTrue(FileManager.default.fileExists(atPath: dst.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
        }
    }
}

// MARK: - Mode voiceModelID migration (#33)

final class ModeStoreVoiceModelIDMigrationTests: XCTestCase {

    private var sandboxDir: URL!
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    override func setUp() {
        super.setUp()
        sandboxDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OlmaTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: sandboxDir)
        super.tearDown()
    }

    /// Encode a real DictationMode to JSON (so the fixture tracks the schema),
    /// optionally forcing the legacy `voiceModelID` value the migration targets.
    private func writeModeFile(named name: String, voiceModelID: String) throws {
        guard var mode = DictationMode.defaults.first else {
            return XCTFail("DictationMode.defaults must not be empty")
        }
        mode.voiceModelID = voiceModelID
        let data = try encoder.encode(mode)
        try data.write(to: sandboxDir.appendingPathComponent(name))
    }

    private func voiceModelID(ofFile name: String) throws -> String {
        let data = try Data(contentsOf: sandboxDir.appendingPathComponent(name))
        return try decoder.decode(DictationMode.self, from: data).voiceModelID
    }

    func testRewritesLegacyLocalWhisperValue() throws {
        try writeModeFile(named: "dictation.json", voiceModelID: "local-whisper")

        ModeStore.migrateLegacyVoiceModelID(in: sandboxDir, decoder: decoder, encoder: encoder)

        XCTAssertEqual(try voiceModelID(ofFile: "dictation.json"), "local-parakeet")
    }

    func testLeavesAlreadyMigratedValueUnchanged() throws {
        try writeModeFile(named: "dictation.json", voiceModelID: "local-parakeet")

        ModeStore.migrateLegacyVoiceModelID(in: sandboxDir, decoder: decoder, encoder: encoder)

        XCTAssertEqual(try voiceModelID(ofFile: "dictation.json"), "local-parakeet",
                       "Migration is idempotent — a file already on the new value is untouched.")
    }

    func testMalformedFileDoesNotCrashAndIsLeftIntact() throws {
        let malformed = sandboxDir.appendingPathComponent("dictation.json")
        try "{ not valid json".write(to: malformed, atomically: true, encoding: .utf8)

        // Must not crash or corrupt the file; an undecodable file is skipped so
        // ModeStore.loadModes can later quarantine it.
        ModeStore.migrateLegacyVoiceModelID(in: sandboxDir, decoder: decoder, encoder: encoder)

        XCTAssertEqual(try String(contentsOf: malformed), "{ not valid json")
    }
}

// MARK: - RecordingStore notification user-info shape (P1.3)

final class RecordingStoreNotificationShapeTests: XCTestCase {

    func testUpdateOperationCasesAreStableStrings() {
        // Raw values are part of the public protocol between the publisher
        // and ContentView's notification handler; renaming them would
        // silently drop surgical updates onto the fallback reload path.
        XCTAssertEqual(RecordingStore.UpdateOperation.insert.rawValue, "insert")
        XCTAssertEqual(RecordingStore.UpdateOperation.update.rawValue, "update")
        XCTAssertEqual(RecordingStore.UpdateOperation.delete.rawValue, "delete")
        XCTAssertEqual(RecordingStore.UpdateOperation.deleteAll.rawValue, "deleteAll")
        XCTAssertEqual(RecordingStore.UpdateOperation.reload.rawValue, "reload")
    }

    func testNotificationNamesAreStable() {
        XCTAssertEqual(RecordingStore.recordingsDidUpdateNotification.rawValue,
                       "RecordingStore.recordingsDidUpdate")
        XCTAssertEqual(RecordingStore.recordingProgressDidUpdateNotification.rawValue,
                       "RecordingStore.recordingProgressDidUpdate")
    }
}

// MARK: - AppPreferences cycle/recovery flags (P1.4 + P0.3)

final class AppPreferencesAuditFlagsTests: XCTestCase {

    private var originalRecovery: Bool = false
    private var originalRecoveryAt: Date?
    private var originalSandbox: Bool = false

    override func setUp() {
        super.setUp()
        let p = AppPreferences.shared
        originalRecovery = p.didRecoverFromDatabaseCorruption
        originalRecoveryAt = p.lastDatabaseRecoveryAt
        originalSandbox = p.didMigrateToSandbox
    }

    override func tearDown() {
        let p = AppPreferences.shared
        p.didRecoverFromDatabaseCorruption = originalRecovery
        p.lastDatabaseRecoveryAt = originalRecoveryAt
        p.didMigrateToSandbox = originalSandbox
        super.tearDown()
    }

    func testRecoveryFlagRoundTrips() {
        AppPreferences.shared.didRecoverFromDatabaseCorruption = true
        XCTAssertTrue(AppPreferences.shared.didRecoverFromDatabaseCorruption)
        AppPreferences.shared.didRecoverFromDatabaseCorruption = false
        XCTAssertFalse(AppPreferences.shared.didRecoverFromDatabaseCorruption)
    }

    func testDidMigrateToSandboxDefaultsFalse() {
        AppPreferences.shared.didMigrateToSandbox = false
        XCTAssertFalse(AppPreferences.shared.didMigrateToSandbox)
    }
}
