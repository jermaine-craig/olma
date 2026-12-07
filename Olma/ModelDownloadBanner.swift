import SwiftUI

/// Slim top banner shown in the main app while the speech model isn't ready to
/// use. Two cases:
///   - Downloading / finishing: the user skipped ahead during onboarding so the
///     model is still being fetched + compiled (driven by `ModelDownloadService`).
///   - Warming up: the model files are present but the engine hasn't finished
///     loading — notably Core ML's one-time ANE compile after a macOS update
///     invalidates the cache (see issue #25). Driven by
///     `TranscriptionService.isEngineReady`. A short grace delay keeps a normal
///     fast launch (warm in ~1-2s) from flashing the banner.
/// Renders nothing once the model is ready.
struct ModelDownloadBanner: View {
    @ObservedObject private var downloader = ModelDownloadService.shared
    @ObservedObject private var transcription = TranscriptionService.shared
    @Environment(\.colorScheme) private var colorScheme

    /// Model files present (download done) but the engine isn't warm yet.
    private var isWarming: Bool {
        downloader.phase == .ready && !transcription.isEngineReady
    }

    /// Gated by a grace delay so the banner only appears for a genuinely slow
    /// warm-up (e.g. the post-OS-update ANE recompile), not every launch.
    @State private var warmingVisible = false

    var body: some View {
        Group {
            switch downloader.phase {
            case .downloading:
                banner(text: "Setting up speech model… \(Int(downloader.progress * 100))%",
                       fraction: downloader.progress)
            case .finishing:
                banner(text: "Finishing setup, this can take a moment…", fraction: 0.99)
            case .failed:
                banner(text: "Speech model setup failed. It will retry when you next record.",
                       fraction: nil)
            case .idle, .ready:
                if warmingVisible {
                    banner(text: "Warming up Olma… ready in a moment.",
                           fraction: nil, indeterminate: true)
                } else {
                    EmptyView()
                }
            }
        }
        .task(id: isWarming) {
            // Only surface the warm-up banner if the engine is still cold after a
            // beat. A normal launch warms well inside this window, so it stays
            // silent; a post-update recompile (tens of seconds) shows it.
            guard isWarming else { warmingVisible = false; return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if isWarming { warmingVisible = true }
        }
    }

    @ViewBuilder
    private func banner(text: String, fraction: Double?, indeterminate: Bool = false) -> some View {
        VStack(spacing: 6) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.olmaWarmInk.opacity(0.75))
            if indeterminate {
                ProgressView()
                    .controlSize(.small)
                    .tint(.olmaWarmInk)
            } else if let fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(.olmaWarmInk)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 360)
        .background(
            RoundedRectangle(cornerRadius: GistDesign.Radius.panel, style: .continuous)
                .fill(ThemePalette.windowBackground(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: GistDesign.Radius.panel, style: .continuous)
                        .fill(ThemePalette.cardBackground(colorScheme))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: GistDesign.Radius.panel, style: .continuous)
                .strokeBorder(ThemePalette.cardBorder(colorScheme), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
        .padding(.top, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.easeOut(duration: 0.2), value: downloader.phase)
        .animation(.easeOut(duration: 0.2), value: warmingVisible)
    }
}
