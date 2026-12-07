import AppKit
import Carbon
import Foundation

enum ModifierKey: String, CaseIterable, Identifiable, Codable {
    case none = "none"
    case leftCommand = "leftCommand"
    case rightCommand = "rightCommand"
    case leftOption = "leftOption"
    case rightOption = "rightOption"
    case leftShift = "leftShift"
    case rightShift = "rightShift"
    case leftControl = "leftControl"
    case rightControl = "rightControl"
    case fn = "fn"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "None"
        case .leftCommand: return "Left ⌘ Command"
        case .rightCommand: return "Right ⌘ Command"
        case .leftOption: return "Left ⌥ Option"
        case .rightOption: return "Right ⌥ Option"
        case .leftShift: return "Left ⇧ Shift"
        case .rightShift: return "Right ⇧ Shift"
        case .leftControl: return "Left ⌃ Control"
        case .rightControl: return "Right ⌃ Control"
        case .fn: return "Fn"
        }
    }

    var shortSymbol: String {
        switch self {
        case .none: return ""
        case .leftCommand: return "⌘"
        case .rightCommand: return "⌘"
        case .leftOption: return "⌥"
        case .rightOption: return "⌥"
        case .leftShift: return "⇧"
        case .rightShift: return "⇧"
        case .leftControl: return "⌃"
        case .rightControl: return "⌃"
        case .fn: return "fn"
        }
    }

    var keyCode: UInt16 {
        switch self {
        case .none: return 0
        case .leftCommand: return 55
        case .rightCommand: return 54
        case .leftOption: return 58
        case .rightOption: return 61
        case .leftShift: return 56
        case .rightShift: return 60
        case .leftControl: return 59
        case .rightControl: return 62
        case .fn: return 63
        }
    }

    var modifierFlag: NSEvent.ModifierFlags {
        switch self {
        case .none: return []
        case .leftCommand, .rightCommand: return .command
        case .leftOption, .rightOption: return .option
        case .leftShift, .rightShift: return .shift
        case .leftControl, .rightControl: return .control
        case .fn: return .function
        }
    }

    var cgEventFlag: CGEventFlags {
        switch self {
        case .none: return []
        case .leftCommand, .rightCommand: return .maskCommand
        case .leftOption, .rightOption: return .maskAlternate
        case .leftShift, .rightShift: return .maskShift
        case .leftControl, .rightControl: return .maskControl
        case .fn: return .maskSecondaryFn
        }
    }

    var isCommandOrOption: Bool {
        switch self {
        case .leftCommand, .rightCommand, .leftOption, .rightOption:
            return true
        default:
            return false
        }
    }
}

class ModifierKeyMonitor {
    static let shared = ModifierKeyMonitor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var selectedModifierKey: ModifierKey = .none
    private var isModifierPressed = false

    var onKeyDown: (() -> Void)?
    var onKeyUp: (() -> Void)?

    private init() {}

    /// The modifier bits treated as "real" chord participants. Caps-lock
    /// (`.maskAlphaShift`), numeric pad, and help are deliberately excluded so a
    /// latched caps-lock can't permanently defeat the sole-modifier check.
    static let trackedModifierMask: CGEventFlags =
        [.maskCommand, .maskAlternate, .maskShift, .maskControl, .maskSecondaryFn]

    /// True only when `selected` is the SOLE tracked modifier present in `flags`.
    /// The previous subset check (`flags.contains(selected)`) let chords like
    /// Cmd+Opt+Esc or Cmd+Shift+arrows toggle dictation; requiring isolation fixes
    /// that while still firing on a clean single-modifier press/release.
    static func isSelectedModifierIsolated(flags: CGEventFlags, selected: CGEventFlags) -> Bool {
        guard !selected.isEmpty else { return false }
        return flags.intersection(trackedModifierMask) == selected
    }

    /// The transition between two press states. Pure so the press/release and the
    /// tap-reenable resync paths share one tested truth table.
    enum ModifierEdge: Equatable { case none, keyDown, keyUp }

    static func edge(wasPressed: Bool, nowPressed: Bool) -> ModifierEdge {
        if nowPressed == wasPressed { return .none }
        return nowPressed ? .keyDown : .keyUp
    }

    /// Returns whether the listen-only event tap was created. `false` means the OS
    /// refused it — almost always Input Monitoring not granted — so the caller can
    /// keep a fallback hotkey live and surface a permission banner rather than
    /// leaving a dead hotkey.
    @discardableResult
    func start(modifierKey: ModifierKey) -> Bool {
        guard modifierKey != .none else {
            stop()
            return false
        }

        stop()

        selectedModifierKey = modifierKey
        isModifierPressed = false

        let eventMask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: { (proxy, type, event, refcon) -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }

                let monitor = Unmanaged<ModifierKeyMonitor>.fromOpaque(refcon).takeUnretainedValue()

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    monitor.reenableTap()
                    return Unmanaged.passUnretained(event)
                }

                monitor.handleFlagsChanged(event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            SecureLogger.error("Failed to create modifier key event tap")
            return false
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)

        guard let source = runLoopSource else { return false }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        SecureLogger.info("Modifier key monitor started")
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            }
        }
        eventTap = nil
        runLoopSource = nil
        isModifierPressed = false
        SecureLogger.info("Modifier key monitor stopped")
    }

    fileprivate func reenableTap() {
        guard let tap = eventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
        // The disable window (screen lock, modal, load timeout) may have swallowed
        // the modifier-release event, leaving isModifierPressed stuck true so
        // recording runs to the cap. Re-derive the live modifier state and fire the
        // matching edge — a key still released emits the missed key-up.
        let liveFlags = CGEventSource.flagsState(.combinedSessionState)
        let livePressed = Self.isSelectedModifierIsolated(
            flags: liveFlags, selected: selectedModifierKey.cgEventFlag)
        applyPressed(livePressed)
        SecureLogger.info("Modifier key monitor re-enabled after timeout")
    }

    private func handleFlagsChanged(event: CGEvent) {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        guard keyCode == selectedModifierKey.keyCode else { return }

        // Require the selected modifier to be the SOLE tracked modifier — a bare
        // `contains` fires on chords (Cmd+Opt+Esc, Opt+click, Cmd+Shift+arrows).
        let isPressed = Self.isSelectedModifierIsolated(
            flags: flags, selected: selectedModifierKey.cgEventFlag)
        applyPressed(isPressed)
    }

    /// Drive the press latch + callbacks off a single tested edge function, shared
    /// by the live flagsChanged path and the tap-reenable resync.
    private func applyPressed(_ isPressed: Bool) {
        switch Self.edge(wasPressed: isModifierPressed, nowPressed: isPressed) {
        case .none:
            break
        case .keyDown:
            isModifierPressed = true
            DispatchQueue.main.async { self.onKeyDown?() }
        case .keyUp:
            isModifierPressed = false
            DispatchQueue.main.async { self.onKeyUp?() }
        }
    }

    deinit {
        stop()
    }
}
