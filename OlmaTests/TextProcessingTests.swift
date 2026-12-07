import XCTest
@testable import Olma

// MARK: - Helpers

@MainActor
private func makeMode(
    key: String = "dictation",
    provider: DictationModeProvider = .none,
    prompt: String = "",
    autocapitalize: Bool = true,
    type: String = "voice"
) -> DictationMode {
    DictationMode(
        key: key,
        name: "Test",
        description: nil,
        type: type,
        language: "en",
        voiceModelID: "local-parakeet",
        languageModelID: "",
        provider: provider,
        prompt: prompt,
        promptExamples: [],
        contextFromClipboard: false,
        contextFromSelection: false,
        contextFromActiveApplication: false,
        contextTemplate: "",
        activationApps: [],
        activationSites: [],
        autocapitalizeInsert: autocapitalize,
        literalPunctuation: false,
        diarize: false,
        playbackBehavior: "keepPlaying",
        realtimeOutput: false,
        translateToEnglish: false,
        script: "",
        scriptEnabled: false
    )
}

// MARK: - PostProcessingPipeline registration + ordering

@MainActor
final class PipelineRegistrationTests: XCTestCase {
    func testStepsRunInPriorityAscending() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(SuffixStep(name: "c", priority: 10, suffix: "C"))
        pipeline.register(SuffixStep(name: "a", priority: -10, suffix: "A"))
        pipeline.register(SuffixStep(name: "b", priority: 0, suffix: "B"))
        let result = await pipeline.run("x", mode: makeMode())
        // Order matters: lower priority first → "x" + A + B + C
        XCTAssertEqual(result.text, "xABC")
        XCTAssertEqual(result.appliedSteps, ["a", "b", "c"])
    }

    func testEmptyPipelineReturnsInputUnchanged() async {
        let pipeline = PostProcessingPipeline()
        let result = await pipeline.run("hello", mode: makeMode())
        XCTAssertEqual(result.text, "hello")
        XCTAssertTrue(result.appliedSteps.isEmpty)
        XCTAssertTrue(result.failedSteps.isEmpty)
    }

    func testStepReturnsSameTextNotMarkedAsApplied() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(IdentityStep(name: "identity"))
        let result = await pipeline.run("hello", mode: makeMode())
        XCTAssertFalse(result.appliedSteps.contains("identity"),
                       "appliedSteps lists only steps that actually mutated text")
    }

    func testThrowingStepIsRecordedInFailedSteps() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(ThrowingStep(name: "boom"))
        let result = await pipeline.run("hi", mode: makeMode())
        XCTAssertEqual(result.failedSteps, ["boom"])
        XCTAssertEqual(result.text, "hi", "Failed step must not corrupt the running text")
    }

    func testLaterStepsRunAfterEarlierStepFails() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(ThrowingStep(name: "boom"))
        pipeline.register(SuffixStep(name: "suffix", priority: 1, suffix: "!"))
        let result = await pipeline.run("hi", mode: makeMode())
        XCTAssertEqual(result.text, "hi!", "A failing step must not stop the pipeline")
        XCTAssertEqual(result.failedSteps, ["boom"])
        XCTAssertEqual(result.appliedSteps, ["suffix"])
    }

    func testStepTimingsHaveAnEntryForEverySuccessfulStep() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(SuffixStep(name: "a", priority: 0, suffix: "x"))
        pipeline.register(SuffixStep(name: "b", priority: 1, suffix: "y"))
        let result = await pipeline.run("", mode: makeMode())
        XCTAssertNotNil(result.stepTimings["a"])
        XCTAssertNotNil(result.stepTimings["b"])
        XCTAssertGreaterThanOrEqual(result.stepTimings["a"] ?? -1, 0)
    }

    func testFailedStepHasNoTimingEntry() async {
        let pipeline = PostProcessingPipeline()
        pipeline.register(ThrowingStep(name: "boom"))
        let result = await pipeline.run("", mode: makeMode())
        XCTAssertNil(result.stepTimings["boom"], "Throwing step is not timed")
    }
}

// MARK: - VocabularyCleanupStep

