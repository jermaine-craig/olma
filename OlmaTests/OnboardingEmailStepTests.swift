import XCTest
@testable import Olma

/// Covers the pure Continue-tap decision for the onboarding email step:
/// empty proceeds (email is optional), valid subscribes + proceeds, and a
/// non-empty malformed address shows the inline error without advancing.
final class OnboardingEmailStepTests: XCTestCase {

    func testEmptyEmailProceeds() {
        XCTAssertEqual(OnboardingEmailDecision.onContinue(email: ""), .proceed)
        XCTAssertEqual(OnboardingEmailDecision.onContinue(email: "   "), .proceed)
    }

    func testValidEmailSubscribesAndProceeds() {
        XCTAssertEqual(
            OnboardingEmailDecision.onContinue(email: "jermaine@kwanda.co"),
            .subscribeAndProceed(email: "jermaine@kwanda.co")
        )
    }

    func testValidEmailIsTrimmedBeforeSubscribing() {
        XCTAssertEqual(
            OnboardingEmailDecision.onContinue(email: "  hi@example.com  "),
            .subscribeAndProceed(email: "hi@example.com")
        )
    }

    func testNonEmptyMalformedEmailShowsError() {
        XCTAssertEqual(OnboardingEmailDecision.onContinue(email: "notanemail"), .showError)
        XCTAssertEqual(OnboardingEmailDecision.onContinue(email: "missing@tld"), .showError)
        XCTAssertEqual(OnboardingEmailDecision.onContinue(email: "@nolocal.com"), .showError)
        XCTAssertEqual(OnboardingEmailDecision.onContinue(email: "two@@at.com"), .showError)
    }

    func testIsValidEmailFormatCheck() {
        XCTAssertTrue(OnboardingEmailDecision.isValidEmail("a@b.co"))
        XCTAssertFalse(OnboardingEmailDecision.isValidEmail(""))
        XCTAssertFalse(OnboardingEmailDecision.isValidEmail("a@b"))
        XCTAssertFalse(OnboardingEmailDecision.isValidEmail("a b@c.com"))
    }
}
