import XCTest
@testable import Olma

/// Deterministic combination matrix for the post-processing pipeline: every
/// output-affecting dimension (mode autocapitalisation, vocabulary, find/replace,
/// input shape) and their interactions, asserted to the exact character.
///
/// Runs the REAL pipeline (`VocabularyCleanup → Replacements → LLMRewrite →
/// Autocapitalize`) built the same way `OutputProcessor` builds it, but driven
/// with an explicit `DictationMode` so any mode variant (e.g. autocapitalise off)
/// is testable without touching `ModeStore`/disk. Non-rewriting modes
/// (`provider == .none`) make the LLM step a no-op, so this stays deterministic
/// and CI-safe. Rewriting-mode *quality* is evaluated separately in
/// `RewriteEvalTests` (non-deterministic, on-device).
///
/// Add a combination → add a `Case`. Run: `Scripts/qa/run-qa.sh OlmaQAMatrixTests`.
@MainActor
final class OlmaQAMatrixTests: XCTestCase {

    private var snapshot: PreferencesSnapshot!

    override func setUp() async throws {
        try await super.setUp()
        snapshot = PreferencesSnapshot()
    }

    override func tearDown() async throws {
        snapshot.restore()
        try await super.tearDown()
    }

    // MARK: - Harness

    /// A plain dictation mode (no rewrite) with the autocapitalise toggle set.
    private func dictation(autocap: Bool) -> DictationMode {
        var mode = DictationMode.defaults[0] // "dictation", provider .none
        mode.autocapitalizeInsert = autocap
        mode.key = "qa-dictation-autocap-\(autocap)"
        return mode
    }

    private func run(
        mode: DictationMode,
        vocabulary: [String],
        replacements: [String: String],
        input: String
    ) async -> String {
        let prefs = AppPreferences.shared
        prefs.vocabulary = vocabulary
        prefs.replacements = replacements
        let pipeline = PostProcessingPipeline()
        pipeline.register(VocabularyCleanupStep(preferences: prefs))
        pipeline.register(ReplacementsStep(preferences: prefs))
        pipeline.register(LLMRewriteStep(rewriter: .shared))
        pipeline.register(AutocapitalizeStep())
        return await pipeline.run(input, mode: mode).text
    }

    // MARK: - Matrix

    private struct Case {
        let name: String
        var autocap = true
        var vocabulary: [String] = []
        var replacements: [String: String] = [:]
        let input: String
        let expect: String
    }

    private static let cases: [Case] = [
        // --- Autocapitalise ON (the default), no other effects ---
        Case(name: "autocap: lowercased first word", input: "hello world", expect: "Hello world"),
        Case(name: "autocap: already capitalised is untouched", input: "Olma works", expect: "Olma works"),
        Case(name: "autocap: empty stays empty", input: "", expect: ""),
        Case(name: "autocap: leading number is unaffected", input: "123 go", expect: "123 go"),
        Case(name: "autocap: unicode first letter", input: "über cool", expect: "Über cool"),
        Case(name: "autocap: accented first letter", input: "café date", expect: "Café date"),
        Case(name: "autocap: emoji first char untouched", input: "🎉 party time", expect: "🎉 party time"),
        Case(name: "autocap: only first char of a multi-line note", input: "line one\nline two", expect: "Line one\nline two"),

        // --- Autocapitalise OFF (custom mode) ---
        Case(name: "autocap off: first word left lowercase", autocap: false, input: "hello world", expect: "hello world"),
        Case(name: "autocap off: multi-line untouched", autocap: false, input: "line one\nline two", expect: "line one\nline two"),

        // --- Find/replace ---
        Case(name: "replace: single pair then capitalise", replacements: ["olama": "Olma"], input: "i love olama", expect: "I love Olma"),
        Case(name: "replace: fixes a mis-transcription mid-sentence", replacements: ["teh": "the"], input: "teh cat sat down", expect: "The cat sat down"),
        Case(name: "replace: applies to every occurrence", replacements: ["teh": "the"], input: "teh cat and teh dog", expect: "The cat and the dog"),
        Case(name: "replace: case-insensitive across casings", replacements: ["olama": "Olma"], input: "I love OLAMA and olama", expect: "I love Olma and Olma"),
        Case(name: "replace: non-overlapping multiple pairs", replacements: ["pls": "please", "l8r": "later"], input: "pls meet l8r", expect: "Please meet later"),
        Case(name: "replace: no match leaves text intact", replacements: ["xyz": "abc"], input: "nothing to replace", expect: "Nothing to replace"),

        // --- Vocabulary (canonical casing) ---
        Case(name: "vocab: normalises a known term's casing", vocabulary: ["GitHub"], input: "i pushed to github today", expect: "I pushed to GitHub today"),
        Case(name: "vocab: multiple terms", vocabulary: ["GitHub", "API"], input: "the api lives on github", expect: "The API lives on GitHub"),
        Case(name: "vocab: no match leaves text intact", vocabulary: ["Kubernetes"], input: "hello there", expect: "Hello there"),

        // --- Combinations: vocab + replace + autocap ---
        Case(name: "combo: vocab then replace then capitalise",
             vocabulary: ["Olma"], replacements: ["wanna": "want to"],
             input: "i wanna use olma", expect: "I want to use Olma"),
        Case(name: "combo: same combination with autocap OFF",
             autocap: false, vocabulary: ["Olma"], replacements: ["wanna": "want to"],
             input: "i wanna use olma", expect: "i want to use Olma"),
        Case(name: "combo: vocab + replace, no autocap change (already capital)",
             vocabulary: ["Kwanda"], replacements: ["quanda": "Kwanda"],
             input: "Kwanda and quanda", expect: "Kwanda and Kwanda"),

        // --- Longer dictation note (no rewrite) stays verbatim bar first capital ---
        Case(name: "long note: only the first letter changes",
             input: "so today i spoke to the team and we agreed the plan is solid but the timeline is tight and we should start the api work first then move on to the UI and finally the launch checklist",
             expect: "So today i spoke to the team and we agreed the plan is solid but the timeline is tight and we should start the api work first then move on to the UI and finally the launch checklist"),
    ]

    func testCombinationMatrixProducesExactOutput() async throws {
        for c in Self.cases {
            let output = await run(
                mode: dictation(autocap: c.autocap),
                vocabulary: c.vocabulary,
                replacements: c.replacements,
                input: c.input
            )
            XCTContext.runActivity(named: c.name) { _ in
                XCTAssertEqual(output, c.expect, "[\(c.name)] unexpected pipeline output")
            }
        }
    }
}
