import XCTest
import AppKit
@testable import Olma

/// Regression lock for the 1.1.1 launch/reactivate crash: an `EXC_BAD_ACCESS` in
/// `objc_release`, inside `createMainWindow()`, reached from
/// `applicationDidBecomeActive`.
///
/// Root cause: `AppDelegate.mainWindow` is a *strong* reference, but the window was
/// created with `NSWindow`'s default `isReleasedWhenClosed = true`. Closing the
/// window deallocated it and left `mainWindow` dangling; the next
/// `createMainWindow()` reassignment (`mainWindow = window`) over-released the freed
/// pointer. The fix opts the window out of release-on-close.
@MainActor
final class MainWindowTests: XCTestCase {

    /// The core invariant. Would fail on the pre-fix default (`true`).
    func testMainWindowIsNotReleasedWhenClosed() {
        let window = AppDelegate.makeMainWindow()
        XCTAssertFalse(
            window.isReleasedWhenClosed,
            "mainWindow is strongly held; releasing it on close dangles the reference and crashes on the next createMainWindow() reassignment"
        )
    }

    /// Reproduces the exact lifecycle that crashed: hold the window strongly, close
    /// it, then reassign the strong reference (as `createMainWindow()` does). With
    /// the pre-fix `isReleasedWhenClosed = true` the reassignment over-releases freed
    /// memory; with the fix ARC deallocates the old window cleanly.
    func testCloseThenReassignDoesNotOverRelease() {
        var strongRef: NSWindow? = AppDelegate.makeMainWindow()
        strongRef?.close()
        strongRef = AppDelegate.makeMainWindow() // releases the previous value
        XCTAssertNotNil(strongRef)
        strongRef = nil
    }

    /// Guards the window chrome so the extraction stays behaviour-identical to the
    /// inline construction it replaced.
    func testMainWindowChrome() {
        let window = AppDelegate.makeMainWindow()
        XCTAssertEqual(window.minSize, NSSize(width: 820, height: 780))
        XCTAssertEqual(window.maxSize, NSSize(width: 820, height: 1100))
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    }
}
