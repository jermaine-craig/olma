import XCTest
import CoreGraphics
@testable import Olma

// Locks the modifier-only hotkey's chord-isolation guard (2026-06-20 gap review,
// rank 11). The monitor used to fire on a mere subset check — pressing the
// selected modifier while ANY other modifier was held (Cmd+Opt+Esc, Opt+click,
// Cmd+Shift+arrows) spuriously started/stopped dictation. The selected modifier
// must be the SOLE tracked modifier in the event flags before it toggles.

final class ModifierIsolationTests: XCTestCase {
    private func isolated(_ flags: CGEventFlags, selected: CGEventFlags) -> Bool {
        ModifierKeyMonitor.isSelectedModifierIsolated(flags: flags, selected: selected)
    }

    func testSelectedModifierAloneIsIsolated() {
        XCTAssertTrue(isolated(.maskCommand, selected: .maskCommand))
    }

    func testSelectedModifierWithAnotherModifierIsNotIsolated() {
        // The exact chord bug: Cmd pressed while Option is already held.
        XCTAssertFalse(isolated([.maskCommand, .maskAlternate], selected: .maskCommand))
    }

    func testReleasedSelectedModifierIsNotIsolated() {
        // On release the selected flag is gone, so it must read as not-isolated
        // (drives the key-up edge).
        XCTAssertFalse(isolated([], selected: .maskCommand))
    }

    func testCapsLockDoesNotBreakIsolation() {
        // A latched caps-lock must not permanently defeat the sole-modifier check.
        XCTAssertTrue(isolated([.maskCommand, .maskAlphaShift], selected: .maskCommand))
    }

    func testEmptySelectionIsNeverIsolated() {
        XCTAssertFalse(isolated(.maskCommand, selected: []))
    }

    func testOptionAloneIsolatedWhenOptionSelected() {
        XCTAssertTrue(isolated(.maskAlternate, selected: .maskAlternate))
    }

    func testWrongLoneModifierIsNotIsolated() {
        // Shift held, but Command is the selected trigger → no toggle.
        XCTAssertFalse(isolated(.maskShift, selected: .maskCommand))
    }
}

// Locks the press/release edge logic (2026-06-20 gap review, rank 8). When the OS
// disables the event tap (screen lock, modal, load timeout) the modifier-release
// event is swallowed, so `isModifierPressed` stays stuck true and recording runs
// to the 10-min cap. On tap re-enable the monitor re-derives the live state and
// the falling edge (was-pressed → now-released) must emit a key-up to stop it.
final class ModifierEdgeTests: XCTestCase {
    func testNoEdgeWhenStateUnchanged() {
        XCTAssertEqual(ModifierKeyMonitor.edge(wasPressed: false, nowPressed: false), .none)
        XCTAssertEqual(ModifierKeyMonitor.edge(wasPressed: true, nowPressed: true), .none)
    }

    func testRisingEdgeIsKeyDown() {
        XCTAssertEqual(ModifierKeyMonitor.edge(wasPressed: false, nowPressed: true), .keyDown)
    }

    func testFallingEdgeIsKeyUp() {
        // The stuck-recording recovery: re-syncing to a released key emits key-up.
        XCTAssertEqual(ModifierKeyMonitor.edge(wasPressed: true, nowPressed: false), .keyUp)
    }
}

// Rank 9: when the event tap can't be created (Input Monitoring denied), the
// modifier-only path used to disable the combo hotkey AND fail to start the tap,
// leaving a fully dead hotkey with no recovery until relaunch. The combo path
// must now stay live as a fallback. The routing is pure so it's tested directly.
final class InputPathPlanTests: XCTestCase {
    func testNoModifierUsesComboHotkey() {
        XCTAssertEqual(
            ShortcutManager.inputPathPlan(modifierOnlyRequested: false, tapStarted: false), .comboHotkey)
        XCTAssertEqual(
            ShortcutManager.inputPathPlan(modifierOnlyRequested: false, tapStarted: true), .comboHotkey)
    }

    func testModifierOnlyWhenTapStarts() {
        XCTAssertEqual(
            ShortcutManager.inputPathPlan(modifierOnlyRequested: true, tapStarted: true), .modifierOnly)
    }

    func testFallsBackToComboWhenTapFails() {
        // Input Monitoring denied → tap fails → keep the combo hotkey live.
        XCTAssertEqual(
            ShortcutManager.inputPathPlan(modifierOnlyRequested: true, tapStarted: false),
            .comboFallbackTapUnavailable)
    }
}

// Rank 13: the hold-to-record release decision. A key-up stops recording only
// when hold-to-record is on AND the key was held past the threshold (hold mode);
// a quick tap (release before the threshold, holdMode == false) is a toggle and
// must NOT stop on release. Pure so the truth table is locked without timers.
final class HoldToggleKeyUpTests: XCTestCase {
    func testHeldReleaseStopsRecording() {
        XCTAssertEqual(
            ShortcutManager.keyUpAction(holdToRecordEnabled: true, holdModeReached: true), .stopRecording)
    }

    func testTapReleaseDoesNotStop() {
        // Released before the hold threshold → a toggle, handled on the next press.
        XCTAssertEqual(
            ShortcutManager.keyUpAction(holdToRecordEnabled: true, holdModeReached: false), .none)
    }

    func testHoldDisabledNeverStopsOnRelease() {
        XCTAssertEqual(
            ShortcutManager.keyUpAction(holdToRecordEnabled: false, holdModeReached: true), .none)
        XCTAssertEqual(
            ShortcutManager.keyUpAction(holdToRecordEnabled: false, holdModeReached: false), .none)
    }
}
