import XCTest
@testable import Olma

final class FeedbackURLTests: XCTestCase {
    func testBuildsFullURL() {
        let url = FeedbackURL.build(version: "1.2.3", os: "15.4.0", email: "you@example.com")
        let s = url?.absoluteString
        XCTAssertEqual(
            s,
            "https://olma.app/feedback?source=app&v=1.2.3&os=15.4.0&email=you@example.com"
        )
    }

    func testOmitsEmptyVersionAndEmail() {
        let url = FeedbackURL.build(version: nil, os: "15.4.0", email: nil)
        XCTAssertEqual(url?.absoluteString, "https://olma.app/feedback?source=app&os=15.4.0")
    }

    func testPercentEncodesEmail() {
        let url = FeedbackURL.build(version: nil, os: "15.4.0", email: "a+b@x.io")
        XCTAssertEqual(url?.absoluteString.contains("email=a%2Bb@x.io"), true)
    }
}
