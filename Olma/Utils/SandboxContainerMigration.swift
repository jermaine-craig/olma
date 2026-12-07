import Foundation

/// One-shot migration helper for the eventual P0.2 sandbox transition
/// (see `docs/release_hardening.md` and `Olma/Olma-Release.entitlements`).
///
/// **Current status: scaffolding only.** This is NOT wired into any code
/// path. Today's Debug + Release builds run unsandboxed, so legacy paths
/// under `~/Library/Application Support/com.othershapes.olma/` are still
/// authoritative.
///
/// When the Release entitlements (sandbox = on) are activated, this helper
/// runs once on first sandboxed launch to copy the user's existing
/// recordings DB and mode JSONs into the sandbox container. Without the
/// migration, the user loses access to their history and customisations the
/// moment they install the sandboxed build.
///
/// To enable in the future:
///   1. Wire `Olma-Release.entitlements` into the Release build.
///   2. Call `SandboxContainerMigration.runIfNeeded()` very early in
///      `AppDelegate.applicationDidFinishLaunching` (before `ServiceContainer`
///      or any service reads its on-disk state).
///   3. Confirm `AppPreferences.didMigrateToSandbox` is honoured so the copy
///      runs at most once.
enum SandboxContainerMigration {
    /// Detects whether this process is running inside the App Sandbox.
    /// Sandboxed processes have an `APP_SANDBOX_CONTAINER_ID` env var and a
    /// `HOME` that points under `~/Library/Containers/<bundle id>/Data`.
    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    /// Run the migration once. No-op outside the sandbox or if already done.
    /// Synchronous on purpose: the caller depends on this finishing before
    /// any service opens a file under the data paths.
    static func runIfNeeded() {
        let prefs = AppPreferences.shared
        guard !prefs.didMigrateToSandbox else { return }
        guard isSandboxed else {
            // Unsandboxed build — nothing to migrate. `didMigrateToSandbox` must
            // stay false so the FIRST sandboxed launch still runs the copy; the
            // guard above already returned if it were somehow true, so there's
            // nothing to write here. (Writing false again was a redundant no-op.)
            return
        }

        SecureLogger.info("Starting sandbox container migration")

        let homeDirectory = URL(fileURLWithPath: NSHomeDirectory())
        let fm = FileManager.default
        let bundleID = Bundle.main.bundleIdentifier ?? "com.othershapes.olma"

        // Legacy paths are absolute references to the user's real home,
        // resolved via the user's saved bookmark or directly. Outside the
        // sandbox these resolve to the system locations; inside the sandbox
        // we cannot read them directly without a temporary-exception
        // entitlement, so the migration must run during the FIRST sandboxed
        // launch from a sandboxed bundle that still has read access via the
        // upgrade install (Apple keeps the legacy paths reachable for one
        // pass).
        let userHome = homeDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let legacyAppSupport = userHome
            .appendingPathComponent("Library/Application Support")
            .appendingPathComponent(bundleID)
        // Sandbox destinations are inside `~/Library/Containers/<bundle>/Data`.
        let containerAppSupport = homeDirectory
            .appendingPathComponent("Library/Application Support")
            .appendingPathComponent(bundleID)

        do {
            try copyDirectoryContents(from: legacyAppSupport, to: containerAppSupport, fm: fm)
            prefs.didMigrateToSandbox = true
            SecureLogger.info("Sandbox container migration complete")
        } catch {
            SecureLogger.error(
                "Sandbox container migration failed; leaving legacy paths in place for retry",
                metadata: ["error": error.localizedDescription]
            )
            // Don't set the flag — try again on next launch.
        }
    }

    private static func copyDirectoryContents(from source: URL, to destination: URL, fm: FileManager) throws {
        guard fm.fileExists(atPath: source.path) else { return }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        let contents = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        for item in contents {
            let dest = destination.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                // Don't clobber data that already exists in the container —
                // the user might have used the sandboxed build briefly
                // before this migration ran.
                continue
            }
            try fm.copyItem(at: item, to: dest)
        }
    }
}
