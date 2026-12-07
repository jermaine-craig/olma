import AppKit
import Combine
import AVFoundation
import KeyboardShortcuts
import SwiftUI

private extension Color {
    init(hex: String) {
        let scanner = Scanner(string: hex)
        var value: UInt64 = 0
        scanner.scanHexInt64(&value)

        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}

enum IndicatorWindowLayout {
    static let panelWidth: CGFloat = 600
    static let panelHeight: CGFloat = 120
    static let pillHeight: CGFloat = 52
    static let pillTopInset: CGFloat = 20
    static let pillCornerRadius: CGFloat = 18

    static func pillWidth(
        for state: RecordingState,
        isMinimal: Bool = AppPreferences.shared.recorderPillStyle == "minimal"
    ) -> CGFloat {
        switch state {
        case .recording:
            return isMinimal ? 72 : 540
        case .transcribing:
            // Must fit the longest transcribing label, which is now the model-warm
            // form with an elapsed counter ("Warming up Olma… 59s"), not the plain
            // "Transcribing your speech". Widen so the counter never truncates.
            return 256
        case .formatting, .decoding:
            return 202
        case .connecting:
            return 172
        case .done:
            return 188
        case .busy:
            return 172
        case .tooShort:
            return 204
        case .noSpeech:
            return 214
        case .failed:
            return 236
        case .saveFailed:
            // "Couldn't save to History" is a touch longer than the `.failed` copy.
            return 252
        case .pasteFailed:
            // "Couldn't paste" + "Saved to History" hint — same footprint as the
            // other two-line error states.
            return 236
        case .idle:
            return 210
        }
    }
}

struct RecordingIndicator: View {
    let isBlinking: Bool

    var body: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [
                        Color.red.opacity(0.8),
                        Color.red
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 8, height: 8)
            .shadow(color: .red.opacity(0.5), radius: 4)
            .opacity(isBlinking ? 0.3 : 1.0)
            .animation(.easeInOut(duration: 0.4), value: isBlinking)
    }
}

struct LiveWaveformLine: View {
    @ObservedObject var recorder: AudioRecorder
    var color: Color = .red
    var sampleCount: Int = 34
    var lineWidth: CGFloat = 1.6

    @State private var samples: [Float] = Array(repeating: 0.03, count: 34)

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let width = geometry.size.width
            let step = sampleCount > 1 ? width / CGFloat(sampleCount - 1) : width

