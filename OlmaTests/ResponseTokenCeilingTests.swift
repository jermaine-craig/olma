import XCTest
@testable import Olma

/// Bounds for `LLMRewriteService.responseTokenCeiling` — the per-input cap on
/// on-device generation. Pure and fast (no model), so it runs in the normal suite.
final class ResponseTokenCeilingTests: XCTestCase {

    func testShortInputGetsTheFloor() {
        // A tiny dictation must still allow a full short reply, not a starved one.
        XCTAssertEqual(LLMRewriteService.responseTokenCeiling(forInput: "hi"), 320)
        XCTAssertEqual(LLMRewriteService.responseTokenCeiling(forInput: ""), 320)
    }

    func testLongInputStaysUnderTheCeiling() {
        // A very long dictation is bounded so runaway generation can't stall paste.
        let huge = String(repeating: "word ", count: 5000)   // ~25k chars
        XCTAssertEqual(LLMRewriteService.responseTokenCeiling(forInput: huge), 1600)
    }

    func testMidRangeScalesWithInput() {
        // ~1000 chars ≈ 250 est tokens → 250*2 + 160 = 660, inside the bounds.
        let mid = String(repeating: "a", count: 1000)
        let ceiling = LLMRewriteService.responseTokenCeiling(forInput: mid)
        XCTAssertEqual(ceiling, 660)
        XCTAssertGreaterThan(ceiling, 320)
        XCTAssertLessThan(ceiling, 1600)
    }

    func testCeilingIsMonotonicInInputLength() {
        // Longer input never yields a smaller ceiling.
        var previous = 0
        for chars in stride(from: 0, through: 30_000, by: 500) {
            let input = String(repeating: "a", count: chars)
            let ceiling = LLMRewriteService.responseTokenCeiling(forInput: input)
            XCTAssertGreaterThanOrEqual(ceiling, previous)
            previous = ceiling
        }
    }
}
