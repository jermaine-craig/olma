import AppKit
import SwiftUI

private extension Color {
    init(hexValue: String) {
        let scanner = Scanner(string: hexValue)
        var value: UInt64 = 0
        scanner.scanHexInt64(&value)

        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

struct OlmaRecorderPill: View {
    enum Presentation {
        case idle(prompt: String, shortcut: String)
        case recording(mode: String, modeIconName: String?, hint: String, finishKey: String, cancelKey: String)
        case processing(title: String, hint: String)
        case done(title: String, hint: String, closeKey: String)
    }

    let presentation: Presentation
    var width: CGFloat? = nil
    var height: CGFloat = 52
    var backgroundOpacity: Double = 0.50
    var useMaterialBackground: Bool = false
    var castsShadow: Bool = true
    var action: (() -> Void)? = nil
    var onDone: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    /// When set, the `.done` state shows an actionable "Grant access" button
    /// (used when a paste was skipped because Accessibility isn't granted).
    var onGrantAccessibility: (() -> Void)? = nil
    /// Forces a specific pill style ("default" / "minimal") regardless of the
    /// user's saved preference. `nil` = use the saved preference. Used by the
    /// DEBUG pill simulator to render both styles at once.
    var styleOverride: String? = nil

    @ObservedObject private var modeStore = ModeStore.shared
    /// `recorder` is a plain reference, *not* `@ObservedObject`. Observation
    /// happens inside `RecorderVolumeMeter` / `LiveWaveformLine` where it
    /// actually matters. Subscribing here would re-evaluate the entire pill
    /// body (VisualEffectBlur, mode chip, action labels, compositing group)
    /// at the 20 Hz `audioLevel` cadence during every recording.
    private let recorder = AudioRecorder.shared
    @AppStorage("recorderPillStyle") private var pillStyleRaw: String = "default"
    @State private var isModeMenuPresented = false
    /// Set only by the snapshot harness. When true the pill's blur backdrop
    /// collapses to a deterministic fill so snapshots don't drift on vibrancy.
    @Environment(\.isSnapshotRendering) private var isSnapshotRendering

    private var showsVolumeMeter: Bool {
        if case .recording = presentation { return true }
        return false
    }

    /// Staged transition: outgoing content fades out immediately (0.16s), then the
    /// container resizes (delayed 0.16s — see `morphAnimation` in IndicatorWindow),
    /// then incoming content fades in only after the resize settles (delay 0.56s =
    /// 0.16 fade-out + 0.4 resize). Reads as out → resize → in.
    private var contentTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.56)),
            removal: .opacity.animation(.easeOut(duration: 0.16))
        )
    }

    private var isMinimalRecording: Bool {
        guard (styleOverride ?? pillStyleRaw) == "minimal" else { return false }
        if case .recording = presentation { return true }
        return false
    }

    var body: some View {
        Group {
            if isMinimalRecording {
                minimalPillContent
            } else {
                pillContent
            }
        }
            .background {
                ZStack {
                    pillBackdrop
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.olmaWarmCream.opacity(0.72))
                }
                .modifier(RecorderPillShadowModifier(isEnabled: castsShadow))
            }
            .compositingGroup()
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if let action {
                    Button { action() } label: { Color.clear }
                        .buttonStyle(OlmaButtonStyle())
                }
            }
    }

    /// The pill's translucent backdrop. In production this is a live
    /// `NSVisualEffectView` blur. Under snapshot rendering it collapses to a
    /// deterministic opaque brand fill, because vibrancy can't be reproduced by
    /// `ImageRenderer`/offscreen hosting and drifts across machines and macOS
    /// versions — which made the pill snapshots fail on every environment change
    /// even when nothing about the pill changed. The flag defaults off, so the
    /// shipping pill is unaffected.
    @ViewBuilder
    private var pillBackdrop: some View {
        if isSnapshotRendering {
            Color.olmaWarmCream
        } else {
            VisualEffectBlur(material: .popover, blendingMode: .behindWindow)
        }
    }

    private var pillContent: some View {
        ZStack {
            // Holds the (morphing) frame stable while the content layer above
            // crossfades, so the container width animates independently of content.
            Color.clear

            recordingAwareContent
                .padding(.leading, 18)
                .padding(.trailing, 16)
                .id(contentIdentity)
                .transition(contentTransition)
        }
        .frame(width: width, height: height)
        .fixedSize(horizontal: width == nil, vertical: false)
    }

    /// While recording, centre the brand-mark volume meter (the logo mask that
    /// fills black with the mic level) in the middle of the pill, over the
    /// content row (mode chip left, actions right, logo in the centre).
    @ViewBuilder
    private var recordingAwareContent: some View {
        if showsVolumeMeter {
            ZStack {
                contentRow
                MinimalVolumeLogo(recorder: recorder, size: 27)
            }
        } else {
            contentRow
        }
    }

    /// Each presentation's content is rendered as its own layer (keyed by
    /// `contentIdentity`) so it crossfades *in place* during a state change
    /// rather than reflowing/sliding inside the morphing container — recording
    /// lays out spread (chip left, actions right) while processing centres a
    /// single label, so a shared reflowing row would slide the words.
    private var contentRow: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                if let modeTitle {
                    modeChip(title: modeTitle, iconAsset: modeIconAsset)

                    Rectangle()
                        .fill(Color.olmaWarmInk.opacity(0.12))
                        .frame(width: 1, height: 16)
                }

                HStack(spacing: 10) {
                    if let primaryText {
                        Text(primaryText)
                            .foregroundColor(.olmaWarmInk.opacity(0.65))
                    }

                    if !secondaryText.isEmpty {
                        Text(secondaryText)
                            .foregroundColor(.olmaWarmInk.opacity(0.7))
                    }
                }
                .font(.system(size: 14, weight: .regular))
                .lineLimit(1)
            }

            if hasActions {
                Spacer(minLength: 24)
                actionButtons
            }
        }
    }

    /// Identity of the current content *layout family*. Distinct values crossfade;
    /// states that share a value (e.g. transcribing ↔ formatting, both
    /// `.processing`) keep the same centred layer and just morph the text in place.
    private var contentIdentity: Int {
        switch presentation {
        case .idle: return 0
        case .recording: return 1
        case .processing: return 2
        case .done: return 3
        }
    }

    private var minimalPillContent: some View {
        MinimalVolumeLogo(recorder: recorder, size: 27)
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
                if onDone != nil { onDone?() }
            }
            // The minimal pill only renders while recording, and its tap finishes
            // the recording. Keep the gesture for the mouse (this is a latency
            // sensitive render path) and add a VoiceOver-activatable button on top.
            .accessibilityElement()
            .accessibilityLabel("Stop recording")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if onDone != nil { onDone?() }
            }
    }

    @ViewBuilder
    private func modeChip(title: String, iconAsset: String?) -> some View {
        if onDone != nil {
            Button {
                isModeMenuPresented.toggle()
            } label: {
                OlmaRecorderModeChipLabel(title: title, iconAsset: iconAsset, caretOpacity: 0.25)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OlmaButtonStyle())
            .fixedSize()
            .popover(isPresented: $isModeMenuPresented, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(modeStore.modes) { mode in
                        Button {
                            modeStore.selectMode(mode.key)
                            isModeMenuPresented = false
                        } label: {
                            HStack(spacing: 12) {
                                Text(mode.name)
                                    .foregroundColor(.olmaWarmInk)

                                Spacer(minLength: 16)

                                if mode.key == modeStore.selectedModeKey {
                                    OlmaCheck(color: .olmaWarmInk, size: 12)
                                }
                            }
                            .font(.system(size: 13, weight: .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(OlmaButtonStyle())
                    }
                }
                .frame(minWidth: 160)
                .padding(.vertical, 8)
            }
        } else {
            OlmaRecorderModeChipLabel(title: title, iconAsset: iconAsset)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch presentation {
        case .recording(_, _, _, let finishKey, let cancelKey):
            HStack(spacing: 12) {
                Button { onDone?() } label: {
                    OlmaRecorderActionLabel(title: "Done", key: finishKey)
                }
                .buttonStyle(PillActionButtonStyle())

                Rectangle()
                    .fill(Color.olmaWarmInk.opacity(0.12))
                    .frame(width: 1, height: 16)

                Button { onCancel?() } label: {
                    OlmaRecorderActionLabel(title: "Cancel", key: cancelKey)
                }
                .buttonStyle(PillActionButtonStyle())
            }
        case .done(_, _, let closeKey):
            HStack(spacing: 12) {
                if let onGrantAccessibility {
                    Button { onGrantAccessibility() } label: {
                        OlmaRecorderActionLabel(title: "Grant access")
                    }
                    .buttonStyle(PillActionButtonStyle())

                    Rectangle()
                        .fill(Color.olmaWarmInk.opacity(0.12))
                        .frame(width: 1, height: 16)
                }

                Button { onClose?() } label: {
                    OlmaRecorderActionLabel(title: "Close", key: closeKey)
                }
                .buttonStyle(PillActionButtonStyle())
            }
        case .idle(_, let shortcut) where !shortcut.isEmpty:
            OlmaRecorderActionLabel(title: "or", key: shortcut)
        default:
            EmptyView()
        }
    }

    private var hasActions: Bool {
        switch presentation {
        case .idle(_, let shortcut): return !shortcut.isEmpty
        case .recording: return true
        case .done: return true
        case .processing: return false
        }
    }

    private var modeTitle: String? {
        switch presentation {
        case .idle:
            return ModeStore.shared.selectedMode.name
        case .recording(let mode, _, _, _, _):
            return mode
        case .processing, .done:
            return nil
        }
    }

    private var modeIconAsset: String? {
        switch presentation {
        case .idle:
            return iconAsset(forKey: ModeStore.shared.selectedModeKey)
        case .recording(_, let icon, _, _, _):
            return icon
        case .processing, .done:
            return nil
        }
    }

    private func iconAsset(forKey key: String) -> String {
        switch key {
        case "dictation": return "OlmaIconHome"
        case "email": return "OlmaIconEmail"
        default: return "OlmaIconSquare"
        }
    }

    private var primaryText: String? {
        switch presentation {
        case .idle:
            nil
        case .recording:
            "Listening"
        case .processing(let title, _), .done(let title, _, _):
            title
        }
    }

    private var secondaryText: String {
        switch presentation {
        case .idle(let prompt, _):
            prompt
        case .recording(_, _, let hint, _, _):
            hint
        case .processing(_, let hint):
            hint
        case .done(_, let hint, _):
            hint
        }
    }
}

/// The minimal-pill brand mark used as a volume mask: a faint base logo that
/// fills with black smoothly from the bottom as the mic level rises (a single
/// continuous band, not discrete rows). The black is clipped to the logo shape,
/// and the height eases between the 20 Hz level samples so it glides.
private struct MinimalVolumeLogo: View {
    @ObservedObject var recorder: AudioRecorder
    var size: CGFloat = 27
    private let noiseGate: CGFloat = 0.03

    private func shaped(_ raw: CGFloat) -> CGFloat {
        let gated = max(0, (raw - noiseGate) / (1 - noiseGate))
        return min(1, pow(gated, 0.6) * 5.0)
    }

    /// A single black band rising from the bottom, its height proportional to
    /// the level — a smooth, continuous fill.
    private func fill(level: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Rectangle()
                .fill(Color.olmaWarmInk)
                .frame(width: size, height: size * level)
        }
        .frame(width: size, height: size)
    }

    var body: some View {
        ZStack {
            // Faint base logo, always visible behind the fill.
            OlmaBrandRing(size: size, color: .olmaWarmInk.opacity(0.22))

            // Smooth black fill, clipped to the logo shape, driven by the live mic.
            fill(level: shaped(CGFloat(min(1, max(0, recorder.audioLevel)))))
                .mask(
                    Image("OlmaBrandRing")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                )
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.12), value: recorder.audioLevel)
    }
}

