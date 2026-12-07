import AppKit
import KeyboardShortcuts
import SwiftUI

@MainActor
class IndicatorWindowManager: NSObject, DictationViewDelegate, NSWindowDelegate {
    static let shared = IndicatorWindowManager()

    var window: NSWindow?
    var viewModel: DictationViewModel?
    private var isProgrammaticallyPositioning = false
    private var hostingView: DraggableHostingView<IndicatorWindow>?
    private var snapDebounceWorkItem: DispatchWorkItem?

    /// Vertical anchor positions the pill snaps to after a drag.
    enum SnapPosition: String {
        case top
        case bottom
    }

    private override init() {
        super.init()
    }

    func prepareForFastShow() {
        let panel = makePanelIfNeeded()
        prebuildHostingView(in: panel)
        prewarmWindowServerHandshake(panel: panel)
    }

    /// Pays the AppKit/window-server first-show handshake AND the full show()-pipeline
    /// cold cost (DictationViewModel init, Combine sink wiring, SwiftUI reconcile, first
    /// paint, GPU shader compilation for the pill's shadow/blur) at app launch.
    ///
    /// We run `show()` for real — same code path the hotkey takes — but at a frame just
    /// below the visible area so the user can't see it, and we never call `startRecording()`
    /// so no audio engine is touched and no mic indicator appears. We hold the panel front
    /// for ~120ms (~7 frames at 60Hz) so CA, GPU shader compilation, and a full commit
    /// cycle all complete before we tear it down with a silent cleanup that bypasses
    /// `stopForce` (which would play the cancel sound cue).
    private func prewarmWindowServerHandshake(panel: NSPanel) {
        guard hostingView != nil else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let savedOrigin = panel.frame.origin
        let prewarmOrigin = NSPoint(x: screenFrame.minX, y: screenFrame.minY - panel.frame.height - 4)

        _ = show()
        // show() repositions the panel based on saved snap; force it off-screen.
        // Guard with `isProgrammaticallyPositioning` so the resulting `windowDidMove`
        // doesn't fire the debounced snap-to-nearest-anchor and overwrite the user's
        // saved snap preference with `.bottom` (which is closest to the prewarm origin).
        isProgrammaticallyPositioning = true
        panel.setFrameOrigin(prewarmOrigin)
        isProgrammaticallyPositioning = false
        // Flip into recording state so SwiftUI body re-evaluates against the recording
        // presentation (where the user will actually arrive on first hotkey hit), forcing
        // CA to commit those layers. We do NOT start the actual recorder.
        viewModel?.state = .recording
        panel.displayIfNeeded()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            // Reuse the prewarmed VM on the first real `show()` instead of
            // teardown+allocation. The Combine sinks on `recorder.$isRecording`
            // / `$isConnecting` are already wired and the SwiftUI view
            // hierarchy has already done its first layout pass — paying for
            // any of that again on the first hotkey press regressed the
            // pill cold-show latency the team had spent commits clawing back.
            self.viewModel?.resetForReuse(targetingProcess: nil)
            panel.orderOut(nil)
            // show() armed the global Escape hotkey; the prewarm panel is hidden
            // again now, so disarm it. Leaving it enabled means a stray Escape while
            // idle reaches cancelRecording() (firing the cancel cue with nothing
            // recording) and globally swallows Escape in other apps. hide() does the
            // same on the real teardown path.
            KeyboardShortcuts.disable(.escape)
            self.isProgrammaticallyPositioning = true
            panel.setFrameOrigin(savedOrigin)
            self.isProgrammaticallyPositioning = false
        }
    }

    /// Constructs the SwiftUI host view eagerly so the first hotkey press doesn't pay
    /// for SwiftUI's first-render compilation, layout, or font smoothing.
    private func prebuildHostingView(in panel: NSPanel) {
        guard hostingView == nil else { return }

        let placeholderViewModel = DictationViewModel()
        let host = DraggableHostingView(rootView: IndicatorWindow(viewModel: placeholderViewModel))
        host.autoresizingMask = [.width, .height]
        host.frame = NSRect(
            origin: .zero,
            size: panel.contentRect(forFrameRect: panel.frame).size
        )
        // Force SwiftUI to evaluate body + lay out at least once so subsequent shows are warm.
        host.layoutSubtreeIfNeeded()
        // Briefly flip into .recording so the SoundBars subview gets its first
        // render + layout pass during prebuild. Without this, the first hotkey
        // press pays a one-frame flash as SoundBars renders for the first time.
        placeholderViewModel.state = .recording
        host.layoutSubtreeIfNeeded()
        placeholderViewModel.state = .idle
        host.layoutSubtreeIfNeeded()
        FontSmoothing.apply(to: host)
        // Drop the placeholder VM's recorder subscriptions immediately. show() always
        // installs a fresh VM, so the placeholder's sinks would otherwise live forever
        // and could flip its state to .recording on first launch before any show().
        placeholderViewModel.cleanup()
        hostingView = host
    }

    func show(
        nearPoint point: NSPoint? = nil,
        insertionTargetProcessIdentifier: pid_t? = nil
    ) -> DictationViewModel {

        KeyboardShortcuts.enable(.escape)

        // VM reuse: if the prewarm path left a fully-initialised VM alive in
        // `.idle`, reuse it rather than allocating + wiring Combine sinks
        // again. Reused VMs go through `resetForReuse` which keeps the
        // recorder subscriptions intact but clears timers + per-session flags.
        let newViewModel: DictationViewModel
        if let existing = viewModel, existing.state == .idle {
            existing.resetForReuse(targetingProcess: insertionTargetProcessIdentifier)
            existing.delegate = self
            newViewModel = existing
        } else {
            // Tear down any non-idle previous VM (rare path — it means a
            // recording is still in flight when a new show() arrives).
            viewModel?.cleanup()
            let fresh = DictationViewModel(
                insertionTargetProcessIdentifier: insertionTargetProcessIdentifier
            )
            fresh.delegate = self
            viewModel = fresh
            newViewModel = fresh
        }

        let panel = makePanelIfNeeded()

        let screen = IndicatorScreenResolver.resolve(preferredPoint: point)
        let windowFrame = panel.frame
        let screenFrame = screen.visibleFrame

        var x: CGFloat
        var y: CGFloat

        if let point = point {
            // Position near cursor
            x = point.x - windowFrame.width / 2
            y = point.y + 20 // 20 points above cursor
        } else {
            let savedSnap = SnapPosition(rawValue: AppPreferences.shared.indicatorSnapPosition) ?? .top
            let target = origin(for: savedSnap, on: screen, panelSize: windowFrame.size)
            x = target.x
            y = target.y
        }

        // Adjust if out of screen bounds
        x = max(screenFrame.minX, min(x, screenFrame.maxX - windowFrame.width))
        y = max(screenFrame.minY, min(y, screenFrame.maxY - windowFrame.height))

        isProgrammaticallyPositioning = true
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        isProgrammaticallyPositioning = false

        // Reuse hosting view across shows: just update its rootView with the new view model.
        // FontSmoothing is applied once at launch in prebuildHostingView; no need to repeat.
        let host: DraggableHostingView<IndicatorWindow>
        let hostIsFresh: Bool
        if let existing = self.hostingView {
            host = existing
            host.rootView = IndicatorWindow(viewModel: newViewModel)
            hostIsFresh = false
        } else {
            host = DraggableHostingView(rootView: IndicatorWindow(viewModel: newViewModel))
            host.autoresizingMask = [.width, .height]
            self.hostingView = host
            hostIsFresh = true
        }
        host.frame = NSRect(
            origin: .zero,
            size: panel.contentRect(forFrameRect: panel.frame).size
        )
        panel.contentView = host
        if hostIsFresh {
            FontSmoothing.apply(to: host)
        }

        panel.orderFrontRegardless()
        return newViewModel
    }

    func stopRecording() {
        viewModel?.startDecoding()
    }

    func stopForce() {
        viewModel?.cancelRecording()
        viewModel?.cleanup()
        hide()
    }

    func hide() {
        KeyboardShortcuts.disable(.escape)

        Task {
            guard let viewModel = self.viewModel else { return }

            // Watchdog: if the hideWithAnimation completion never resumes (panel never
            // appeared, animation lost), force-tear-down after a short window so escape
            // doesn't stay disabled with an orphaned panel.
            let watchdog = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, self.viewModel === viewModel else { return }
                viewModel.cleanup()
                self.window?.orderOut(nil)
                self.viewModel = nil
                NotificationCenter.default.post(name: .indicatorWindowDidHide, object: nil)
            }

            await viewModel.hideWithAnimation()
            watchdog.cancel()
            viewModel.cleanup()

            self.window?.orderOut(nil)
            self.viewModel = nil

            NotificationCenter.default.post(name: .indicatorWindowDidHide, object: nil)
        }
    }

    func didFinishDecoding() {
        hide()
    }

    nonisolated func windowDidMove(_ notification: Notification) {
        // NSWindow delegate notifications are always delivered on the main thread,
        // so it's safe to assume MainActor synchronously here. Crucially, we must
        // read `isProgrammaticallyPositioning` *before* the synchronous code that
        // set it true returns — a `Task { @MainActor in ... }` hop would defer the
        // read past the matching `= false`, letting the prewarm's offscreen
        // `setFrameOrigin` slip through and overwrite the user's saved snap
        // position with `.bottom` (the nearest anchor to the offscreen origin).
        MainActor.assumeIsolated {
            guard !self.isProgrammaticallyPositioning,
                  notification.object as? NSWindow != nil else { return }

            // Debounced snap: if no further moves arrive within the window, the user
            // has released the drag. Snap the pill to the nearest of three vertical anchors.
            self.snapDebounceWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.snapToNearestAnchor()
            }
            self.snapDebounceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    @MainActor
    private func snapToNearestAnchor() {
        guard let panel = window as? NSPanel else { return }
        guard let screen = panel.screen ?? NSScreen.main else { return }

        let screenFrame = screen.visibleFrame
        let windowFrame = panel.frame

        let topY = screenFrame.maxY - windowFrame.height - 4
        let bottomY = screenFrame.minY + 88

        let currentY = windowFrame.origin.y
        let candidates: [(SnapPosition, CGFloat)] = [
            (.top, topY),
            (.bottom, bottomY)
        ]
        let nearest = candidates.min(by: { abs($0.1 - currentY) < abs($1.1 - currentY) }) ?? (.top, topY)
        let targetX = screenFrame.midX - windowFrame.width / 2
        let target = NSPoint(x: targetX, y: nearest.1)

        AppPreferences.shared.indicatorSnapPosition = nearest.0.rawValue

        if abs(target.x - windowFrame.origin.x) < 1 && abs(target.y - currentY) < 1 {
            return
        }

        isProgrammaticallyPositioning = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrameOrigin(target)
        }, completionHandler: { [weak self] in
            // Completion handler is `@Sendable` under Swift 6; hop back to
            // MainActor before touching MainActor-isolated state.
            Task { @MainActor [weak self] in
                self?.isProgrammaticallyPositioning = false
            }
        })
    }

    /// Returns the screen-relative origin matching the user's last snap choice (or `.top` default).
    @MainActor
    private func origin(for snap: SnapPosition, on screen: NSScreen, panelSize: CGSize) -> NSPoint {
        let screenFrame = screen.visibleFrame
        let x = screenFrame.midX - panelSize.width / 2
        switch snap {
        case .top:
            return NSPoint(x: x, y: screenFrame.maxY - panelSize.height - 4)
        case .bottom:
            return NSPoint(x: x, y: screenFrame.minY + 88)
        }
    }

    private func makePanelIfNeeded() -> NSPanel {
        if let panel = window as? NSPanel {
            return panel
        }

        let panel = NSPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: IndicatorWindowLayout.panelWidth,
                height: IndicatorWindowLayout.panelHeight
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isFloatingPanel = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        FloatingPanelPolicy.applyIndicatorPolicy(to: panel)

        self.window = panel
        return panel
    }


}

final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        configureForTransparentPanel()
    }

    @MainActor
    required dynamic init?(coder: NSCoder) {
        super.init(coder: coder)
        configureForTransparentPanel()
    }

    /// Use AppKit's built-in window drag. mouseDownCanMoveWindow=true is enough because
    /// SwiftUI hit-testing routes interactive subview clicks past this view. An explicit
    /// performDrag override on top of this would triple-handle drags and snap the pill to
    /// a different anchor on tiny accidental drags.
    override var mouseDownCanMoveWindow: Bool {
        true
    }

    private func configureForTransparentPanel() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
    }
}
