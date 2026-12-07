//
//  ModeAvailabilityGateTests.swift
//  OlmaTests
//
//  Covers the pure Apple-Intelligence gating logic for dictation modes:
//  non-rewriting modes are always selectable; rewriting modes follow the
//  on-device model's availability (selectable / prompt-to-enable / disabled).
//

import XCTest
@testable import Olma

final class ModeAvailabilityGateTests: XCTestCase {

    private var plainMode: DictationMode {
        DictationMode.defaults.first { !$0.requiresAppleIntelligence } ?? DictationMode.defaults[0]
    }

    private var rewritingMode: DictationMode {
        guard let mode = DictationMode.defaults.first(where: { $0.requiresAppleIntelligence }) else {
            XCTFail("Expected at least one rewriting default mode")
            return DictationMode.defaults[0]
        }
        return mode
    }

    func testPlainModeAlwaysSelectable() {
        for availability: OnDeviceRewriteAvailability in [.available, .appleIntelligenceNotEnabled, .modelNotReady, .deviceNotEligible] {
            XCTAssertEqual(plainMode.availabilityGate(availability), .selectable, "plain mode should ignore AI availability (\(availability))")
        }
    }

    func testRewritingModeSelectableWhenAvailable() {
        XCTAssertEqual(rewritingMode.availabilityGate(.available), .selectable)
    }

    func testRewritingModeActionableWhenOffOrDownloading() {
        XCTAssertEqual(
            rewritingMode.availabilityGate(.appleIntelligenceNotEnabled),
            .blockedActionable(reason: "Turn on Apple Intelligence")
        )
        XCTAssertEqual(
            rewritingMode.availabilityGate(.modelNotReady),
            .blockedActionable(reason: "Apple Intelligence is getting ready")
        )
    }

    func testRewritingModeDisabledWhenDeviceIneligible() {
        let gate = rewritingMode.availabilityGate(.deviceNotEligible)
        XCTAssertEqual(gate, .blockedDisabled(reason: "Not available on this Mac"))
        XCTAssertFalse(gate.isSelectable)
    }

    func testActionableGateIsNotHardDisabled() {
        // Actionable states must remain tappable so the tap can prompt the user.
        let gate = rewritingMode.availabilityGate(.appleIntelligenceNotEnabled)
        if case .blockedDisabled = gate {
            XCTFail("'not enabled' should be actionable (tappable), not hard-disabled")
        }
        XCTAssertEqual(gate.reason, "Turn on Apple Intelligence")
    }
}