            Path { path in
                for index in samples.indices {
                    let sample = CGFloat(samples[index])
                    let x = CGFloat(index) * step
                    let wave = sin(CGFloat(index) * 0.85) * sample * height * 0.42
                    let y = height / 2 - wave

                    if index == samples.startIndex {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(
                LinearGradient(
                    colors: [color.opacity(0.3), color, color.opacity(0.3)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
            .shadow(color: color.opacity(0.35), radius: 4)
        }
        .onReceive(recorder.$audioLevel) { level in
            var updated = samples
            if updated.count != sampleCount {
                updated = Array(repeating: 0.03, count: sampleCount)
            }

            updated.removeFirst()
            updated.append(max(0.03, level))

            withAnimation(.linear(duration: 0.035)) {
                samples = updated
            }
        }
        .accessibilityHidden(true)
    }
}

struct IndicatorWindow: View {
    @ObservedObject var viewModel: DictationViewModel
    /// Forces a pill style ("default"/"minimal") regardless of the saved
    /// preference. `nil` = use the saved preference. Used by the DEBUG simulator
    /// to render both styles at once.
    var styleOverride: String? = nil
    @AppStorage("recorderPillStyle") private var pillStyleRaw: String = "default"
    @State private var displayedPillWidth: CGFloat = IndicatorWindowLayout.pillWidth(for: .idle)

    private var isMinimalStyle: Bool {
        (styleOverride ?? pillStyleRaw) == "minimal"
    }

    private var indicatorPillWidth: CGFloat {
        _ = pillStyleRaw // bind so width recomputes on style change
        // The accessibility-skipped `.done` state carries an extra "Grant access"
        // action, so it needs more room than a plain "Done".
        if viewModel.state == .done && viewModel.lastInsertSkippedAccessibility {
            return 412
        }
        return IndicatorWindowLayout.pillWidth(for: viewModel.state, isMinimal: isMinimalStyle)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private var viewModelIdentity: ObjectIdentifier {
        ObjectIdentifier(viewModel)
    }

    /// No-bounce width morph, staged AFTER the content has faded out. The 0.16s
    /// delay matches the content's fade-out (see `contentTransition` in
    /// `OlmaRecorderPill`), so the sequence reads: content out → container
    /// resizes (empty) → new content in. Suppressed while the pill is hidden so
    /// the cross-session VM swap snaps instead of sliding.
    private var morphAnimation: Animation? {
        viewModel.isVisible ? .smooth(duration: 0.4).delay(0.16) : nil
    }

    private var primaryText: String {
        switch viewModel.state {
        case .connecting: return "Connecting"
        case .recording: return "Listening"
        case .transcribing:
            // If transcription began before the engine warmed (e.g. the one-time
            // ANE compile after a macOS update), say so rather than show a
            // misleading multi-second "Transcribing". A long warm-up appends elapsed
            // seconds (e.g. "Warming up Olma… 12s") so it never looks stuck. See #25.
            if viewModel.modelWarmingDuringDecode {
                return viewModel.warmingElapsedLabel.map { "Warming up Olma… \($0)" } ?? "Warming up Olma…"
            }
            return "Transcribing your speech"
        case .formatting, .decoding:
            return ModeStore.shared.selectedMode.type == "email" ? "Drafting email" : "Formatting words"
        case .done:
            // Surfaces silent failures so the user knows what actually
            // happened: paste skipped (no AX trust) or the rewrite step threw /
            // was unavailable. AX hint wins if both are set since the text on
            // clipboard is the user's immediate concern.
            if viewModel.lastInsertSkippedAccessibility {
                return "Copied to clipboard"
            } else if viewModel.lastTranslateSkipped {
                return "Translate skipped"
            } else if viewModel.lastRewriteSkipped {
                return "Rewrite skipped"
            } else {
                return "Done"
            }
        case .busy: return "One moment"
        case .tooShort: return "Too short, hold to record"
        case .noSpeech: return "No speech detected"
        case .failed: return "Transcription failed"
        case .saveFailed: return "Couldn't save to History"
        case .pasteFailed: return "Couldn't paste"
        case .idle: return ""
        }
    }

    private var secondaryText: String {
        switch viewModel.state {
        case .done where viewModel.lastInsertSkippedAccessibility:
            // The "Grant access" action button conveys the fix; keep the hint
            // empty so the (wider) pill doesn't overflow.
            return ""
        case .done where viewModel.lastRewriteSkipped:
            // Rewriting runs on-device (Apple Intelligence), so a skip means the
            // model couldn't run (ineligible Mac, AI off, or still warming) — not
            // a provider-key / network issue as the old copy implied.
            return "Pasted raw, rewrite unavailable"
        case .failed:
            return "Try recording again"
        case .saveFailed:
            // The text WAS pasted — reassure the user their words aren't lost, the
            // recording just didn't make it into History (likely a full disk).
            return "Your text was still pasted"
        case .pasteFailed:
            // The paste didn't land, but the row saved first — point the user to
            // History (Copy button) so they can recover the text.
            return "Saved to History"
        default:
            return ""
        }
    }

    /// A spoken summary of the pill's current state for VoiceOver, e.g.
    /// "Listening" or "Done. Pasted raw, rewrite unavailable". Reuses the visible
    /// pill copy so the two never drift.
    private var pillAccessibilityLabel: String {
        let primary = primaryText
        guard !primary.isEmpty else { return "Olma" }
        let secondary = secondaryText
        return secondary.isEmpty ? primary : "\(primary). \(secondary)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: IndicatorWindowLayout.pillTopInset)

            ZStack {
                RecorderPillLayerShadow(cornerRadius: IndicatorWindowLayout.pillCornerRadius)
                    .allowsHitTesting(false)
                    .frame(width: displayedPillWidth, height: IndicatorWindowLayout.pillHeight)

                OlmaRecorderPill(
                    presentation: recorderPresentation,
                    width: displayedPillWidth,
                    height: IndicatorWindowLayout.pillHeight,
                    backgroundOpacity: 1.0,
                    castsShadow: false,
                    onDone: viewModel.state == .recording ? { viewModel.startDecoding() } : nil,
                    onCancel: viewModel.state == .recording ? { IndicatorWindowManager.shared.stopForce() } : nil,
                    onClose: viewModel.state == .done ? { IndicatorWindowManager.shared.stopForce() } : nil,
                    onGrantAccessibility: (viewModel.state == .done && viewModel.lastInsertSkippedAccessibility)
                        ? { Self.openAccessibilitySettings(); IndicatorWindowManager.shared.stopForce() } : nil,
                    styleOverride: styleOverride
                )
            }
            .frame(width: displayedPillWidth, height: IndicatorWindowLayout.pillHeight)
            .scaleEffect(viewModel.isVisible ? 1 : 0.96)
            .opacity(viewModel.isVisible ? 1 : 0)
            .frame(
                width: IndicatorWindowLayout.panelWidth,
                height: IndicatorWindowLayout.pillHeight,
                alignment: .center
            )

            Spacer(minLength: 0)
        }
        .frame(width: IndicatorWindowLayout.panelWidth, height: IndicatorWindowLayout.panelHeight)
        .animation(.spring(response: 0.12, dampingFraction: 0.92), value: viewModel.isVisible)
        // In-session state changes morph fluidly via `morphAnimation` on the pill
        // above (one pill whose width + content transition, not a new pill per
        // state). It's gated on `isVisible` so the cross-VM swap between sessions
        // (previous VM's terminal state → new session's state) snaps while hidden
        // instead of sliding — the regression a blanket width animation used to
        // cause (a right-to-left content slide in minimal pill style).
        .olmaFontSmoothing()
        .onAppear {
            syncDisplayedPillWidth(animated: false)
            viewModel.isVisible = true
            PillLatencyTracker.shared.markAppeared()
        }
        .onChange(of: viewModel.state) { oldState, _ in
            let shouldMorphWidth = viewModel.isVisible && oldState != .idle
            syncDisplayedPillWidth(animated: shouldMorphWidth)
        }
        .onChange(of: viewModelIdentity) { _, _ in
            syncDisplayedPillWidth(animated: false)
        }
        .onChange(of: pillStyleRaw) { _, _ in
            syncDisplayedPillWidth(animated: viewModel.isVisible)
        }
        .onChange(of: viewModel.isVisible) { _, isVisible in
            if !isVisible {
                syncDisplayedPillWidth(animated: false)
            }
        }
        // Group the pill into one element that announces the current state, while
        // keeping the Done/Cancel buttons individually reachable inside it. This is
        // accessibility-only and does not touch the render or measurement path.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pillAccessibilityLabel)
    }

    private func syncDisplayedPillWidth(animated: Bool) {
        let targetWidth = indicatorPillWidth
        guard abs(displayedPillWidth - targetWidth) > 0.5 else { return }

        if animated, let morphAnimation {
            withAnimation(morphAnimation) {
                displayedPillWidth = targetWidth
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                displayedPillWidth = targetWidth
            }
        }
    }

    private func iconAsset(forKey key: String) -> String {
        switch key {
        case "dictation": return "OlmaIconHome"
        case "email": return "OlmaIconEmail"
        default: return "OlmaIconSquare"
        }
    }

    private var triggerKeyDisplay: String {
        let modifierKey = ModifierKey(rawValue: AppPreferences.shared.modifierOnlyHotkey) ?? .none
        if modifierKey != .none {
            return modifierKey.shortSymbol
        } else if let shortcut = KeyboardShortcuts.getShortcut(for: .toggleRecord) {
            return shortcut.description
        }
        return "⌥S"
    }

    private var recorderPresentation: OlmaRecorderPill.Presentation {
        switch viewModel.state {
        case .recording:
            .recording(
                mode: ModeStore.shared.selectedMode.name,
                modeIconName: iconAsset(forKey: ModeStore.shared.selectedModeKey),
                hint: secondaryText,
                finishKey: triggerKeyDisplay,
                cancelKey: "esc"
            )
        case .transcribing, .connecting:
            .processing(title: primaryText, hint: secondaryText)
        case .formatting, .decoding:
            .processing(title: primaryText, hint: secondaryText)
        case .done:
            .done(title: primaryText, hint: secondaryText, closeKey: "esc")
        case .busy:
            .processing(title: primaryText, hint: secondaryText)
        case .tooShort:
            .processing(title: primaryText, hint: secondaryText)
        case .noSpeech:
            .processing(title: primaryText, hint: secondaryText)
        case .failed:
            .processing(title: primaryText, hint: secondaryText)
        case .saveFailed:
            .processing(title: primaryText, hint: secondaryText)
        case .pasteFailed:
            .processing(title: primaryText, hint: secondaryText)
        case .idle:
            .processing(title: "", hint: "")
        }
    }
}

private struct RecorderPillLayerShadow: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> PillShadowView {
        let view = PillShadowView()
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ nsView: PillShadowView, context: Context) {
        nsView.cornerRadius = cornerRadius
    }
}

private final class PillShadowView: NSView {
    var cornerRadius: CGFloat = 18 {
        didSet {
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayer()
    }

    private func setupLayer() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor(red: 10 / 255, green: 13 / 255, blue: 18 / 255, alpha: 1).cgColor
        layer?.shadowOpacity = 0.12
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: 5)
        layer?.shouldRasterize = true
        layer?.rasterizationScale = NSScreen.main?.backingScaleFactor ?? 2
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
    }
}

private struct RecorderOrb: View {
    var body: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        Color(hex: "FFE2CD"),
                        Color(hex: "FF866D"),
                        Color(hex: "F75558")
                    ],
                    center: UnitPoint(x: 0.28, y: 0.24),
                    startRadius: 2,
                    endRadius: 38
                )
            )
            .overlay {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.58),
                                Color.white.opacity(0.04),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .blendMode(.screen)
            }
            .frame(width: 36, height: 36)
    }
}

private struct ModeChip: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundColor(Color(hex: "FDFDFC"))
            DropdownCaret(color: Color(hex: "FDFDFC").opacity(0.7))
                .padding(.top, 2)
        }
        .font(.system(size: 14, weight: .medium))
        .lineLimit(1)
    }
}

private struct RecorderActions: View {
    let state: RecordingState

    var body: some View {
        HStack(spacing: 8) {
            if state == .recording {
                ActionLabel(title: "Done", key: "⌘C")
                ActionLabel(title: "Cancel", key: "esc")
            } else {
                ActionLabel(title: "Close", key: "esc")
            }
        }
    }
}

private struct ActionLabel: View {
    let title: String
    let key: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundColor(Color(hex: "FDFDFC"))
            Text(key)
                .foregroundColor(Color(hex: "FDFDFC").opacity(0.7))
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color(hex: "F5F5F4").opacity(0.1), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .font(.system(size: 14, weight: .medium))
        .lineLimit(1)
    }
}