private struct OlmaBrandRing: View {
    var size: CGFloat = 22
    var color: Color = .olmaWarmInk

    var body: some View {
        Image("OlmaBrandRing")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct RecorderPillShadowModifier: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .shadow(color: Color(hexValue: "0A0D12").opacity(0.18), radius: 3, x: 0, y: 2)
                .shadow(color: Color(hexValue: "0A0D12").opacity(0.14), radius: 8, x: 0, y: 4)
                .shadow(color: Color(hexValue: "0A0D12").opacity(0.20), radius: 16, x: 0, y: 8)
        } else {
            content
        }
    }
}

private struct PillActionButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.55 : (isHovered ? 1.25 : 1.0))
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
                if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
    }
}


private struct OlmaRecorderModeChipLabel: View {
    let title: String
    var iconAsset: String? = nil
    var caretOpacity: Double = 0.25

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
                .foregroundColor(.olmaWarmInk)
                .padding(.trailing, 8)

            DropdownCaret(color: .olmaWarmInk)
                .opacity(caretOpacity)
                .padding(.top, 2)
        }
        .font(.system(size: 14, weight: .regular))
        .lineLimit(1)
    }
}

private struct OlmaRecorderOrb: View {
    var body: some View {
        Image("OlmaGradientBackground")
            .resizable()
            .scaledToFill()
            .frame(width: 36, height: 36)
            .clipShape(Circle())
            .overlay {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.62),
                                Color.white.opacity(0.04),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .blendMode(.screen)
            }
    }
}

