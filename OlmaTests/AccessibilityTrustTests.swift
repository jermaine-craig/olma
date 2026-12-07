//
//  AccessibilityTrustTests.swift
//  OlmaTests
//
//  Covers the pure decision logic behind the macOS 26 (Tahoe) live
//  accessibility-trust detection: the AXError → trust verdict mapping and the
//  banner state machine. The live Finder probe and relaunch are integration
//  behaviour (depend on live TCC state) and are verified manually.
//

import XCTest
import ApplicationServices
@testable import Olma

final class AccessibilityTrustVerdictTests: XCTestCase {

    func testReadableAttributeMeansTrusted() {
        XCTAssertEqual(AccessibilityTrust.verdict(for: .success), true)
        XCTAssertEqual(AccessibilityTrust.verdict(for: .noValue), true)
        XCTAssertEqual(AccessibilityTrust.verdict(for: .attributeUnsupported), true)
    }

    func testApiDisabledMeansNotTrusted() {
        XCTAssertEqual(AccessibilityTrust.verdict(for: .apiDisabled), false)
    }

    func testAmbiguousErrorsAreInconclusive() {
        XCTAssertNil(AccessibilityTrust.verdict(for: .cannotComplete))
        XCTAssertNil(AccessibilityTrust.verdict(for: .notImplemented))
        XCTAssertNil(AccessibilityTrust.verdict(for: .invalidUIElement))
        XCTAssertNil(AccessibilityTrust.verdict(for: .failure))
    }
}

final class AccessibilityBannerStateTests: XCTestCase {

    func testNotTrustedIsMissingRegardlessOfLaunchState() {
        XCTAssertEqual(
            AccessibilityTrust.bannerState(liveTrusted: false, launchedUntrusted: true),
            .missing
        )
        XCTAssertEqual(
            AccessibilityTrust.bannerState(liveTrusted: false, launchedUntrusted: false),
            .missing
        )
    }

    func testTrustedAfterLaunchingUntrustedNeedsRestart() {
        // The core Tahoe case: granted mid-session, process started without it.
        XCTAssertEqual(
            AccessibilityTrust.bannerState(liveTrusted: true, launchedUntrusted: true),
            .needsRestart
        )
    }

    func testTrustedFromLaunchIsOk() {
        // Normal returning user: launched already trusted, nothing to surface.
        XCTAssertEqual(
            AccessibilityTrust.bannerState(liveTrusted: true, launchedUntrusted: false),
            .ok
        )
    }
}

// Rank 9: the Input Monitoring banner is only relevant when the user has opted
// into the modifier-only hotkey AND the listen-event tap is not permitted.
// Default combo-shortcut users never need Input Monitoring, so they must never
// see this banner.
final class InputMonitoringBannerTests: XCTestCase {
    func testNeededWhenModifierOnlyAndDenied() {
        XCTAssertTrue(PermissionsManager.inputMonitoringBannerNeeded(modifierOnlyMode: true, granted: false))
    }

    func testNotNeededWhenModifierOnlyButGranted() {
        XCTAssertFalse(PermissionsManager.inputMonitoringBannerNeeded(modifierOnlyMode: true, granted: true))
    }

    func testNotNeededForComboUsersEvenIfDenied() {
        // The default cohort doesn't use the listen tap, so a denied state is moot.
        XCTAssertFalse(PermissionsManager.inputMonitoringBannerNeeded(modifierOnlyMode: false, granted: false))
    }
}
