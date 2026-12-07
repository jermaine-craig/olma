import AppKit

/// Centralises window-level and collection-behaviour rules for the floating
/// indicator panel. Keeps every "what level/spaces does our pill live on?"
/// decision in one file so it stays consistent if we add more panels.
enum FloatingPanelPolicy {
    /// Higher than `.statusBar` so the pill stays above menus and most overlays,
    /// but below the system lock-screen shield level.
    static let indicatorWindowLevel: NSWindow.Level = .statusBar

    /// Visible on every space so a user switching spaces mid-recording still
    /// sees the pill. `.fullScreenAuxiliary` lets it appear over full-screen apps.
    static let indicatorCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .stationary,
        .ignoresCycle
    ]

    @MainActor
    static func applyIndicatorPolicy(to panel: NSPanel) {
        panel.level = indicatorWindowLevel
        panel.collectionBehavior = indicatorCollectionBehavior
    }
}