private struct OlmaRecorderActionLabel: View {
    let title: String
    /// Optional key-cap hint. Nil renders a plain, mouse-only label with no key
    /// chip — used for affordances that aren't bound to a keystroke.
    var key: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundColor(.olmaWarmInk.opacity(0.65))

            if let key {
                Text(key)
                    .foregroundColor(.olmaWarmInk.opacity(0.65))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(
                        Color.black.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }
        }
        .font(.system(size: 14, weight: .regular))
        .lineLimit(1)
    }
}

extension Color {
    /// A colour that resolves per the app's effective appearance (Aqua vs Dark
    /// Aqua), so brand colours follow the System / Light / Dark setting.
    static func olmaAdaptive(
        light: (CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    /// Near-white surface (dark card in dark mode).
    static let olmaWarmWhite = olmaAdaptive(
        light: (0.992, 0.992, 0.988), dark: (0.133, 0.133, 0.133))
    /// Warm cream for the floating pill's background (dark surface in dark mode).
    static let olmaWarmCream = olmaAdaptive(
        light: (250.0 / 255.0, 250.0 / 255.0, 249.0 / 255.0),
        dark: (38.0 / 255.0, 38.0 / 255.0, 38.0 / 255.0))
    /// Warm ink — primary text/icon colour (off-white in dark mode).
    static let olmaWarmInk = olmaAdaptive(
        light: (41.0 / 255.0, 37.0 / 255.0, 36.0 / 255.0), dark: (0.85, 0.85, 0.85))
    /// Mid grey for secondary content (lighter grey in dark mode).
    static let olmaWarmMid = olmaAdaptive(
        light: (110.0 / 255.0, 105.0 / 255.0, 100.0 / 255.0), dark: (0.64, 0.64, 0.64))
}

private struct SnapshotRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True only inside the snapshot test harness. Views substitute deterministic
    /// constants for `NSViewRepresentable`-backed effects (the pill's
    /// `VisualEffectBlur`) so offscreen rendering is byte-stable across machines
    /// and macOS versions. Never set in the shipping app.
    var isSnapshotRendering: Bool {
        get { self[SnapshotRenderingKey.self] }
        set { self[SnapshotRenderingKey.self] = newValue }
    }
}

private struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
    }
}
