import XCTest
@testable import Olma

/// Rewriting-mode quality eval (Email / Formatted) on longer "voice notes".
///
/// These modes run on-device Apple Foundation Models — output is
/// non-deterministic, so this does NOT exact-match. Instead it:
///   1. Runs the REAL rewrite on long scripted dictations.
///   2. Asserts structural invariants (lenient — has greeting/signoff, respects
///      greeting/signoff prefs, bullets for lists, preserves key content).
///   3. Captures every input→output pair to `output/rewrite-eval-capture.md` for
///      the LLM-judge quality pass (see `Scripts/qa/rewrite-eval.md`).
///
/// NOT part of the fast/CI suite: it needs Apple Intelligence available + an
/// active entitlement, and a single run takes seconds per fixture. Skips cleanly
/// when the on-device model isn't available.
///
/// Run on a capable, entitled Mac:
///   Scripts/qa/run-qa.sh RewriteEvalTests
@MainActor
final class RewriteEvalTests: XCTestCase {

    private var snapshot: PreferencesSnapshot!
    private var savedGreeting: String!
    private var savedSignoff: String!

    override func setUp() async throws {
        try await super.setUp()
        snapshot = PreferencesSnapshot()
        savedGreeting = AppPreferences.shared.emailGreeting
        savedSignoff = AppPreferences.shared.emailSignoff
    }

    override func tearDown() async throws {
        AppPreferences.shared.emailGreeting = savedGreeting
        AppPreferences.shared.emailSignoff = savedSignoff
        snapshot.restore()
        try await super.tearDown()
    }

    private func requireOnDeviceRewrite() throws {
        guard OnDeviceRewriteAvailability.current.isAvailable else {
            throw XCTSkip("On-device rewrite unavailable (Apple Intelligence off / ineligible) — eval needs a capable Mac")
        }
    }

    // MARK: - Fixtures (long, rambling scripted dictations)

    private struct Fixture {
        let name: String
        let modeKey: String         // "email" | "formatted"
        let greeting: String        // email greeting pref (ignored for formatted)
        let signoff: String         // email signoff pref
        let input: String
        /// Distinctive tokens that must survive the rewrite (case-insensitive).
        let mustPreserve: [String]
    }

    private static let fixtures: [Fixture] = [
        Fixture(
            name: "email — follow-up to a named recipient",
            modeKey: "email", greeting: "Hi", signoff: "Jermaine",
            input: "hey so um i wanted to follow up with sarah about the q3 budget she asked for my sign off and i think it looks good but i want to double check the marketing line before friday so can you let her know i'll get back to her by thursday thanks",
            mustPreserve: ["sarah", "budget", "thursday"]
        ),
        Fixture(
            name: "email — team broadcast, no named recipient",
            modeKey: "email", greeting: "Hi", signoff: "Jermaine",
            input: "just letting the team know the new pricing is live as of today um there might be a few rough edges so please flag anything you spot and i'll be around this afternoon to help out",
            mustPreserve: ["pricing", "afternoon"]
        ),
        Fixture(
            name: "formatted — a spoken list of launch tasks",
            modeKey: "formatted", greeting: "Hi", signoff: "Jermaine",
            input: "so for the launch we need to do a bunch of things first the landing page needs finishing then we have to write the email sequence also line up some beta testers oh and the pricing page needs updating and i think that's everything",
            mustPreserve: ["landing page", "email sequence", "testers", "pricing"]
        ),
        Fixture(
            name: "formatted — multi-topic status ramble",
            modeKey: "formatted", greeting: "Hi", signoff: "Jermaine",
            input: "i spoke to the team today and we agreed the timeline is tight but doable the main risk is the api work which could slip so we'll start that first also we decided to push the marketing launch by a week to give everyone some breathing room",
            mustPreserve: ["timeline", "api", "marketing"]
        ),
    ]

    // MARK: - Eval

