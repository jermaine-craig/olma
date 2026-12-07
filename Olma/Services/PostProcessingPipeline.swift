import Foundation
import NaturalLanguage

@MainActor
protocol PostProcessingStep {
    var name: String { get }
    var priority: Int { get }
    func apply(_ text: String, mode: DictationMode) async throws -> String
}

struct PostProcessingResult {
    let text: String
    let appliedSteps: [String]
    /// Step names that threw an error and were skipped. Used by the UI to
    /// surface "Rewrite skipped" when the LLM step fails — previously the
    /// failure was logged-and-swallowed, so users couldn't tell whether
    /// they got the rewritten text or the raw transcript.
    let failedSteps: [String]
    let stepTimings: [String: TimeInterval]
}

/// Priority-ordered pipeline of post-processing steps. Lower priorities run
/// first. A step that throws is logged and skipped; later steps still run.
/// `appliedSteps` reports which steps actually changed the text — surface this
/// in the UI when we want to tell users what happened.
@MainActor
final class PostProcessingPipeline {
    private(set) var steps: [PostProcessingStep] = []

    func register(_ step: PostProcessingStep) {
        steps.append(step)
        steps.sort { $0.priority < $1.priority }
    }

    func run(_ text: String, mode: DictationMode) async -> PostProcessingResult {
        var current = text
        var applied: [String] = []
        var failed: [String] = []
        var timings: [String: TimeInterval] = [:]
        for step in steps {
            let start = Date()
            let next: String
            do {
                next = try await step.apply(current, mode: mode)
            } catch {
                SecureLogger.error(
                    "Post-processing step failed",
                    metadata: ["step": step.name, "error": error.localizedDescription]
                )
                failed.append(step.name)
                continue
            }
            timings[step.name] = Date().timeIntervalSince(start)
            if next != current {
                applied.append(step.name)
                current = next
            }
        }
        return PostProcessingResult(text: current, appliedSteps: applied, failedSteps: failed, stepTimings: timings)
    }
}

@MainActor
struct VocabularyCleanupStep: PostProcessingStep {
    let name = "vocabulary"
    let priority = -5
    private let preferences: AppPreferences

    init(preferences: AppPreferences) { self.preferences = preferences }

    func apply(_ text: String, mode: DictationMode) async -> String {
        let terms = preferences.vocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return text }
        var result = text
        for term in terms {
            result = Self.normalizingCasing(of: term, in: result)
        }
        return result
    }

    /// Rewrites every case-insensitive occurrence of `term` to its canonical
    /// casing (e.g. "github" → "GitHub"), leaving already-correct matches
    /// untouched. Substring-based, matching the prior behaviour: a term like
    /// "cat" also fixes the "cat" inside "category". Indices are recomputed by
    /// offset each iteration because `replaceSubrange` invalidates String indices,
    /// and the offset strictly advances past each match so it always terminates.
    static func normalizingCasing(of term: String, in text: String) -> String {
        guard !term.isEmpty else { return text }
        var result = text
        var fromOffset = 0
        while let searchStart = result.index(result.startIndex, offsetBy: fromOffset, limitedBy: result.endIndex),
              searchStart < result.endIndex,
              let match = result.range(of: term, options: .caseInsensitive, range: searchStart..<result.endIndex) {
            let matchStartOffset = result.distance(from: result.startIndex, to: match.lowerBound)
            if result[match] != term {
                result.replaceSubrange(match, with: term)
            }
            fromOffset = matchStartOffset + term.count
        }
        return result
    }
}

@MainActor
struct ReplacementsStep: PostProcessingStep {
    let name = "replacements"
    let priority = -4
    private let preferences: AppPreferences

    init(preferences: AppPreferences) { self.preferences = preferences }

    func apply(_ text: String, mode: DictationMode) async -> String {
        Self.applyReplacements(to: text, replacements: preferences.replacements)
    }

    /// Applies the user's find/replace rules in a deterministic order — sorted by
    /// find-key the same way Settings displays them (Settings.formatReplacements) —
    /// so overlapping/chained rules produce identical output every launch. Swift
    /// Dictionary iteration order is randomised per process, which this fixes (#42).
    nonisolated static func applyReplacements(to text: String, replacements: [String: String]) -> String {
        replacements
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .reduce(text) { partial, pair in
                partial.replacingOccurrences(of: pair.key, with: pair.value, options: [.caseInsensitive])
            }
    }
}

/// Translates the transcript to English (on-device) when the user has the
/// "Translate to English" preference on. Runs before the rewrite step so any
/// rewriting mode formats the already-English text.
@MainActor
struct TranslateToEnglishStep: PostProcessingStep {
    let name = "translate"
    let priority = -2
    private let preferences: AppPreferences
    private let translator: LLMRewriteService

    init(preferences: AppPreferences, translator: LLMRewriteService) {
        self.preferences = preferences
        self.translator = translator
    }

    func apply(_ text: String, mode: DictationMode) async throws -> String {
        guard preferences.translateToEnglish else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        // Skip the model call when the text is already confidently English.
        if Self.isLikelyEnglish(trimmed) { return text }
        return try await translator.translateToEnglish(text: text)
    }

    /// True when the Natural Language recogniser is confident the text is
    /// already English, so we can skip the otherwise-wasted model call.
    static func isLikelyEnglish(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard recognizer.dominantLanguage == .english else { return false }
        return (recognizer.languageHypotheses(withMaximum: 1)[.english] ?? 0) >= 0.85
    }
}

@MainActor
struct LLMRewriteStep: PostProcessingStep {
    let name = "llm"
    let priority = -1
    private let rewriter: LLMRewriteService

    init(rewriter: LLMRewriteService) { self.rewriter = rewriter }

    func apply(_ text: String, mode: DictationMode) async throws -> String {
        guard mode.provider != .none,
              !mode.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }
        return try await rewriter.rewrite(text: text, mode: mode)
    }
}

@MainActor
struct AutocapitalizeStep: PostProcessingStep {
    let name = "autocapitalize"
    let priority = 0

    func apply(_ text: String, mode: DictationMode) async -> String {
        guard mode.autocapitalizeInsert, let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
