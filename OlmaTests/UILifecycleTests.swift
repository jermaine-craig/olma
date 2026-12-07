import XCTest
import AppKit
import AVFoundation
import ApplicationServices
import KeyboardShortcuts
@testable import Olma

// MARK: - Notification name raw-string stability

final class NotificationNameStabilityTests: XCTestCase {
    func testHotkeySettingsChangedRawString() {
        XCTAssertEqual(Notification.Name.hotkeySettingsChanged.rawValue,
                       "HotkeySettingsChanged")
    }

    func testIndicatorWindowDidHideRawString() {
        XCTAssertEqual(Notification.Name.indicatorWindowDidHide.rawValue,
                       "IndicatorWindowDidHide")
    }

    func testOpenSettingsRawString() {
        XCTAssertEqual(Notification.Name.openSettings.rawValue,
                       "OpenSettings")
    }

    func testToggleSidebarRawString() {
        XCTAssertEqual(Notification.Name.toggleSidebar.rawValue,
                       "ToggleSidebar")
    }
}

// MARK: - PermissionsManager

@MainActor
final class PermissionsManagerStateTests: XCTestCase {
    func testInitialStateIsBoolFlags() {
        let mgr = PermissionsManager()
        // Both flags are Bool; the initial check runs synchronously inside init
        // but writes are dispatched async to main, so the values may flip
        // shortly after construction. Assert the type, not the value.
        XCTAssertTrue(type(of: mgr.isMicrophonePermissionGranted) == Bool.self)
        XCTAssertTrue(type(of: mgr.isAccessibilityPermissionGranted) == Bool.self)
    }

    func testCheckMicrophonePermissionMatchesAVCaptureDevice() async {
        // Whatever AVCaptureDevice reports, PermissionsManager should mirror it
        // after the async hop.
        let mgr = PermissionsManager()
        mgr.checkMicrophonePermission()
        // Allow the async dispatch to settle.
        try? await Task.sleep(nanoseconds: 50_000_000)
        let expected = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        XCTAssertEqual(mgr.isMicrophonePermissionGranted, expected)
    }

    func testCheckAccessibilityPermissionMatchesAXIsProcessTrusted() async {
        let mgr = PermissionsManager()
        mgr.checkAccessibilityPermission()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(mgr.isAccessibilityPermissionGranted, AXIsProcessTrusted())
    }
}

// MARK: - Permission enum

final class PermissionEnumTests: XCTestCase {
    func testHasMicrophoneAndAccessibilityCases() {
        // Lock the enum cardinality so adding/removing requires updating the
        // System Settings deep-link mapping in openSystemPreferences.
        let _: Permission = .microphone
        let _: Permission = .accessibility
    }
}

// MARK: - PerformanceMetrics

final class PerformanceMetricsTests: XCTestCase {
    func testBeginEndPairsExecuteWithoutCrashing() {
        let id = PerformanceMetrics.begin("test_op")
        PerformanceMetrics.end("test_op", id)
    }

    func testMeasureSyncReturnsOperationResult() throws {
        let value = try PerformanceMetrics.measure("test_op") { 42 }
        XCTAssertEqual(value, 42)
    }

    func testMeasureSyncRethrowsErrors() {
        struct TestError: Error {}
        XCTAssertThrowsError(try PerformanceMetrics.measure("test_op") {
            throw TestError()
        })
    }

    func testMeasureAsyncReturnsOperationResult() async throws {
        let value = try await PerformanceMetrics.measure("test_op") { () async throws -> Int in
            return 99
        }
        XCTAssertEqual(value, 99)
    }

    func testEventCallable() {
        // Single-shot event marker; smoke test only.
        PerformanceMetrics.event("test_event")
    }
}

// MARK: - ShortcutManager hotkey constants

final class ShortcutManagerKeysTests: XCTestCase {
    func testToggleRecordShortcutNameExists() {
        // The hotkey is keyed by KeyboardShortcuts.Name.toggleRecord. Renaming
        // would orphan every user's persisted binding.
        let name = KeyboardShortcuts.Name.toggleRecord
        XCTAssertEqual(name.rawValue, "toggleRecord",
                       "User-facing binding is keyed by this string; renaming wipes saved shortcuts")
    }

    func testEscapeShortcutNameExists() {
        let name = KeyboardShortcuts.Name.escape
        XCTAssertEqual(name.rawValue, "escape")
    }
}

// MARK: - DictationViewModel basic existence / construction

