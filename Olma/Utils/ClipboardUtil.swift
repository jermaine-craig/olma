import AppKit
import ApplicationServices
import Carbon

class ClipboardUtil {

    /// Posted when `insertText` could only copy to the clipboard but couldn't
    /// auto-paste because Accessibility trust isn't granted. UI can listen and
    /// surface a "Copied — grant Accessibility to auto-paste" hint instead of
    /// the silent failure that used to ship the text to the clipboard and let
    /// the user think they were done.
    static let pasteSkippedDueToAccessibility = Notification.Name(
        "ClipboardUtil.pasteSkippedDueToAccessibility"
    )

    enum InsertResult: Equatable {
        case pasted
        case copiedOnly(reason: SkipReason)
        case failed

        enum SkipReason: Equatable {
            case accessibilityNotTrusted
            /// A specific target app was requested but couldn't be confirmed
            /// frontmost, so we left the text on the clipboard rather than
            /// pasting it into whatever app happened to be focused.
            case targetNotFrontmost
        }
    }

    @discardableResult
    static func copyText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general

        pasteboard.clearContents()
        pasteboard.declareTypes([.string], owner: nil)
        return pasteboard.setString(text, forType: .string)
    }

    @discardableResult
    static func insertText(_ text: String, targetProcessIdentifier: pid_t? = nil) -> InsertResult {
        guard copyText(text) else {
            SecureLogger.error("Failed to copy transcription to pasteboard")
            return .failed
        }

        guard AccessibilityTrust.isTrusted() else {
            SecureLogger.error(
                "Auto-paste skipped: Accessibility permission not granted. Text is on the clipboard but was not pasted into the focused field."
            )
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: pasteSkippedDueToAccessibility, object: nil)
            }
            return .copiedOnly(reason: .accessibilityNotTrusted)
        }

        guard ensureTargetFrontmost(processIdentifier: targetProcessIdentifier) else {
            SecureLogger.error(
                "Auto-paste skipped: the app focused when recording started is no longer frontmost. Text is on the clipboard but was not pasted, to avoid inserting it into the wrong app."
            )
            return .copiedOnly(reason: .targetNotFrontmost)
        }
        // `sendCmdV` reads Carbon Text Input Source APIs (TISCopyCurrentKeyboardInputSource /
        // TSMGetInputSourceProperty) that assert they run on the main thread. Since the paste
        // path now runs off the main actor (the frontmost poll above is the latency win), hop
        // the keystroke synthesis back to main — off-main it traps in HIToolbox.
        if Thread.isMainThread {
            simulatePaste()
        } else {
            DispatchQueue.main.sync(execute: simulatePaste)
        }
        // Leave the transcript on the clipboard. Dictation is clipboard-based:
        // users expect the text they just dictated to still be there for a
        // manual re-paste. (A previous build restored the prior clipboard 0.6s
        // after pasting; that broke re-paste and could race a slow target app
        // into pasting the old contents instead of the transcript.)
        return .pasted
    }

    private static func simulatePaste() {
        sendCmdV()
    }

    /// Brings the intended insertion target to the front and confirms it actually
    /// became frontmost before we synthesise Cmd+V. Returns `false` (caller copies
    /// only, no paste) when we can't safely aim the paste: no target was captured,
    /// the target has quit, or it couldn't be confirmed frontmost after activation.
    /// Pasting blindly in those cases risks dropping the transcript into the wrong
    /// app. A target that is our own process or already active is safe to paste.
    private static func ensureTargetFrontmost(processIdentifier: pid_t?) -> Bool {
        // No captured target: don't fire Cmd+V into whatever happens to be focused.
        guard let processIdentifier else { return false }
        // The user was focused on Olma itself: paste into it.
        if processIdentifier == NSRunningApplication.current.processIdentifier { return true }
        // Target app has quit since recording started: don't paste into its successor.
        guard let application = NSRunningApplication(processIdentifier: processIdentifier),
              !application.isTerminated else {
            return false
        }
        if application.isActive { return true }

        // macOS 14+ uses cooperative activation: the old `.activateIgnoringOtherApps`
        // option is a no-op. To pull the target back in front of Olma — which the
        // user may have clicked into mid-dictation — the frontmost app must *yield*
        // activation. `yieldActivation` lives on NSApplication (main-thread only),
        // and this method runs off the main actor, so hop over for the activation.
        // Without this the activation never lands, the poll below times out, and the
        // transcript is silently left on the clipboard.
        let bringTargetForward = {
            NSApp.yieldActivation(to: application)
            application.activate()
        }
        if Thread.isMainThread {
            bringTargetForward()
        } else {
            DispatchQueue.main.sync(execute: bringTargetForward)
        }
        // Poll briefly for the activation to take effect rather than blindly
        // sleeping then pasting. ~500ms ceiling, only reached when activation is
        // failing (e.g. the target lost focus or was force-quit mid-dictation).
        for _ in 0..<10 {
            usleep(50_000)
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier {
                usleep(50_000) // small settle so the focused field is ready for Cmd+V
                return true
            }
        }
        return false
    }

    private static func sendCmdV() {
        // QWERTY keycode for V
        let qwertyKeyCodeV: CGKeyCode = 9

        // Determine the correct keycode for Cmd+V
        let keyCodeV: CGKeyCode

        if isQwertyCommandLayout() {
            // For layouts like "Dvorak - QWERTY ⌘" that use QWERTY for Command shortcuts
            keyCodeV = qwertyKeyCodeV
        } else if let foundKeycode = findKeycodeForCharacter("v") {
            // For layouts where shortcuts follow the layout (Dvorak Left/Right Hand)
            keyCodeV = foundKeycode
        } else {
            // Fallback for non-Latin layouts (Russian, etc.) - use QWERTY keycode
            keyCodeV = qwertyKeyCodeV
        }

        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: false)
        else { return }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    static func isQwertyCommandLayout() -> Bool {
        guard let inputSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let idPtr = TISGetInputSourceProperty(inputSource, kTISPropertyInputSourceID)
        else { return false }

        let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String

        // "Dvorak - QWERTY ⌘" uses QWERTY positions for Command shortcuts
        // Its ID contains "DVORAK-QWERTY" or similar patterns
        // Also standard QWERTY, ABC, US layouts use keycode 9 for V
        let qwertyCommandLayouts = [
            "DVORAK-QWERTY",  // Dvorak - QWERTY ⌘
            "US",             // US QWERTY
            "ABC",            // ABC
            "Australian",     // Australian
            "British",        // British
            "Canadian",       // Canadian
            "USInternational" // US International
        ]

        let upperID = sourceID.uppercased()
        return qwertyCommandLayouts.contains { upperID.contains($0.uppercased()) }
    }

    static func findKeycodeForCharacter(_ char: Character) -> CGKeyCode? {
        guard let inputSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let layoutDataPtr = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let layoutData = unsafeBitCast(layoutDataPtr, to: CFData.self)
        let keyboardLayout = unsafeBitCast(
            CFDataGetBytePtr(layoutData),
            to: UnsafePointer<UCKeyboardLayout>.self
        )

        let targetLower = char.lowercased()

        // Iterate through common keycodes (0-50 covers all letter keys)
        for keycode: UInt16 in 0...50 {
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length: Int = 0

            let status = UCKeyTranslate(
                keyboardLayout,
                keycode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                4,
                &length,
                &chars
            )

            if status == noErr && length > 0 {
                guard let scalar = UnicodeScalar(chars[0]) else { continue }
                let resultChar = Character(scalar)
                if resultChar.lowercased() == targetLower {
                    return CGKeyCode(keycode)
                }
            }
        }
        return nil
    }

    @available(*, deprecated, renamed: "insertText")
    static func insertTextUsingPasteboard(_ text: String) {
        insertText(text)
    }

    // MARK: - Testing Helpers

    static func getCurrentInputSourceID() -> String? {
        guard let inputSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let idPtr = TISGetInputSourceProperty(inputSource, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
    }

    static func switchToInputSource(withID targetID: String) -> Bool {
        guard let sourceList = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return false
        }

        for source in sourceList {
            guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { continue }
            let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String

            if sourceID.contains(targetID) || targetID.contains(sourceID) || sourceID == targetID {
                let result = TISSelectInputSource(source)
                usleep(100000) // 100ms delay for layout switch
                return result == noErr
            }
        }
        return false
    }

    static func getAvailableInputSources() -> [String] {
        guard let sourceList = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }

        var result: [String] = []
        for source in sourceList {
            guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID),
                  let selectablePtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable)
            else { continue }

            let isSelectable = unsafeBitCast(selectablePtr, to: CFBoolean.self) == kCFBooleanTrue
            if isSelectable {
                let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
                result.append(sourceID)
            }
        }
        return result
    }
}
