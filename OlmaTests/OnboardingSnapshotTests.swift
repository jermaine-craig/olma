import SwiftUI
import XCTest
@testable import Olma

/// Visual snapshot coverage for onboarding. Only the welcome step is captured:
/// it's the first impression and fully deterministic. The later steps are
/// deliberately not snapshotted yet — several depend on live machine state
/// (permissions granted, model downloaded) or embed an `NSViewRepresentable`
/// (the shortcut recorder), so they'd need injectable seams to be deterministic.
/// The step views are also `private`, so reaching them needs a production change.
///
/// Run:  Scripts/qa/run-qa.sh OnboardingSnapshotTests
@MainActor
final class OnboardingSnapshotTests: XCTestCase {

    func testWelcomeStep() {
        let view = OnboardingView()
            .environmentObject(AppState())
            .frame(width: 720, height: 600)
        Snapshot.assert(view, named: "onboarding-welcome")
    }
}