@MainActor
final class VocabularyCleanupStepTests: XCTestCase {
    func testEmptyVocabReturnsInputUnchanged() async {
        let prev = AppPreferences.shared.vocabulary
        defer { AppPreferences.shared.vocabulary = prev }
        AppPreferences.shared.vocabulary = []
        let step = VocabularyCleanupStep(preferences: AppPreferences.shared)
        let out = await step.apply("hello world", mode: makeMode())
        XCTAssertEqual(out, "hello world")
    }

    func testWhitespaceOnlyTermsFilteredOut() async {
        let prev = AppPreferences.shared.vocabulary
        defer { AppPreferences.shared.vocabulary = prev }
        AppPreferences.shared.vocabulary = ["   ", "\t\n"]
        let step = VocabularyCleanupStep(preferences: AppPreferences.shared)
        let out = await step.apply("ok", mode: makeMode())
        XCTAssertEqual(out, "ok")
    }

    func testCaseInsensitiveMatchSnapsToTermCasing() async {
        let prev = AppPreferences.shared.vocabulary
        defer { AppPreferences.shared.vocabulary = prev }
        AppPreferences.shared.vocabulary = ["Olma"]
        let step = VocabularyCleanupStep(preferences: AppPreferences.shared)
        let out = await step.apply("olma is great. OLMA rocks.", mode: makeMode())
        XCTAssertEqual(out, "Olma is great. Olma rocks.",
                       "Every case-insensitive occurrence snaps to the term's canonical casing")
    }

    func testMixedCaseTermNormalizesEveryVariant() async {
        let prev = AppPreferences.shared.vocabulary
        defer { AppPreferences.shared.vocabulary = prev }
        AppPreferences.shared.vocabulary = ["GitHub"]
        let step = VocabularyCleanupStep(preferences: AppPreferences.shared)
        let out = await step.apply("pushed to github, then Github, then GITHUB", mode: makeMode())
        XCTAssertEqual(out, "pushed to GitHub, then GitHub, then GitHub")
    }

    func testAlreadyCanonicalTextIsUnchanged() async {
        let prev = AppPreferences.shared.vocabulary
        defer { AppPreferences.shared.vocabulary = prev }
        AppPreferences.shared.vocabulary = ["GitHub"]
        let step = VocabularyCleanupStep(preferences: AppPreferences.shared)
        let out = await step.apply("GitHub is fine", mode: makeMode())
        XCTAssertEqual(out, "GitHub is fine",
                       "Text that already matches the canonical casing is left untouched")
    }

    func testNormalizedTextIsMarkedApplied() async {
        let prev = AppPreferences.shared.vocabulary
        defer { AppPreferences.shared.vocabulary = prev }
        AppPreferences.shared.vocabulary = ["Olma"]
        let pipeline = PostProcessingPipeline()
        pipeline.register(VocabularyCleanupStep(preferences: AppPreferences.shared))
        let result = await pipeline.run("olma rocks", mode: makeMode())
        XCTAssertEqual(result.text, "Olma rocks")
        XCTAssertTrue(result.appliedSteps.contains("vocabulary"),
                      "A step that changes the text must register in appliedSteps")
    }

    func testStepNameAndPriority() {
        let step = VocabularyCleanupStep(preferences: AppPreferences.shared)
        XCTAssertEqual(step.name, "vocabulary")
        XCTAssertEqual(step.priority, -5,
                       "Vocab must run before replacements (-4) so brand fixes are visible to user-defined substitutions")
    }
}

// MARK: - ReplacementsStep

@MainActor
final class ReplacementsStepTests: XCTestCase {
    func testEmptyMapReturnsInputUnchanged() async {
        let prev = AppPreferences.shared.replacements
        defer { AppPreferences.shared.replacements = prev }
        AppPreferences.shared.replacements = [:]
        let step = ReplacementsStep(preferences: AppPreferences.shared)
        let out = await step.apply("hello world", mode: makeMode())
        XCTAssertEqual(out, "hello world")
    }

    func testSingleReplacementApplies() async {
        let prev = AppPreferences.shared.replacements
        defer { AppPreferences.shared.replacements = prev }
        AppPreferences.shared.replacements = ["btw": "by the way"]
        let step = ReplacementsStep(preferences: AppPreferences.shared)
        let out = await step.apply("yeah btw", mode: makeMode())
        XCTAssertEqual(out, "yeah by the way")
    }

