#if DEBUG
import AppKit
import SwiftUI

/// DEBUG-only harness for tuning the recording pill's transition styling.
///
/// Trigger with `dev_config.json` `"simulatePillStates": true` → the full cycle
/// (recording → transcribing → formatting), for tuning transition styling.
///
/// Shows BOTH pill styles (default + minimal) stacked one above the other in
/// a dedicated panel. Sound cues are intentionally muted — they're noise while
/// debugging.
///
/// Drives one shared `DictationViewModel.state` directly (the non-initial-entry
/// path, so state-change animations apply). It does NOT touch the production
/// `IndicatorWindowManager` panel. Remove the flag — or delete this file — once
/// the design is dialled in.
@MainActor
enum PillStateSimulator {
    private static var task: Task<Void, Never>?
    private static var panel: NSPanel?
    private static var viewModel: DictationViewModel?

    static func runIfRequested() {
        guard DevConfig.shared.simulatePillStates == true else { return }
        start()
    }

    private static func start() {
        task?.cancel()
        task = Task { @MainActor in
            // Let launch settle before we put the panel up.
            try? await Task.sleep(nanoseconds: 900_000_000)

            let vm = DictationViewModel()
            viewModel = vm
            showStackedPanel(vm: vm)
            vm.isVisible = true

            // Keep the live mic running so the recording state's meter still
            // reacts to real speech; cycle the states so the transitions can be
            // reviewed. Start the recorder off the main actor, like the real path,
            // snapshotting the main-written UI state first (issues #44/#41).
            let recorder = AudioRecorder.shared
            let canRec = recorder.canRecord
            let wasRec = recorder.isRecording
            let wasConn = recorder.isConnecting
            let activeMic = MicrophoneService.shared.getActiveMicrophone()
            Task.detached {
                recorder.startRecording(canRecord: canRec, wasRecording: wasRec, wasConnecting: wasConn, activeMic: activeMic)
            }

            // Dwell times roughly mirror a short real session; tweak freely.
            while !Task.isCancelled {
                vm.state = .recording
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                if Task.isCancelled { break }

                vm.state = .transcribing
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if Task.isCancelled { break }

                vm.state = .formatting
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }

                // A short breath, then loop back to recording.
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }

    /// A borderless panel hosting both pill styles stacked, both driven by `vm`.
    private static func showStackedPanel(vm: DictationViewModel) {
        let gap: CGFloat = 28
        let width = IndicatorWindowLayout.panelWidth
        let height = IndicatorWindowLayout.panelHeight * 2 + gap

        let stack = VStack(spacing: gap) {
            IndicatorWindow(viewModel: vm, styleOverride: "default")
            IndicatorWindow(viewModel: vm, styleOverride: "minimal")
        }
        .frame(width: width, height: height)

        let host = NSHostingView(rootView: stack)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = host

        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: frame.midX - width / 2,
                y: frame.maxY - height - 40
            ))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }
}
#endif
