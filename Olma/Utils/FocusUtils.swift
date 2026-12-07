import AppKit
import ApplicationServices
import Foundation

enum FocusUtils {
    /// Finds the screen that contains the given point (in Cocoa coordinates).
    static func screenContaining(point: NSPoint) -> NSScreen? {
        for screen in NSScreen.screens where screen.frame.contains(point) {
            return screen
        }
        return NSScreen.main
    }

    /// Returns the screen containing the focused window's frame, falling back to the
    /// main screen. Used so the pill follows the user's active app rather than the cursor
    /// when those disagree on multi-monitor setups.
    static func getFocusedWindowScreen() -> NSScreen? {
        let systemWideElement = AXUIElementCreateSystemWide()

        var focusedWindow: AnyObject?
        guard AXUIElementCopyAttributeValue(systemWideElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let windowElement = focusedWindow as! AXUIElement? else {
            return NSScreen.main
        }

        var windowFrameValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(windowElement, "AXFrame" as CFString, &windowFrameValue) == .success,
              let frameValue = windowFrameValue else {
            return NSScreen.main
        }

        var windowFrame = CGRect.zero
        guard AXValueGetValue(frameValue as! AXValue, AXValueType.cgRect, &windowFrame) else {
            return NSScreen.main
        }

        for screen in NSScreen.screens where screen.frame.intersects(windowFrame) {
            return screen
        }
        return NSScreen.main
    }
}