    func testReplacementIsCaseInsensitive() async {
        let prev = AppPreferences.shared.replacements
        defer { AppPreferences.shared.replacements = prev }
        AppPreferences.shared.replacements = ["btw": "by the way"]
        let step = ReplacementsStep(preferences: AppPreferences.shared)
        let out = await step.apply("yeah BTW", mode: makeMode())
        XCTAssertEqual(out, "yeah by the way")
    }

    func testStepNameAndPriority() {
        let step = ReplacementsStep(preferences: AppPreferences.shared)
        XCTAssertEqual(step.name, "replacements")
        XCTAssertEqual(step.priority, -4)
    }

    // MARK: - Deterministic ordering (#42)

    /// Overlapping/chained rules must produce the same output regardless of the
    /// per-process dictionary hash seed — they're applied in find-key sorted order
    /// (the order Settings displays them), so "teh" runs before "the".
    func testOverlappingRulesAreDeterministicAndAlphabetical() {
        let replacements = ["teh": "the", "the": "THE"]
        let first = ReplacementsStep.applyReplacements(to: "teh cat", replacements: replacements)
        let second = ReplacementsStep.applyReplacements(to: "teh cat", replacements: replacements)
        // Stable across calls (would vary run-to-run with raw dictionary order).
        XCTAssertEqual(first, second)
        // "teh" sorts before "the": "teh cat" -> "the cat" -> "THE cat".
        XCTAssertEqual(first, "THE cat")
    }

    func testNonOverlappingRulesApplyIndependently() {
        let replacements = ["btw": "by the way", "imo": "in my opinion"]
        let out = ReplacementsStep.applyReplacements(to: "btw imo", replacements: replacements)
        XCTAssertEqual(out, "by the way in my opinion")
    }
}

// MARK: - AutocapitalizeStep

@MainActor
final class AutocapitalizeStepTests: XCTestCase {
    func testCapitalizesFirstChar() async {
        let step = AutocapitalizeStep()
        let out = await step.apply("hello world", mode: makeMode(autocapitalize: true))
        XCTAssertEqual(out, "Hello world")
    }

    func testNoOpForEmptyString() async {
        let step = AutocapitalizeStep()
        let out = await step.apply("", mode: makeMode(autocapitalize: true))
        XCTAssertEqual(out, "")
    }

    func testNoOpWhenModeDisablesAutocapitalize() async {
        let step = AutocapitalizeStep()
        let out = await step.apply("hello", mode: makeMode(autocapitalize: false))
        XCTAssertEqual(out, "hello")
    }

    func testAlreadyCapitalizedIsIdempotent() async {
        let step = AutocapitalizeStep()
        let out = await step.apply("Hello", mode: makeMode(autocapitalize: true))
        XCTAssertEqual(out, "Hello")
    }

    func testSingleCharCapitalizes() async {
        let step = AutocapitalizeStep()
        let out = await step.apply("a", mode: makeMode(autocapitalize: true))
        XCTAssertEqual(out, "A")
    }

    func testLeadingPunctuationNotAlteredButStillProcessed() async {
        let step = AutocapitalizeStep()
        // First char is "(" which has no uppercase form — should stay.
        let out = await step.apply("(hi)", mode: makeMode(autocapitalize: true))
        XCTAssertEqual(out, "(hi)")
    }
}

// MARK: - LLMRewriteStep skip conditions

@MainActor
final class LLMRewriteStepSkipTests: XCTestCase {
    func testSkipsWhenProviderIsNone() async throws {
        let step = LLMRewriteStep(rewriter: LLMRewriteService.shared)
        let out = try await step.apply("hi", mode: makeMode(provider: .none, prompt: "do something"))
        XCTAssertEqual(out, "hi", "Provider=.none must short-circuit; no network call")
    }

    func testSkipsWhenPromptIsEmpty() async throws {
        let step = LLMRewriteStep(rewriter: LLMRewriteService.shared)
        let out = try await step.apply("hi", mode: makeMode(provider: .onDevice, prompt: ""))
        XCTAssertEqual(out, "hi", "Empty prompt must short-circuit even if provider is set")
    }

