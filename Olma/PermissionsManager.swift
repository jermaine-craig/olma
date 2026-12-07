import AVFoundation
import AppKit
import Foundation
import IOKit.hid

enum Permission {
    case microphone
    case accessibility
    case inputMonitoring
}

class PermissionsManager: ObservableObject {
    @Published var isMicrophonePermissionGranted = false
    @Published var isAccessibilityPermissionGranted = false
    /// True only when the user has opted into the modifier-only hotkey AND the
    /// Input Monitoring TCC grant (which gates the listen-event tap) is missing.
    /// Default combo-shortcut users never hit this. Drives the Input Monitoring
    /// banner so the modifier-only hotkey doesn't silently dead-end.
    @Published var isInputMonitoringMissing = false
    /// True when Accessibility is now granted but this process launched without
    /// it — on macOS 26 the running process may need a relaunch before synthetic
    /// paste works, so the banner offers a "Restart Olma" action. See
    /// `AccessibilityTrust`.
    @Published var accessibilityNeedsRestart = false

    private var permissionCheckTimer: Timer?
    private var windowObservers: [NSObjectProtocol] = []

    init() {
        checkMicrophonePermission()
        checkAccessibilityPermission()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityPermissionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )

        // App-level re-activation catches two cases the 5s window-key timer misses:
        //   1. User dismisses the native mic prompt — Olma is still active but the
        //      `AVCaptureDevice.requestAccess` completion in `ServiceContainer` dropped
        //      the result (intentionally), so we need to re-poll status ourselves.
        //   2. User toggles a permission in System Settings and switches back to Olma.
        //      didBecomeKey alone has a 5s lag before the first poll; this fires the
        //      check on the activation edge.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshAllPermissions),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )

        // ServiceContainer's launch-time `requestAccess` posts this when the dialog
        // closes. The native prompt doesn't always deactivate the app, so we can't
        // rely on `didBecomeActive` alone.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshAllPermissions),
            name: .permissionsMayHaveChanged,
            object: nil
        )

        setupWindowObservers()
    }

    @objc private func refreshAllPermissions() {
        checkMicrophonePermission()
        checkAccessibilityPermission()
        checkInputMonitoringPermission()
    }

    deinit {
        stopPermissionChecking()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupWindowObservers() {
        let showObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.startPermissionChecking()
        }

        let closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopPermissionChecking()
        }

        let hideObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopPermissionChecking()
        }

        windowObservers = [showObserver, closeObserver, hideObserver]

        if let window = NSApplication.shared.mainWindow, window.isKeyWindow {
            startPermissionChecking()
        }
    }

    private func startPermissionChecking() {
        guard permissionCheckTimer == nil else { return }
        // Check immediately on become-key so the banner reflects state without
        // waiting the full 5s for the first timer fire (e.g. user just came back
        // from System Settings).
        checkMicrophonePermission()
        checkAccessibilityPermission()
        checkInputMonitoringPermission()
        // 5s cadence is plenty — system grants are user-driven via System Settings, so
        // sub-second polling just burns cycles while a window is key.
        permissionCheckTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.checkMicrophonePermission()
            self?.checkAccessibilityPermission()
            self?.checkInputMonitoringPermission()
        }
    }

    private func stopPermissionChecking() {
        permissionCheckTimer?.invalidate()
        permissionCheckTimer = nil
    }

    func checkMicrophonePermission() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)

        DispatchQueue.main.async { [weak self] in
            switch status {
            case .authorized:
                self?.isMicrophonePermissionGranted = true
            default:
                self?.isMicrophonePermissionGranted = false
            }
        }
    }

    func checkAccessibilityPermission() {
        // Live check (not the bare cached `AXIsProcessTrusted()`) so a mid-session
        // grant is observed without a relaunch on macOS 26. See AccessibilityTrust.
        let granted = AccessibilityTrust.isTrusted()
        let needsRestart = AccessibilityTrust.bannerState(
            liveTrusted: granted,
            launchedUntrusted: AccessibilityTrust.launchedUntrusted
        ) == .needsRestart
        DispatchQueue.main.async { [weak self] in
            self?.isAccessibilityPermissionGranted = granted
            self?.accessibilityNeedsRestart = needsRestart
        }
    }

    /// Pure: the Input Monitoring banner is needed only in modifier-only mode with
    /// the grant missing. Combo-shortcut users never use the listen tap.
    static func inputMonitoringBannerNeeded(modifierOnlyMode: Bool, granted: Bool) -> Bool {
        modifierOnlyMode && !granted
    }

    func checkInputMonitoringPermission() {
        let modifierOnly = AppPreferences.shared.modifierOnlyHotkey != ModifierKey.none.rawValue
        let granted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        let needed = Self.inputMonitoringBannerNeeded(modifierOnlyMode: modifierOnly, granted: granted)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let wasMissing = self.isInputMonitoringMissing
            self.isInputMonitoringMissing = needed
            // Re-arm: Input Monitoring just flipped to granted while in modifier-only
            // mode, so the listen tap can now be created. Nudge ShortcutManager to
            // re-attempt it (it's sitting on the combo-fallback) instead of waiting
            // for a relaunch.
            if wasMissing && !needed && modifierOnly && granted {
                NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
            }
        }
    }

    /// Onboarding/banner action for Input Monitoring: fires the native grant
    /// request (which registers Olma in the list) and opens the pane.
    func requestInputMonitoringPermissionOrOpenSystemPreferences() {
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        openSystemPreferences(for: .inputMonitoring)
    }

    func requestMicrophonePermissionOrOpenSystemPreferences() {

        let status = AVCaptureDevice.authorizationStatus(for: .audio)

        switch status {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.isMicrophonePermissionGranted = granted
                }
            }
        case .authorized:
            self.isMicrophonePermissionGranted = true
        default:
            openSystemPreferences(for: .microphone)
        }
    }

    /// Onboarding/banner action for Accessibility. Mirrors the microphone flow:
    /// fires the native grant prompt (which also registers Olma in the
    /// Accessibility list on a fresh install — a deep link alone may leave it
    /// absent) and opens the pane so the user can flip the toggle. No-op when
    /// already trusted.
    func requestAccessibilityPermissionOrOpenSystemPreferences() {
        if AccessibilityTrust.isTrusted() {
            isAccessibilityPermissionGranted = true
            return
        }
        AccessibilityTrust.promptForTrust()
        openSystemPreferences(for: .accessibility)
    }

    @objc private func accessibilityPermissionChanged() {
        checkAccessibilityPermission()
    }

    func openSystemPreferences(for permission: Permission) {
        let urlString: String
        switch permission {
        case .microphone:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .accessibility:
            urlString =
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .inputMonitoring:
            urlString =
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        }

        if let url = URL(string: urlString) {
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
