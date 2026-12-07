import AppKit
import ApplicationServices

/// Resolves which `NSScreen` the indicator panel should appear on. Walks a
/// 5-stage fallback chain so the pill lands on the user's actual workspace even
/// when only some signals are reliable (AX denied, no focused window, multiple
/// displays disagreeing with cursor location).
@MainActor
enum IndicatorScreenResolver {
    static func resolve(preferredPoint: NSPoint? = nil) -> NSScreen {
        if let point = preferredPoint,
           let screen = FocusUtils.screenContaining(point: point) {
            return screen
        }
        if let screen = focusedElementScreen() {
            return screen
        }
        if let screen = FocusUtils.getFocusedWindowScreen() {
            return screen
        }
        if let screen = frontmostAppWindowScreen() {
            return screen
        }
        if let screen = FocusUtils.screenContaining(point: NSEvent.mouseLocation) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first ?? NSScreen()
    }

    /// Reads the focused AX element's frame. More accurate than the focused
    /// window when focus is inside a popover or panel whose own AX frame is
    /// null or stale.
    private static func focusedElementScreen() -> NSScreen? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedElement: AnyObject?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElement
        ) == .success, let element = focusedElement as! AXUIElement? else {
            return nil
        }

        var positionValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXPositionAttribute as CFString,
            &positionValue
        ) == .success, let pv = positionValue else {
            return nil
        }
        var origin = CGPoint.zero
        guard AXValueGetValue(pv as! AXValue, AXValueType.cgPoint, &origin) else {
            return nil
        }
        let cocoaPoint = NSPoint(x: origin.x, y: origin.y)
        return FocusUtils.screenContaining(point: cocoaPoint)
    }

    /// Falls back to the frontmost application's main window. Useful when AX
    /// permission is denied or when focus has just shifted and the AX cache is
    /// not yet warm.
    private static func frontmostAppWindowScreen() -> NSScreen? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var windowValue: AnyObject?
        guard AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedWindowAttribute as CFString,
            &windowValue
        ) == .success, let window = windowValue as! AXUIElement? else {
            return nil
        }
        var frameValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            window,
            "AXFrame" as CFString,
            &frameValue
        ) == .success, let fv = frameValue else {
            return nil
        }
        var frame = CGRect.zero
        guard AXValueGetValue(fv as! AXValue, AXValueType.cgRect, &frame) else {
            return nil
        }
        for screen in NSScreen.screens where screen.frame.intersects(frame) {
            return screen
        }
        return nil
    }
}
