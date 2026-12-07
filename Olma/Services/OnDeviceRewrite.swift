import AppKit
import FoundationModels

/// Whether the on-device model that powers rewriting modes (Email, etc.) can run
/// on this Mac right now. Mirrors `SystemLanguageModel.Availability` so the rest
/// of the app and the UI can reason about it without importing FoundationModels.
enum OnDeviceRewriteAvailability: Equatable {
    case available
    case appleIntelligenceNotEnabled
    case deviceNotEligible
    case modelNotReady

    /// Cheap synchronous read of the system model's current state. Safe to call
    /// from any isolation domain (`SystemLanguageModel` is `Sendable`).
    static var current: OnDeviceRewriteAvailability {
        // FoundationModels (Apple Intelligence) only exists on macOS 26+. On
        // older systems the rewriting modes are simply unavailable — plain
        // dictation is unaffected — so report the same state as ineligible
        // hardware and let the existing UI gates degrade gracefully.
        guard #available(macOS 26.0, *) else { return .deviceNotEligible }
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.appleIntelligenceNotEnabled):
            return .appleIntelligenceNotEnabled
        case .unavailable(.modelNotReady):
            return .modelNotReady
        case .unavailable(.deviceNotEligible):
            return .deviceNotEligible
        @unknown default:
            return .deviceNotEligible
        }
    }

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    /// True when the user can resolve this themselves in System Settings (turn
    /// Apple Intelligence on, or wait for the model to finish downloading). False
    /// for `.deviceNotEligible` — there's nothing to toggle on unsupported Macs.
    var isUserActionable: Bool {
        switch self {
        case .appleIntelligenceNotEnabled, .modelNotReady: return true
        case .available, .deviceNotEligible: return false
        }
    }

    var promptTitle: String {
        switch self {
        case .available: return ""
        case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence"
        case .modelNotReady: return "Apple Intelligence is getting ready"
        case .deviceNotEligible: return "Apple Intelligence isn’t available"
        }
    }

    var promptMessage: String {
        switch self {
        case .available:
            return ""
        case .appleIntelligenceNotEnabled:
            return "Rewriting modes like Email polish your dictation on-device using Apple Intelligence. Turn it on in System Settings to use them. Plain dictation still works without it."
        case .modelNotReady:
            return "Apple Intelligence is still downloading its on-device model. Rewriting modes will work once it finishes. Plain dictation works in the meantime."
        case .deviceNotEligible:
            return "This Mac can’t run Apple Intelligence, so rewriting modes like Email aren’t available. Plain dictation works as normal."
        }
    }
}

/// Observable wrapper so SwiftUI surfaces (mode pickers) re-render when the user
/// toggles Apple Intelligence in System Settings and switches back to Olma. The
/// system state can only change while we're inactive, so refreshing on app
/// activation is sufficient and cheap.
@MainActor
final class AppleIntelligenceAvailabilityModel: ObservableObject {
    static let shared = AppleIntelligenceAvailabilityModel()
    @Published private(set) var availability: OnDeviceRewriteAvailability

    private init() {
        availability = .current
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refresh),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func refresh() {
        let next = OnDeviceRewriteAvailability.current
        if next != availability { availability = next }
    }

    deinit { NotificationCenter.default.removeObserver(self) }
}

extension DictationMode {
    /// How a mode should behave in the mode pickers given the current on-device
    /// model state. Pure (takes availability in) so it can be unit-tested without
    /// touching FoundationModels.
    enum AvailabilityGate: Equatable {
        /// Usable now — select normally.
        case selectable
        /// Tappable, but selecting it should prompt the user to enable Apple
        /// Intelligence (or wait for the model) rather than switching to it.
        case blockedActionable(reason: String)
        /// Greyed out and not selectable — this Mac can't run Apple Intelligence.
        case blockedDisabled(reason: String)

        var isSelectable: Bool { self == .selectable }

        var reason: String? {
            switch self {
            case .selectable: return nil
            case .blockedActionable(let reason), .blockedDisabled(let reason): return reason
            }
        }
    }

    func availabilityGate(_ availability: OnDeviceRewriteAvailability) -> AvailabilityGate {
        guard requiresAppleIntelligence else { return .selectable }
        switch availability {
        case .available:
            return .selectable
        case .appleIntelligenceNotEnabled:
            return .blockedActionable(reason: "Turn on Apple Intelligence")
        case .modelNotReady:
            return .blockedActionable(reason: "Apple Intelligence is getting ready")
        case .deviceNotEligible:
            return .blockedDisabled(reason: "Not available on this Mac")
        }
    }
}

/// Shows a one-shot prompt nudging the user to enable Apple Intelligence when
/// they pick a rewriting mode on a Mac where the on-device model can't run.
/// Uses an `NSAlert` so it works whether triggered from the main window or the
/// menu-bar Mode submenu (which may fire with no window open).
@MainActor
final class AppleIntelligencePresenter {
    static let shared = AppleIntelligencePresenter()
    private init() {}

    /// Deep link to the "Apple Intelligence & Siri" pane in System Settings.
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")

    /// Guards against stacking alerts if the user re-selects the mode quickly.
    private var isShowing = false

    /// Prompt only when the selected mode needs the model, the model can't run,
    /// and the user can actually do something about it. No-ops otherwise.
    func promptIfUnavailable(for mode: DictationMode) {
        guard mode.requiresAppleIntelligence else { return }
        let availability = OnDeviceRewriteAvailability.current
        guard !availability.isAvailable, availability.isUserActionable else { return }
        present(availability)
    }

    func present(_ availability: OnDeviceRewriteAvailability) {
        guard !isShowing else { return }
        isShowing = true
        // Defer so we don't run a modal inside menu / mode-selection handling.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.isShowing = false }
            let alert = NSAlert()
            alert.messageText = availability.promptTitle
            alert.informativeText = availability.promptMessage
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Not Now")
            if alert.runModal() == .alertFirstButtonReturn, let url = Self.settingsURL {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
