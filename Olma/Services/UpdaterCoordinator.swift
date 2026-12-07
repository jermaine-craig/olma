import Foundation
import AppKit
import Sparkle

/// Owns the Sparkle updater and exposes its state to SwiftUI.
///
/// Why this exists:
///   1. The menu "Check for Updates…" previously called `checkForUpdates` on a
///      bare `SPUStandardUpdaterController` with no delegate, so any failure
///      (feed error, signature mismatch, nothing-newer) produced no observable
///      signal and — for a menu-bar app whose modal can land behind the main
///      window — sometimes looked like "nothing happened". A delegate makes the
///      outcome explicit and logged.
///   2. The sidebar footer wants to flip to "Update available" when one exists,
///      which needs published state a background check can drive.
///
/// A silent background check runs shortly after launch to populate the footer
/// without popping a modal; the user then clicks the footer (or the menu item)
/// to run the full, UI-driven install flow.
@MainActor
final class UpdaterCoordinator: NSObject, ObservableObject {
    static let shared = UpdaterCoordinator()

    enum State: Equatable {
        case idle
        case checking
        case updateAvailable(version: String)
        case upToDate
        case error(String)
    }

    @Published private(set) var state: State = .idle

    var updateAvailable: Bool {
        if case .updateAvailable = state { return true }
        return false
    }

    /// The newer version string, when an update is available (else nil).
    var availableVersion: String? {
        if case let .updateAvailable(version) = state { return version }
        return nil
    }

    private var controller: SPUStandardUpdaterController?
    private var didStart = false

    private override init() { super.init() }

    /// Build + start the updater. Idempotent; safe to call from launch and again
    /// before an explicit check.
    func start() {
        guard !didStart else { return }
        didStart = true
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        SecureLogger.info("Updater started")
    }

    /// Silent check to populate footer state. No modal on success/failure; the
    /// delegate callbacks update `state`.
    func checkInBackground() {
        start()
        state = .checking
        controller?.updater.checkForUpdatesInBackground()
    }

    /// Explicit, user-initiated check with the full Sparkle UI (progress sheet,
    /// release notes, install prompt). Activates the app first so the window
    /// can't end up behind the main window on a menu-bar app.
    func checkForUpdates() {
        start()
        NSApp.activate(ignoringOtherApps: true)
        state = .checking
        controller?.updater.checkForUpdates()
    }
}

extension UpdaterCoordinator: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Task { @MainActor in
            self.state = .updateAvailable(version: item.displayVersionString)
            SecureLogger.info("Update available", metadata: ["version": item.displayVersionString])
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        Task { @MainActor in
            self.state = .upToDate
            SecureLogger.info("No update found")
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        SecureLogger.info("Appcast loaded", metadata: ["items": "\(appcast.items.count)"])
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        // Surfaces the real reason a check fails (feed unreachable, signature
        // mismatch, etc.) instead of a silent no-op. Sparkle reports a benign
        // "no update" as code 1001 — don't treat that as an error state.
        let nsError = error as NSError
        Task { @MainActor in
            if nsError.code == 1001 {
                self.state = .upToDate
            } else {
                self.state = .error(nsError.localizedDescription)
                SecureLogger.error("Updater aborted", metadata: ["error": "\(nsError.code)"])
            }
        }
    }
}

extension UpdaterCoordinator: SPUStandardUserDriverDelegate {
    // A background check that finds an update should NOT auto-present a modal —
    // we reflect it in the footer instead and let the user opt in. Explicit
    // user-initiated checks aren't scheduled updates, so they still show UI.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }
}