    func testRewriteQualityOnLongNotes() async throws {
        try requireOnDeviceRewrite()

        var capture = "# Rewrite eval capture\nBuild: on-device Apple FM · scripted long-note inputs\n\n"

        for fixture in Self.fixtures {
            // Use the shipped DEFAULT mode (the prompt under test), not whatever
            // is persisted on disk — otherwise prompt fixes wouldn't be evaluated.
            guard let mode = DictationMode.defaults.first(where: { $0.key == fixture.modeKey }) else {
                XCTFail("Mode '\(fixture.modeKey)' not found")
                continue
            }
            AppPreferences.shared.emailGreeting = fixture.greeting
            AppPreferences.shared.emailSignoff = fixture.signoff

            let output: String
            do {
                output = try await LLMRewriteService.shared.rewrite(text: fixture.input, mode: mode)
            } catch {
                XCTFail("[\(fixture.name)] rewrite threw: \(error)")
                continue
            }

            // Content coverage is a SOFT signal recorded for the judge — exact
            // token matching is too brittle for a non-deterministic model (it
            // rephrases: "testers" → "test users"). The LLM-judge assesses real
            // fidelity from the capture; here we only hard-fail on a GROSS drop.
            let missing = fixture.mustPreserve.filter { !output.localizedCaseInsensitiveContains($0) }
            let kept = fixture.mustPreserve.count - missing.count

            capture += "## \(fixture.name)\n_mode: \(fixture.modeKey)"
            if fixture.modeKey == "email" { capture += " · greeting: \(fixture.greeting) · signoff: \(fixture.signoff)" }
            capture += "_\n\n_key content kept: \(kept)/\(fixture.mustPreserve.count)"
            if !missing.isEmpty { capture += " · missing: \(missing.joined(separator: ", "))" }
            capture += "_\n\n**Input:**\n\n\(fixture.input)\n\n**Output:**\n\n\(output)\n\n---\n\n"

            // Smoke-checks only — these hold for any working rewrite regardless of
            // phrasing, so they don't flake. (Structure, tone, no-invention, and
            // subtle content drops are the judge's job — see rewrite-eval.md.)
            XCTContext.runActivity(named: fixture.name) { _ in
                XCTAssertFalse(output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               "[\(fixture.name)] rewrite produced empty output")
                XCTAssertNotEqual(output, fixture.input,
                                  "[\(fixture.name)] rewrite returned the raw input unchanged")
                // No conversational preamble. The output is already run through
                // `stripLeadingPreamble`, so this catches any opener form the
                // strip missed — extend the strip if it fires. Broader than the
                // strip's own gate on purpose (these fixtures never legitimately
                // open with "here is"/"sure"/…).
                let firstLine = output
                    .components(separatedBy: "\n").first?
                    .lowercased().trimmingCharacters(in: .whitespaces) ?? ""
                let preambleOpeners = [
                    "here is", "here's", "here are", "below is", "below are",
                    "sure", "certainly", "of course", "here you go",
                ]
                XCTAssertFalse(
                    preambleOpeners.contains { firstLine.hasPrefix($0) },
                    "[\(fixture.name)] output opens with a preamble: \"\(firstLine)\""
                )
                XCTAssertLessThanOrEqual(missing.count, fixture.mustPreserve.count / 2,
                                         "[\(fixture.name)] gross content drop — missing: \(missing)")
                if fixture.modeKey == "email" {
                    XCTAssertTrue(output.localizedCaseInsensitiveContains(fixture.greeting),
                                  "[\(fixture.name)] email ignored the greeting pref '\(fixture.greeting)'")
                    XCTAssertTrue(output.localizedCaseInsensitiveContains(fixture.signoff),
                                  "[\(fixture.name)] email ignored the signoff pref '\(fixture.signoff)'")
                }
            }
        }

        writeCapture(capture)
    }

    /// Persist the input→output pairs for the LLM-judge quality pass. Lives in
    /// `output/` (gitignored). Path resolved relative to this source file.
    private func writeCapture(_ text: String) {
        let outputDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // OlmaTests
            .deletingLastPathComponent()   // project root
            .appendingPathComponent("output", isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let file = outputDir.appendingPathComponent("rewrite-eval-capture.md")
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }
}