    func testSkipsWhenPromptIsWhitespace() async throws {
        let step = LLMRewriteStep(rewriter: LLMRewriteService.shared)
        let out = try await step.apply("hi", mode: makeMode(provider: .onDevice, prompt: "   \n\t"))
        XCTAssertEqual(out, "hi")
    }

    func testStepNameAndPriority() {
        let step = LLMRewriteStep(rewriter: LLMRewriteService.shared)
        XCTAssertEqual(step.name, "llm")
        XCTAssertEqual(step.priority, -1,
                       "LLM runs after vocab+replacements (-5,-4) but before autocapitalize (0)")
    }
}

// MARK: - LLMRewriteService no-key fallback

@MainActor
final class LLMRewriteServiceNoKeyTests: XCTestCase {
    func testRewriteReturnsInputForProviderNone() async throws {
        let mode = makeMode(provider: .none, prompt: "rewrite this")
        let out = try await LLMRewriteService.shared.rewrite(text: "hello", mode: mode)
        XCTAssertEqual(out, "hello")
    }
}

// MARK: - TextUtil

@MainActor
final class TextUtilPrepareInsertionTests: XCTestCase {
    func testAppendsSpaceWhenEndsWithPeriod() {
        XCTAssertEqual(TextUtil.prepareForInsertion("Hi there."), "Hi there. ")
    }

    func testNoSpaceWhenLastCharIsLetter() {
        XCTAssertEqual(TextUtil.prepareForInsertion("Hi there"), "Hi there")
    }
}

final class TextUtilWordCountTests: XCTestCase {
    func testSimpleSentence() {
        XCTAssertEqual(TextUtil.wordCount("hello world how are you"), 5)
    }

    func testEmptyString() {
        XCTAssertEqual(TextUtil.wordCount(""), 0)
    }

    func testMultipleSpaces() {
        XCTAssertEqual(TextUtil.wordCount("hello   world"), 2)
    }

    func testNewlines() {
        XCTAssertEqual(TextUtil.wordCount("hello\nworld\nhi"), 3)
    }

    func testLeadingTrailingWhitespace() {
        XCTAssertEqual(TextUtil.wordCount("   hello world   "), 2)
    }

    func testTabsTreatedAsWhitespace() {
        XCTAssertEqual(TextUtil.wordCount("a\tb\tc"), 3)
    }

    func testSingleWord() {
        XCTAssertEqual(TextUtil.wordCount("hello"), 1)
    }
}

final class TextUtilLineBreaksTests: XCTestCase {
    func testCollapsesSingleNewlineToSpace() {
        XCTAssertEqual(TextUtil.normalizeTranscriptLineBreaks("hello\nworld"), "hello world")
    }

    func testPreservesParagraphBreak() {
        XCTAssertEqual(TextUtil.normalizeTranscriptLineBreaks("hello\n\nworld"), "hello\n\nworld")
    }

    func testCRLFNormalizesToSpace() {
        XCTAssertEqual(TextUtil.normalizeTranscriptLineBreaks("hello\r\nworld"), "hello world")
    }

    func testMultipleSpacesCollapse() {
        XCTAssertEqual(TextUtil.normalizeTranscriptLineBreaks("hello    world"), "hello world")
    }

    func testTabsCollapse() {
        // Single \t between words → single space (regex \s{2,} only catches 2+).
        // The pipeline uses [ \t]{2,} so single tab survives — locking down current behaviour.
        let out = TextUtil.normalizeTranscriptLineBreaks("hello\t\tworld")
        XCTAssertEqual(out, "hello world")
    }

    func testTrimsLeadingTrailingWhitespace() {
        XCTAssertEqual(TextUtil.normalizeTranscriptLineBreaks("\n  hello\n"), "hello")
    }
}

final class TextUtilTranscriptTitleTests: XCTestCase {
    func testEmptyReturnsUntitled() {
        XCTAssertEqual(TextUtil.transcriptTitle(""), "Untitled recording")
    }