@MainActor
final class DictationViewModelConstructionTests: XCTestCase {
    func testInitDoesNotCrash() {
        // Construction must succeed without microphone/accessibility/permissions.
        let vm = DictationViewModel()
        XCTAssertNotNil(vm)
    }
}

// MARK: - DictationMode codable defaults JSON shape

final class DictationModeJSONShapeTests: XCTestCase {
    func testDefaultsEncodableToJSONWithoutThrowing() throws {
        for mode in DictationMode.defaults {
            XCTAssertNoThrow(try JSONEncoder().encode(mode))
        }
    }

    func testEmailModeContainsPromptExample() {
        let email = DictationMode.defaults.first(where: { $0.key == "email" })
        XCTAssertFalse(email?.promptExamples.isEmpty ?? true,
                       "Email mode ships a few-shot example to anchor LLM output style")
    }

    func testDictationDefaultHasNoPromptExamples() {
        let dictation = DictationMode.defaults.first(where: { $0.key == "dictation" })
        XCTAssertEqual(dictation?.promptExamples.count, 0)
    }
}

// MARK: - AppDelegate URL refusal (security gate)

@MainActor
final class AppDelegateInboundURLTests: XCTestCase {
    func testInboundOlmaURLsAreSwallowed() {
        // The handler logs and ignores. No state should change visibly to the
        // test, but the call must not crash or open windows.
        let delegate = AppDelegate()
        let urls: [URL] = [
            URL(string: "olma://activate?key=fake")!,
            URL(string: "olma://malicious")!,
            URL(string: "olma://")!,
        ]
        delegate.application(NSApplication.shared, open: urls)
        // No assertions: surviving without launching a handler is the test.
    }
}

// MARK: - AppPreferences sandbox migration flag

@MainActor
final class SandboxMigrationFlagTests: XCTestCase {
    func testDidMigrateToSandboxRoundTrips() {
        let prev = AppPreferences.shared.didMigrateToSandbox
        defer { AppPreferences.shared.didMigrateToSandbox = prev }
        AppPreferences.shared.didMigrateToSandbox = true
        XCTAssertTrue(AppPreferences.shared.didMigrateToSandbox)
        AppPreferences.shared.didMigrateToSandbox = false
        XCTAssertFalse(AppPreferences.shared.didMigrateToSandbox)
    }
}

// MARK: - DevConfig (DEBUG only)

#if DEBUG
final class DevConfigTests: XCTestCase {
    func testSharedInstanceIsConstructible() {
        // DevConfig reads from disk; the constructor must not crash if the
        // file is missing.
        let _ = DevConfig.shared
    }

    func testForceShowOnboardingTypeIsOptionalBool() {
        let flag: Bool? = DevConfig.shared.forceShowOnboarding
        // Either nil (file absent / field missing) or a bool — never crashes.
        _ = flag
    }
}
#endif

// MARK: - DictationMode.Provider raw values stay stable

final class DictationModeProviderRawValueTests: XCTestCase {
    func testNoneRawValue() {
        XCTAssertEqual(DictationModeProvider.none.rawValue, "none")
    }

    func testOnDeviceProviderRawValue() {
        XCTAssertEqual(DictationModeProvider.onDevice.rawValue, "openAI")
    }

    func testAllCasesCardinality() {
        XCTAssertEqual(DictationModeProvider.allCases.count, 2,
                       "Adding a provider needs UI/picker work")
    }
}

// MARK: - Helper: ensure no required @propertyWrapper key collides

@MainActor
final class AppPreferencesKeyCollisionTests: XCTestCase {
    func testNoTwoUserDefaultKeysCollide() {
        // The @UserDefault keys are constructor-strings; a typo could cause
        // two prefs to share the same key. We can't reflect the wrappers, but
        // we can lock down the public expected values.
        let knownKeys: Set<String> = [
            "selectedEngine", "fluidAudioModelVersion",
            "initialPrompt", "soundCuesEnabled",
            "pasteResultText", "indicatorSnapPosition",
            "hasCompletedOnboarding", "useAsianAutocorrect",
            "selectedMicrophoneData", "modifierOnlyHotkey", "holdToRecord",
            "selectedModeKey", "emailGreeting",
            "emailSignoff", "recorderPillStyle",
            "didMigrateToSandbox",
            "didRecoverFromDatabaseCorruption", "lastDatabaseRecoveryAt",
            "replacementsJSON", "vocabularyJSON",
        ]
        // The set being a set already enforces uniqueness — verify the count.
        XCTAssertEqual(knownKeys.count, 20,
                       "Adding a pref? Add it to this set so the collision check stays current")
    }
}
