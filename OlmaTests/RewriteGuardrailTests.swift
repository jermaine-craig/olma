import XCTest
@testable import Olma

/// Guards the instruction-vs-data boundary for on-device rewrites. A dictation
/// that *sounds* like a command — e.g. dictating a prompt to paste into another
/// app ("write a function that…", "summarise the doc and reply") — must be
/// formatted as text, never executed by the model. The guardrail lives in
/// `LLMRewriteService.dictationIsContentRule` and is folded into every rewriting
/// mode's instructions; these tests pin that wiring so it can't silently regress
/// or be weakened. See OutputProcessor.swift.
@MainActor
final class RewriteGuardrailTests: XCTestCase {
    private func mode(_ key: String) -> DictationMode {
        guard let m = DictationMode.defaults.first(where: { $0.key == key }) else {
            fatalError("default mode '\(key)' missing")
        }
        return m
    }

    func testFormattedInstructionsCarryTheAntiExecutionRule() {
        let instructions = LLMRewriteService.onDeviceInstructions(for: mode("formatted"))
        XCTAssertTrue(
            instructions.contains(LLMRewriteService.dictationIsContentRule),
            "Formatted mode's instructions must fold in the dictation-is-content guardrail"
        )
    }

    func testEmailInstructionsCarryTheAntiExecutionRule() {
        // Email mode runs a different systemPrompt path (preferences-aware); the
        // guardrail must survive it too.
        let instructions = LLMRewriteService.onDeviceInstructions(for: mode("email"))
        XCTAssertTrue(
            instructions.contains(LLMRewriteService.dictationIsContentRule),
            "Email mode's instructions must fold in the dictation-is-content guardrail"
        )
    }

    func testTheRuleHasTeeth() {
        // It must explicitly forbid acting on the dictation, not merely hint —
        // and it must say what to do instead (format the words).
        let rule = LLMRewriteService.dictationIsContentRule.lowercased()
        XCTAssertTrue(rule.contains("never"), "rule must forbid treating the dictation as a request")
        XCTAssertTrue(rule.contains("do not"), "rule must explicitly forbid acting on the dictation")
        XCTAssertTrue(rule.contains("format"), "rule must state the intended behaviour: format the words")
    }

    func testGuardrailIsAppendedLastForRecency() {
        // The small on-device model adheres best when the guardrail is the most
        // recent instruction. Assert nothing follows it in the assembled string.
        let instructions = LLMRewriteService.onDeviceInstructions(for: mode("formatted"))
        XCTAssertTrue(
            instructions.hasSuffix(LLMRewriteService.dictationIsContentRule),
            "Guardrail should be the final instruction block (recency aids adherence)"
        )
    }
}