    func testWhitespaceOnlyReturnsUntitled() {
        XCTAssertEqual(TextUtil.transcriptTitle("   \n  "), "Untitled recording")
    }

    func testShortTextReturnedAsIs() {
        XCTAssertEqual(TextUtil.transcriptTitle("Hello world"), "Hello world")
    }

    func testTruncatesAtWordBoundaryWhenOverMax() {
        let long = String(repeating: "abcdefgh ", count: 20)
        let title = TextUtil.transcriptTitle(long, maxLength: 20)
        XCTAssertTrue(title.hasSuffix("..."))
        XCTAssertLessThanOrEqual(title.count, 23,
                                 "Title must be ≤ maxLength + length of '...'")
    }
}

final class TextUtilDurationFormattingTests: XCTestCase {
    func testFormatDurationZero() {
        // DateComponentsFormatter with .dropLeading may return "" for 0. The
        // fallback yields "0s".
        let result = TextUtil.formatDuration(0)
        XCTAssertFalse(result.isEmpty)
    }

    func testFormatDurationSeconds() {
        XCTAssertTrue(TextUtil.formatDuration(30).contains("30"))
    }

    func testFormatDurationMinutes() {
        let result = TextUtil.formatDuration(65)
        XCTAssertTrue(result.contains("1") && result.contains("5"))
    }

    func testFormatSidebarDurationZeroUnder1m() {
        XCTAssertEqual(TextUtil.formatSidebarDuration(0), "<1m")
    }

    func testFormatSidebarDurationSubMinute() {
        XCTAssertEqual(TextUtil.formatSidebarDuration(59), "<1m")
    }

    func testFormatSidebarDurationOverMinute() {
        XCTAssertEqual(TextUtil.formatSidebarDuration(60), "1m")
        XCTAssertEqual(TextUtil.formatSidebarDuration(120), "2m")   // was wrongly "1m"
        XCTAssertEqual(TextUtil.formatSidebarDuration(88), "1m")    // docstring example
        XCTAssertEqual(TextUtil.formatSidebarDuration(45 * 60), "45m")
    }

    func testFormatSidebarDurationHours() {
        XCTAssertEqual(TextUtil.formatSidebarDuration(92 * 60), "2h")  // docstring example
        XCTAssertEqual(TextUtil.formatSidebarDuration(3600), "1h")
    }

    func testFormatSidebarDurationRoundsUpToHourInsteadOf60m() {
        // 59.5 min must not render as "60m"; it rolls up to "1h".
        XCTAssertEqual(TextUtil.formatSidebarDuration(59.5 * 60), "1h")
    }

    func testFormatSidebarDurationNonFinite() {
        XCTAssertEqual(TextUtil.formatSidebarDuration(.infinity), "<1m")
        XCTAssertEqual(TextUtil.formatSidebarDuration(.nan), "<1m")
    }

    func testFormatSidebarDurationNegative() {
        XCTAssertEqual(TextUtil.formatSidebarDuration(-10), "<1m")
    }
}

// MARK: - CJK detection (drives Asian autocorrect)

final class FluidAudioCJKDetectionTests: XCTestCase {
    func testDetectsChinese() {
        XCTAssertTrue(FluidAudioEngine.containsCJK("你好世界"))
    }

    func testDetectsJapaneseKana() {
        XCTAssertTrue(FluidAudioEngine.containsCJK("こんにちは"))
    }

    func testDetectsKorean() {
        XCTAssertTrue(FluidAudioEngine.containsCJK("안녕하세요"))
    }

    func testDetectsCJKInMixedText() {
        XCTAssertTrue(FluidAudioEngine.containsCJK("Hello 世界"))
    }

    func testLatinTextHasNoCJK() {
        XCTAssertFalse(FluidAudioEngine.containsCJK("Hello, world."))
    }

    func testFrenchAccentsAreNotCJK() {
        XCTAssertFalse(FluidAudioEngine.containsCJK("Ça va très bien, à bientôt."))
    }

    func testEmptyStringHasNoCJK() {
        XCTAssertFalse(FluidAudioEngine.containsCJK(""))
    }

