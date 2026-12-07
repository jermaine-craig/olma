#if DEBUG
import AppKit
import SwiftUI

/// DEBUG-only "Fail-State Gallery": a click-through catalogue of every
/// customer-facing pill state, so the failure states we patch can be SEEN
/// exactly as a user sees them.
///
/// Each button drives the **real** floating pill via `IndicatorWindowManager`
/// (`show()` floats it at its saved/home position and returns the view model;
/// it does NOT start the mic), so the pill appears exactly where and how it
/// would if a user had triggered a recording — not an embedded copy.
///
/// Trigger with the launch argument `--fail-state-gallery` (set it in the Xcode
/// scheme under Run > Arguments → "Arguments Passed On Launch"). The runner is
/// dispatched from `AppDelegate.applicationDidFinishLaunching` alongside
/// `PillStateSimulator.runIfRequested()` inside the existing `#if DEBUG` block.
///
/// Strictly `#if DEBUG`: the whole file compiles out of Release. Remove the
/// launch arg — or delete this file — once it's served its purpose.
@MainActor
enum FailStateGallery {
    private static var panel: NSPanel?

    /// Launch-arg trigger. Set in the Xcode scheme under
    /// Run > Arguments → "Arguments Passed On Launch".
    static var isRequested: Bool {
        CommandLine.arguments.contains("--fail-state-gallery")
    }

    static func runIfRequested() {
        guard isRequested else { return }
        // Let launch settle (menu bar + main window up) before we float the controller.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            present()
        }
    }

    private static func present() {
        let width: CGFloat = 320
        let height: CGFloat = 620

        let root = FailStateGalleryView().frame(width: width, height: height)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Fail-State Gallery (DEBUG)"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.contentView = host

        // Park the controller in the top-right corner so it doesn't sit on top of
        // the real pill (which floats at its saved snap position).
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.maxX - width - 40, y: frame.maxY - height - 40))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

/// A buttons-only controller. Each row drives the genuine `IndicatorWindowManager`
/// pill into one state.
private struct FailStateGalleryView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Each button shows the real pill where it appears when triggered. \"Hide pill\" dismisses it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                section("Pill states") {
                    button("Hide pill") { IndicatorWindowManager.shared.hide() }
                    button("Connecting") { drive(.connecting) }
                    button("Recording (meter is flat — no mic)") { drive(.recording) }
                    button("Transcribing") { drive(.transcribing) }
                    button("Transcribing — model warming (#25)") {
                        drive(.transcribing) { $0.modelWarmingDuringDecode = true }
                    }
                    button("Formatting words") {
                        selectMode("dictation"); drive(.formatting)
                    }
                    button("Drafting email (email mode)") {
                        selectMode("email"); drive(.formatting)
                    }
                    button("Decoding") { drive(.decoding) }
                    button("Busy — One moment") { drive(.busy) }
                    button("Too short") { drive(.tooShort) }
                    button("No speech detected") { drive(.noSpeech) }
                }

                section("Failure states") {
                    button("Transcription failed") { drive(.failed) }
                    button("Save failed (#29)") { drive(.saveFailed) }
                    button("Paste failed (#30)") { drive(.pasteFailed) }
                }

                section("Done variants") {
                    button("Done — plain") { drive(.done) }
                    button("Done — copied to clipboard (no AX)") {
                        drive(.done) { $0.lastInsertSkippedAccessibility = true }
                    }
                    button("Done — translate skipped") {
                        drive(.done) { $0.lastTranslateSkipped = true }
                    }
                    button("Done — rewrite skipped") {
                        drive(.done) { $0.lastRewriteSkipped = true }
                    }
                }
            }
            .padding(20)
        }
    }

    // MARK: - Driving the real pill

    /// Float the genuine pill at its saved/home position and drive it into `state`.
    /// Resetting the live VM to `.idle` first lets `show()` reuse it (no teardown
    /// flicker); the notice flags are cleared so a previous button doesn't bleed
    /// through, then the optional closure sets what this state needs. We never call
    /// `startRecording`/`startDecoding`, so the pill holds the state for inspection
    /// instead of auto-dismissing.
    private func drive(_ state: RecordingState, _ configure: ((DictationViewModel) -> Void)? = nil) {
        let manager = IndicatorWindowManager.shared
        // Float the real pill freshly at .idle (narrow), then apply the target state
        // on the NEXT runloop tick. The pill's width-morph is driven by
        // `onChange(of: viewModel.state)` / `onAppear`; setting the state synchronously
        // here happens before the just-mounted view observes it, so the width stays
        // clamped at the idle size and wider states (transcribing / failed / saveFailed
        // / pasteFailed / noSpeech) render crushed and truncated. Deferring one tick
        // lets the live view see the real .idle -> state change and size correctly.
        manager.viewModel?.state = .idle
        let vm = manager.show()
        vm.isVisible = true
        DispatchQueue.main.async {
            vm.lastInsertSkippedAccessibility = false
            vm.lastInsertFailed = false
            vm.lastRewriteSkipped = false
            vm.lastTranslateSkipped = false
            vm.modelWarmingDuringDecode = false
            configure?(vm)
            vm.state = state
        }
    }

    private func selectMode(_ key: String) {
        ModeStore.shared.selectMode(key)
    }

    // MARK: - Layout helpers

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content()
        }
    }

    private func button(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
        .buttonStyle(.bordered)
    }
}
#endif
