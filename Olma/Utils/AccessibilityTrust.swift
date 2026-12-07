import AppKit
import ApplicationServices

/// Live accessibility-trust detection that works around the macOS 26 (Tahoe)
/// per-process cache in `AXIsProcessTrusted()`.
///
/// On Tahoe, `AXIsProcessTrusted()` caches its result for the lifetime of the
/// process: a process that launches *without* Accessibility trust keeps seeing
/// `false` even after the user enables the app in System Settings → Privacy &
/// Security → Accessibility, until the app is relaunched. Re-polling that
/// boolean (the previous banner fix) can therefore never observe a mid-session
/// grant, which left the "Auto-paste is off" banner stuck and the paste gate in
/// `ClipboardUtil` blocked even though the OS would now allow it.
///
/// To read the *live* TCC state we issue a real Accessibility query against a
/// known-compliant app (Finder). When trust is missing the AX subsystem returns
/// `.apiDisabled`; once granted, the same query succeeds — without a relaunch.
enum AccessibilityTrust {

    /// `true` if this process started without Accessibility trust. Captured once
    /// (the cached boolean is reliable at process start, before any grant can
    /// happen). Used to decide whether a freshly-detected grant might still need
    /// a relaunch before synthetic event posting works.
    static let launchedUntrusted: Bool = !AXIsProcessTrusted()

    /// Live trust check that bypasses the per-process `AXIsProcessTrusted()`
    /// cache. A cached `true` is always reliable (the cache only sticks at
    /// `false`), so we trust it and skip the probe; otherwise we read live TCC
    /// state via a Finder AX query.
    static func isTrusted() -> Bool {
        if AXIsProcessTrusted() { return true }
        return probeViaFinder() ?? AXIsProcessTrusted()
    }

    /// Maps an `AXError` from a probe query into a trust verdict. Pure so it can
    /// be unit-tested. `nil` means "inconclusive — fall back to the cached
    /// boolean".
    static func verdict(for error: AXError) -> Bool? {
        switch error {
        case .success, .noValue, .attributeUnsupported:
            return true   // we could read the attribute → we're trusted
        case .apiDisabled:
            return false  // AX API disabled for this process → not trusted
        default:
            return nil    // .cannotComplete etc. → inconclusive
        }
    }

    /// Issues a live AX query against Finder (always Accessibility-compliant).
    /// Returns `nil` when Finder is unavailable so the caller can fall back.
    private static func probeViaFinder() -> Bool? {
        guard let finder = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.finder")
            .first(where: { !$0.isTerminated }) else {
            return nil
        }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &value)
        return verdict(for: err)
    }

    // MARK: - Banner state

    /// What the accessibility permission banner should reflect.
    enum BannerState: Equatable {
        case missing       // not trusted → prompt to allow
        case needsRestart  // granted this session; relaunch to be sure posting works
        case ok            // trusted and nothing to surface
    }

    /// Pure mapping from the live trust state + launch state to a banner state.
    static func bannerState(liveTrusted: Bool, launchedUntrusted: Bool) -> BannerState {
        if !liveTrusted { return .missing }
        return launchedUntrusted ? .needsRestart : .ok
    }

    // MARK: - First-run prompt

    /// Shows the native Accessibility grant prompt when not already trusted, which
    /// ALSO registers Olma in the Accessibility list — the OS only adds an app once
    /// it has requested trust, so a deep link alone can leave a fresh install absent
    /// from the list entirely. Returns the current trust state. No prompt fires when
    /// already trusted (the system suppresses it), so this is safe to call eagerly.
    @discardableResult
    static func promptForTrust() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Stale-grant recovery

    /// Clears any existing Accessibility TCC entry for Olma and immediately
    /// re-requests it. Recovers the common "ticked in System Settings but paste
    /// still blocked" case, where the stored grant is bound to an older app
    /// signature (after a rename or signing-identity change) so `AXIsProcessTrusted()`
    /// returns false despite the checkbox. `tccutil reset` removes the stale
    /// entry; the follow-up prompt re-registers Olma against its current
    /// signature so a fresh grant actually takes effect.
    static func resetAndReprompt() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.othershapes.olma"
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", bundleID]
        try? reset.run()
        reset.waitUntilExit()

        // Re-request: registers Olma fresh in the Accessibility list (unchecked)
        // against the current signature and shows the system grant prompt.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Relaunch

    /// Quits and relaunches Olma. A fresh process re-reads TCC cleanly, which is
    /// the only fully reliable way to clear the Tahoe per-process cache and
    /// guarantee synthetic event posting works after a grant.
    static func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait for this instance to exit before reopening so the single-instance
        // guard in AppDelegate doesn't terminate the new launch.
        task.arguments = ["-c", "sleep 0.5; /usr/bin/open \"\(bundlePath)\""]
        try? task.run()
        NSApp.terminate(nil)
    }
}