    // The autocorrect cleanup must fire only when the transcript contains CJK
    // *and* the user toggle is on — never for Latin text, whatever the toggle.
    func testNormalizeAppliesAutocorrectForCJKWhenEnabled() {
        let input = "你好,世界"
        let out = FluidAudioEngine.normalizeTranscript(input, useAsianAutocorrect: true)
        XCTAssertFalse(out.isEmpty)
        // AutocorrectWrapper spaces CJK against adjacent punctuation/Latin, so the
        // formatted output differs from the raw input for this string.
        XCTAssertEqual(out, AutocorrectWrapper.format(input))
    }

    func testNormalizeSkipsAutocorrectForCJKWhenDisabled() {
        let input = "你好,世界"
        let out = FluidAudioEngine.normalizeTranscript(input, useAsianAutocorrect: false)
        XCTAssertEqual(out, input)
    }

    func testNormalizeLeavesLatinUntouchedEvenWhenEnabled() {
        let input = "Hello, world."
        let out = FluidAudioEngine.normalizeTranscript(input, useAsianAutocorrect: true)
        XCTAssertEqual(out, input)
    }
}

// MARK: - AutocorrectWrapper

final class AutocorrectWrapperTests: XCTestCase {
    func testFormatEmptyStringReturnsEmpty() {
        XCTAssertEqual(AutocorrectWrapper.format(""), "")
    }

    func testFormatLatinTextRoundTrips() {
        let input = "Hello, world."
        let out = AutocorrectWrapper.format(input)
        // The library should leave plain Latin untouched, or at worst space-normalise it.
        XCTAssertFalse(out.isEmpty)
    }

    func testFormatHandlesCJKWithoutCrash() {
        let out = AutocorrectWrapper.format("你好世界")
        XCTAssertFalse(out.isEmpty,
                       "CJK input must not return empty (library should at least pass through)")
    }

    func testFormatHandlesMixedScripts() {
        let out = AutocorrectWrapper.format("Hello 你好")
        XCTAssertFalse(out.isEmpty)
    }

    func testIsAvailableReturnsTrueWhenLibraryLinked() {
        XCTAssertTrue(AutocorrectWrapper.isAvailable(),
                      "If the autocorrect_format symbol can't be called, the bridging header is broken")
    }
}

// MARK: - ClipboardUtil notification + InsertResult

final class ClipboardUtilNotificationTests: XCTestCase {
    func testPasteSkippedNotificationNameIsStable() {
        XCTAssertEqual(
            ClipboardUtil.pasteSkippedDueToAccessibility.rawValue,
            "ClipboardUtil.pasteSkippedDueToAccessibility"
        )
    }
}

final class InsertResultEquatableTests: XCTestCase {
    func testPastedEqualsPasted() {
        XCTAssertEqual(ClipboardUtil.InsertResult.pasted, .pasted)
    }

    func testCopiedOnlyEqualsSameReason() {
        XCTAssertEqual(
            ClipboardUtil.InsertResult.copiedOnly(reason: .accessibilityNotTrusted),
            .copiedOnly(reason: .accessibilityNotTrusted)
        )
    }

    func testFailedEqualsFailed() {
        XCTAssertEqual(ClipboardUtil.InsertResult.failed, .failed)
    }

    func testDifferentCasesDoNotMatch() {
        XCTAssertNotEqual(ClipboardUtil.InsertResult.pasted, .failed)
        XCTAssertNotEqual(ClipboardUtil.InsertResult.pasted,
                          .copiedOnly(reason: .accessibilityNotTrusted))
    }
}

// MARK: - Test fixtures (helper steps)

@MainActor
private struct SuffixStep: PostProcessingStep {
    let name: String
    let priority: Int
    let suffix: String
    func apply(_ text: String, mode: DictationMode) async throws -> String {
        text + suffix
    }
}

@MainActor
private struct IdentityStep: PostProcessingStep {
    let name: String
    let priority = 0
    func apply(_ text: String, mode: DictationMode) async throws -> String { text }
}

@MainActor
private struct ThrowingStep: PostProcessingStep {
    let name: String
    let priority = 0
    func apply(_ text: String, mode: DictationMode) async throws -> String {
        throw NSError(domain: "test", code: 1)
    }
}
