import SwiftUI
import XCTest
@testable import Olma

/// Visual snapshot coverage for the floating recorder pill — the borderless
/// overlay a user sees on every dictation. Unit tests can't see layout, so these
/// pixel-compare each presentation state against a committed reference. Add a
/// state → add a `Snapshot.assert`.
///
/// Run:  Scripts/qa/run-qa.sh PillSnapshotTests
/// Re-record after an intended visual change:
///       OLMA_SNAPSHOT_RECORD=1 in the test process environment.
@MainActor
final class PillSnapshotTests: XCTestCase {

    private var previousModeKey: String!
    private var previousPillStyle: Any?

    override func setUp() async throws {
        try await super.setUp()
        // Pin the selected mode so the idle state's mode chip ("Default") is
        // deterministic regardless of the dev machine's last-used mode.
        previousModeKey = ModeStore.shared.selectedModeKey
        ModeStore.shared.selectedModeKey = "dictation"
        // Pin the pill style: the recording state branches to a minimal brand-ring
        // pill when the user's `recorderPillStyle` is "minimal". Snapshot the
        // canonical full pill instead of whatever this machine has set.
        previousPillStyle = UserDefaults.standard.object(forKey: "recorderPillStyle")
        UserDefaults.standard.set("default", forKey: "recorderPillStyle")
    }

    override func tearDown() async throws {
        ModeStore.shared.selectedModeKey = previousModeKey
        UserDefaults.standard.set(previousPillStyle, forKey: "recorderPillStyle")
        try await super.tearDown()
    }

    /// Each state is rendered with shadow off (it bleeds outside the frame) and a
    /// fixed padding so the canvas is stable, pinned to dark scheme since the pill
    /// uses absolute warm-tone colours.
    private func pill(_ presentation: OlmaRecorderPill.Presentation) -> some View {
        OlmaRecorderPill(presentation: presentation, castsShadow: false)
            .padding(8)
            .colorScheme(.dark)
    }

    func testIdleState() {
        Snapshot.assert(
            pill(.idle(prompt: "Press to dictate", shortcut: "⌥Space")),
            named: "pill-idle",
            usesAppKitHosting: true
        )
    }

    func testRecordingState() {
        Snapshot.assert(
            pill(.recording(
                mode: "Default",
                modeIconName: nil,
                hint: "Speak now",
                finishKey: "⏎",
                cancelKey: "esc"
            )),
            named: "pill-recording",
            usesAppKitHosting: true
        )
    }

    func testProcessingState() {
        Snapshot.assert(
            pill(.processing(title: "Transcribing", hint: "one moment")),
            named: "pill-processing",
            usesAppKitHosting: true
        )
    }

    func testDoneState() {
        Snapshot.assert(
            pill(.done(title: "Done", hint: "pasted into place", closeKey: "esc")),
            named: "pill-done",
            usesAppKitHosting: true
        )
    }

    /// The accessibility-skipped done state: text was copied but not pasted, with
    /// an actionable "Grant access" button (the recovery for the auto-paste gap).
    func testDoneAccessibilityGrantState() {
        let view = OlmaRecorderPill(
            presentation: .done(title: "Copied to clipboard", hint: "", closeKey: "esc"),
            castsShadow: false,
            onGrantAccessibility: {}
        )
        .padding(8)
        .colorScheme(.dark)
        Snapshot.assert(view, named: "pill-done-grant", usesAppKitHosting: true)
    }
}
