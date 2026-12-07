import AppKit
import ApplicationServices
import Carbon
import AppKit
import Foundation
import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let toggleRecord = Self("toggleRecord", default: .init(.s, modifiers: .option))
    static let escape = Self("escape", default: .init(.escape))
}

class ShortcutManager {
    static let shared = ShortcutManager()

    private var activeVm: DictationViewModel?
    private var isPendingShow = false
    private var holdWorkItem: DispatchWorkItem?
    private let holdThreshold: TimeInterval = 0.3
    private var holdMode = false
    private var useModifierOnlyHotkey = false

    private init() {
        SecureLogger.info("Shortcut manager initialised")

        setupKeyboardShortcuts()
        setupModifierKeyMonitor()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hotkeySettingsChanged),
            name: .hotkeySettingsChanged,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(indicatorWindowDidHide),
            name: .indicatorWindowDidHide,
            object: nil
        )
    }

    @objc private func indicatorWindowDidHide() {
        activeVm = nil
        isPendingShow = false
        holdMode = false
    }

    @objc private func hotkeySettingsChanged() {
        setupModifierKeyMonitor()
    }

    private func setupKeyboardShortcuts() {
        KeyboardShortcuts.onKeyDown(for: .toggleRecord) { [weak self] in
            self?.handleKeyDown()
        }

        KeyboardShortcuts.onKeyUp(for: .toggleRecord) { [weak self] in
            self?.handleKeyUp()
        }

        KeyboardShortcuts.onKeyUp(for: .escape) { [weak self] in
            Task { @MainActor in
                if self?.activeVm != nil || IndicatorWindowManager.shared.viewModel != nil {
                    IndicatorWindowManager.shared.stopForce()
                    self?.activeVm = nil
                }
            }
        }
        KeyboardShortcuts.disable(.escape)
    }

    /// Which input path is live, given whether the user wants modifier-only mode
    /// and whether its event tap actually started. Pure so the fallback routing is
    /// tested. Crucially, a requested-but-failed tap must NOT leave a dead hotkey —
    /// the combo path stays live as a fallback.
    enum InputPathPlan: Equatable {
        case comboHotkey                  // combo shortcut live, monitor stopped
        case modifierOnly                 // monitor live, combo disabled
        case comboFallbackTapUnavailable  // tap couldn't be created → keep combo live + banner
    }

    static func inputPathPlan(modifierOnlyRequested: Bool, tapStarted: Bool) -> InputPathPlan {
        guard modifierOnlyRequested else { return .comboHotkey }
        return tapStarted ? .modifierOnly : .comboFallbackTapUnavailable
    }

    /// What a key-up should do under hold-to-record. A release stops recording only
    /// when hold-to-record is on AND the key was held past the threshold (hold
    /// mode); a quick tap (holdModeReached == false) is a toggle handled on the
    /// next press, so it must NOT stop on release. Pure so the truth table is
    /// tested without timers.
    enum KeyAction: Equatable { case stopRecording, none }

    static func keyUpAction(holdToRecordEnabled: Bool, holdModeReached: Bool) -> KeyAction {
        (holdToRecordEnabled && holdModeReached) ? .stopRecording : .none
    }

    private func setupModifierKeyMonitor() {
        let modifierKey = ModifierKey(rawValue: AppPreferences.shared.modifierOnlyHotkey) ?? .none
        let modifierOnlyRequested = modifierKey != .none

        // Attach callbacks and attempt the tap BEFORE deciding the combo path, so we
        // never disable the combo hotkey for a tap that didn't actually start.
        var tapStarted = false
        if modifierOnlyRequested {
            ModifierKeyMonitor.shared.onKeyDown = { [weak self] in self?.handleKeyDown() }
            ModifierKeyMonitor.shared.onKeyUp = { [weak self] in self?.handleKeyUp() }
            tapStarted = ModifierKeyMonitor.shared.start(modifierKey: modifierKey)
        } else {
            ModifierKeyMonitor.shared.stop()
        }

        switch Self.inputPathPlan(modifierOnlyRequested: modifierOnlyRequested, tapStarted: tapStarted) {
        case .comboHotkey:
            useModifierOnlyHotkey = false
            KeyboardShortcuts.enable(.toggleRecord)
            SecureLogger.info("Shortcut manager using regular keyboard shortcut")
        case .modifierOnly:
            useModifierOnlyHotkey = true
            KeyboardShortcuts.disable(.toggleRecord)
            SecureLogger.info("Shortcut manager using modifier-only hotkey")
        case .comboFallbackTapUnavailable:
            // Input Monitoring almost certainly denied. Keep the combo hotkey live
            // as a fallback instead of leaving a fully dead hotkey, and let the
            // permission banner point the user to Privacy → Input Monitoring. We
            // re-arm on `.hotkeySettingsChanged`, which PermissionsManager posts
            // when Input Monitoring flips to granted.
            useModifierOnlyHotkey = false
            ModifierKeyMonitor.shared.stop()
            KeyboardShortcuts.enable(.toggleRecord)
            SecureLogger.error("Modifier-only hotkey tap unavailable; falling back to combo shortcut")
        }
    }

    /// Programmatic toggle from non-keyboard sources (e.g. clicking the "Speak" prompt
    /// in the main window header). Mirrors hotkey behaviour but without the hold-to-record
    /// timer, since a click is a discrete event.
    func toggleRecording() {
        let insertionTargetProcessIdentifier = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if activeVm == nil && !isPendingShow {
            isPendingShow = true
            PillLatencyTracker.shared.markTrigger()
            Task { @MainActor in
                let vm = IndicatorWindowManager.shared.show(
                    insertionTargetProcessIdentifier: insertionTargetProcessIdentifier
                )
                vm.startRecording()
                vm.isVisible = true
                self.activeVm = vm
                self.isPendingShow = false
            }
        } else if !isPendingShow {
            Task { @MainActor in
                IndicatorWindowManager.shared.stopRecording()
                self.activeVm = nil
            }
        }
    }

    /// Precondition: this MUST run on the main actor. Both callers guarantee that,
    /// which is what lets the body below use `MainActor.assumeIsolated` (synchronous,
    /// no `Task` hop) to shave ~8-16ms off pill latency instead of dispatching:
    ///   - `KeyboardShortcuts.onKeyDown` delivers on the main thread — macOS routes
    ///     global hotkey events through the main run loop, and it's a UI-action API.
    ///   - `ModifierKeyMonitor` re-dispatches its CGEventTap callback through an
    ///     explicit `DispatchQueue.main.async` before invoking `onKeyDown` (see
    ///     ModifierKeyMonitor.swift), so it's main-bound by construction, not by an
    ///     undocumented contract.
    /// `assumeIsolated` *traps* (crashes) if ever called off-main. So if you add a
    /// third caller, or remove that `main.async`, you must drop the `assumeIsolated`
    /// here for a safe main hop. See issue #35.
    private func handleKeyDown() {
        holdWorkItem?.cancel()
        holdMode = false

        let holdToRecordEnabled = AppPreferences.shared.holdToRecord
        let insertionTargetProcessIdentifier = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if activeVm == nil && !isPendingShow {
            isPendingShow = true
            PillLatencyTracker.shared.markTrigger()
            // Synchronous on main — KeyboardShortcuts callbacks fire on main, and skipping
            // the Task hop saves a runloop tick (~8-16ms) before the pill appears.
            MainActor.assumeIsolated {
                let vm = IndicatorWindowManager.shared.show(
                    insertionTargetProcessIdentifier: insertionTargetProcessIdentifier
                )
                vm.startRecording()
                vm.isVisible = true
                self.activeVm = vm
                self.isPendingShow = false
            }
        } else if !holdMode && !isPendingShow {
            MainActor.assumeIsolated {
                IndicatorWindowManager.shared.stopRecording()
                self.activeVm = nil
            }
        }

        if holdToRecordEnabled {
            let workItem = DispatchWorkItem { [weak self] in
                self?.holdMode = true
            }
            holdWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + holdThreshold, execute: workItem)
        }
    }

    private func handleKeyUp() {
        holdWorkItem?.cancel()
        holdWorkItem = nil

        let holdToRecordEnabled = AppPreferences.shared.holdToRecord

        Task { @MainActor in
            if Self.keyUpAction(holdToRecordEnabled: holdToRecordEnabled,
                                holdModeReached: self.holdMode) == .stopRecording {
                IndicatorWindowManager.shared.stopRecording()
                self.activeVm = nil
                self.holdMode = false
            }
        }
    }
}
