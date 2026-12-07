import XCTest
@testable import Olma

/// Deterministic guard for `LLMRewriteService.stripLeadingPreamble`. The
/// on-device rewrite model sometimes prepends meta-commentary ("Here is the
/// text with the requested formatting:") despite the "output only" prompt
/// instruction; the strip removes it. These cases run in CI (no model needed),
/// unlike the on-device `RewriteEvalTests`.
@MainActor
final class PreambleStripTests: XCTestCase {

    private func strip(_ s: String) -> String { LLMRewriteService.stripLeadingPreamble(s) }

    // MARK: - Strips genuine preambles

    func testStripsRequestedFormattingPreamble() {
        let input = "Here is the text with the requested formatting:\n\n- AirPods\n- Sunscreen"
        XCTAssertEqual(strip(input), "- AirPods\n- Sunscreen")
    }

    func testStripsFormattedVersionPreamble() {
        XCTAssertEqual(strip("Here's the formatted version:\n\nHello team."), "Hello team.")
    }

    func testStripsEmailPreambleWithLeadIn() {
        XCTAssertEqual(
            strip("Sure! Here is your email:\n\nHi Alex,\n\nThanks."),
            "Hi Alex,\n\nThanks."
        )
    }

    func testStripsBelowIsRewrite() {
        XCTAssertEqual(strip("Below is the rewritten text:\nDone."), "Done.")
    }

    // MARK: - Spares genuine content

    func testKeepsContentIntroEndingInColon() {
        // Real content that happens to end its first line in a colon — no task
        // meta-word, so it must survive untouched.
        let input = "I need to purchase the following items before flying to London on the 27th:\n\n- AirPods"
        XCTAssertEqual(strip(input), input)
    }

    func testKeepsHereIsWhenNotMetaCommentary() {
        // "Here is what we need to do:" opens like an announcement but names no
        // task (no text/format/email/…), so it's real content — keep it.
        let input = "Here is what we need to do:\n\n- Ship it"
        XCTAssertEqual(strip(input), input)
    }

    func testNoPreambleUnchanged() {
        XCTAssertEqual(strip("Hello world."), "Hello world.")
    }

    func testMidTextHereIsNotStripped() {
        let input = "We shipped today.\n\nHere is the text we used:\n\n- one"
        XCTAssertEqual(strip(input), input, "only a FIRST-line preamble is stripped")
    }

    // MARK: - Safety

    func testNeverStripsToEmpty() {
        // A pure-preamble output is returned unchanged rather than emptied.
        let input = "Here is the formatted text:"
        XCTAssertEqual(strip(input), input)
    }
}
