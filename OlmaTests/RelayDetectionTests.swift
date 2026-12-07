import XCTest
@testable import Olma

/// Deterministic tests for the relay-request detector that gates the email
/// recipient fix (`LLMRewriteService.isRelayRequest`). The rewrite itself is
/// non-deterministic (on-device model) and evaluated in `RewriteEvalTests`, but
/// the *detection* is pure logic — pin it here so the gate can't silently drift.
///
/// Relay = the speaker asks a second party to pass a message to a third party
/// ("can you let her know…"). It must NOT fire on plain broadcasts ("just
/// letting the team know…") or self-directed asks ("let me know…"), so those
/// common emails keep the unchanged prompt and can't regress.
final class RelayDetectionTests: XCTestCase {

    func testDetectsRelayRequests() {
        let relay = [
            "can you let her know i'll be late",
            "could you tell alex the report is ready",
            "can you let sarah know the deck is ready and i'll send numbers tomorrow",
            "would you ask him to call the client back",
            "please forward this to the finance team",
            "can you let the team know about the schedule change",
            "could you please remind them about the deadline",
        ]
        for text in relay {
            XCTAssertTrue(LLMRewriteService.isRelayRequest(text), "should be relay: \(text)")
        }
    }

    func testIgnoresNonRelay() {
        let notRelay = [
            "just letting the team know the budget is approved",          // broadcast, no request framing
            "hey alex following up on the proposal i'll send the deck",   // direct to recipient
            "can you let me know if you're free on friday",               // self-directed (me)
            "let me know what you think when you get a chance",           // self-directed
            "i'll let you know once it's ready",                          // addresses the reader
            "remind me to call him tomorrow",                            // self-directed (me)
            "the new pricing is live please flag any rough edges",        // no relay verb target
        ]
        for text in notRelay {
            XCTAssertFalse(LLMRewriteService.isRelayRequest(text), "should NOT be relay: \(text)")
        }
    }
}
