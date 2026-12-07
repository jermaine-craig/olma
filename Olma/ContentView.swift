import AVFoundation
import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI

@MainActor
enum RecordingGuardrails {
    static let maxRecordingDuration: TimeInterval = 10 * 60
}

@MainActor
class ContentViewModel: ObservableObject {
    // Plain references to reference-type singletons. Wrapping these as
    // `@Published` was misleading — `@Published` only fires when the property
    // itself is reassigned (which never happens), so SwiftUI never observed
    // internal mutations of `recorder.isRecording` / `transcriptionService.isTranscribing`
    // through these. Views that need those updates observe the singletons
    // directly with their own `@ObservedObject`/`@StateObject`.
    let recorder: AudioRecorder = .shared
    let transcriptionService = TranscriptionService.shared
    let recordingStore = RecordingStore.shared
    let microphoneService = MicrophoneService.shared

    @Published var recordings: [Recording] = []
    @Published var isLoadingMore = false
    @Published var canLoadMore = true
    @Published var hasLoadedRecordings = false

    /// Recording ids whose re-transcription is currently running, to ignore
    /// re-entrant "Try again" taps. The in-progress UI keys off the row's
    /// `.transcribing` status, not this set.
    @Published private(set) var retryingIDs: Set<UUID> = []

    private var currentPage = 0
    private let pageSize = 100

    init() {}

    func loadInitialData() {
        currentPage = 0
        canLoadMore = true
        recordings = []
        loadMore()
    }

    /// Append only rows whose id isn't already held, preserving order. A mid-session
    /// `handleInsert` shifts the offset-based DB window, so the next page can
    /// re-deliver a row already in memory; a blind append duplicates it and breaks
    /// ForEach identity (wrong row highlighted/deleted).
    nonisolated static func mergeAppending(existing: [Recording], incoming: [Recording]) -> [Recording] {
        let known = Set(existing.map(\.id))
        return existing + incoming.filter { !known.contains($0.id) }
    }

    // MARK: - Retry a failed recording (pure cores)

    struct RetryRowUpdate: Equatable {
        let transcription: String
        let progress: Float
        let status: RecordingStatus
    }

    /// A failed recording can be retried only when its source audio is still on
    /// disk. Every other status either has no error to recover or is mid-pipeline.
    nonisolated static func canRetry(status: RecordingStatus, audioExists: Bool) -> Bool {
        status == .failed && audioExists
    }

    /// Maps a re-transcription outcome to the in-place row update. A blank
    /// result is treated as no-speech (never store a sentinel); a thrown error
    /// stays failed with the message. Re-transcribe only, no rewrite here.
    nonisolated static func retryRowUpdate(for result: Result<String, Error>) -> RetryRowUpdate {
        switch result {
        case .success(let raw):
            if DictationViewModel.isInsertableTranscript(raw) {
                return RetryRowUpdate(transcription: raw, progress: 1.0, status: .completed)
            }
            return RetryRowUpdate(transcription: "No speech detected", progress: 0, status: .failed)
        case .failure(let error):
            return RetryRowUpdate(
                transcription: "Failed to transcribe: \(error.localizedDescription)",
                progress: 0,
                status: .failed
            )
        }
    }

    // MARK: - Surgical in-place updates (pure cores)

    /// Insert newest-first, or replace in place if the id is already held — matches
    /// `ORDER BY timestamp DESC` and never duplicates a row.
    nonisolated static func inserting(_ recording: Recording, into list: [Recording]) -> [Recording] {
        var copy = list
        if let i = copy.firstIndex(where: { $0.id == recording.id }) {
            copy[i] = recording
        } else {
            copy.insert(recording, at: 0)
        }
        return copy
    }

    /// Replace a row in place if present; otherwise leave the list unchanged.
    nonisolated static func updating(_ recording: Recording, in list: [Recording]) -> [Recording] {
        var copy = list
        if let i = copy.firstIndex(where: { $0.id == recording.id }) {
            copy[i] = recording
        }
        return copy
    }

    /// Remove a row by id if present; otherwise leave the list unchanged.
    nonisolated static func removing(id: UUID, from list: [Recording]) -> [Recording] {
        var copy = list
        if let i = copy.firstIndex(where: { $0.id == id }) {
            copy.remove(at: i)
        }
        return copy
    }

    /// Apply a progress tick to a held row. A `nil` transcription leaves the
    /// existing text intact (a tick must never wipe it); a `nil` isRegeneration
    /// leaves that flag intact. No-op if the id isn't present.
    nonisolated static func applyingProgress(
        to list: [Recording],
        id: UUID,
        transcription: String?,
        progress: Float,
        status: RecordingStatus,
        isRegeneration: Bool?
    ) -> [Recording] {
        var copy = list
        guard let i = copy.firstIndex(where: { $0.id == id }) else { return copy }
        if let transcription { copy[i].transcription = transcription }
        copy[i].progress = progress
        copy[i].status = status
        if let isRegeneration { copy[i].isRegeneration = isRegeneration }
        return copy
    }

    func handleInsert(_ recording: Recording) {
        recordings = Self.inserting(recording, into: recordings)
    }

    func handleUpdate(_ recording: Recording) {
        recordings = Self.updating(recording, in: recordings)
    }

    func handleDelete(id: UUID) {
        recordings = Self.removing(id: id, from: recordings)
    }

    func handleDeleteAll() {
        recordings.removeAll()
    }

    func loadMore() {
        guard !isLoadingMore && canLoadMore else { return }
        isLoadingMore = true

        let page = currentPage
        let limit = pageSize
        // Offset off how many rows are actually loaded, not `page * limit`: when a
        // delete removes an already-loaded row, `recordings.count` drops by one and
        // the cursor self-corrects, so the next page can't skip the row that just
        // crossed the page boundary (#85). Rows inserted at the top are handled the
        // same way — the count bumps up and `mergeAppending` dedups any overlap.
        let offset = recordings.count

        Task {
            let newRecordings = (try? await recordingStore.fetchRecordings(limit: limit, offset: offset)) ?? []

            await MainActor.run {
                defer { self.isLoadingMore = false }

                if page == 0 {
                    self.recordings = newRecordings
                } else {
                    self.recordings = Self.mergeAppending(
                        existing: self.recordings, incoming: newRecordings)
                }

                if newRecordings.count < limit {
                    self.canLoadMore = false
                } else {
                    self.currentPage += 1
                }

                if !self.hasLoadedRecordings {
                    self.hasLoadedRecordings = true
                }
            }
        }
    }

    func handleProgressUpdate(id: UUID, transcription: String?, progress: Float, status: RecordingStatus, isRegeneration: Bool?) {
        recordings = Self.applyingProgress(
            to: recordings, id: id, transcription: transcription,
            progress: progress, status: status, isRegeneration: isRegeneration)
    }

    /// Re-run transcription on a failed recording's preserved audio and update the
    /// same row in place. Re-transcribe only: no rewrite, no paste. Does NOT call
    /// StatsStore (the original failure was already counted once), so a recording
    /// is counted exactly once regardless of retries.
    func retryTranscription(_ recording: Recording) {
        let audioExists = FileManager.default.fileExists(atPath: recording.url.path)
        guard Self.canRetry(status: recording.status, audioExists: audioExists),
              !retryingIDs.contains(recording.id) else { return }
        let id = recording.id
        let url = recording.url
        retryingIDs.insert(id)
        Task {
            await RecordingStore.shared.updateRecordingStatusOnly(
                id, progress: 0, status: .transcribing, isRegeneration: true
            )
            let result: Result<String, Error>
            do {
                result = .success(try await TranscriptionService.shared.transcribeAudio(url: url, settings: Settings()))
            } catch {
                result = .failure(error)
            }
            let update = Self.retryRowUpdate(for: result)
            await RecordingStore.shared.updateRecordingProgressOnlySync(
                id,
                transcription: update.transcription,
                progress: update.progress,
                status: update.status,
                isRegeneration: true
            )
            retryingIDs.remove(id)
        }
    }

    func deleteRecording(_ recording: Recording) {
        recordingStore.deleteRecording(recording)
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings.remove(at: index)
        }
    }

    func deleteAllRecordings() {
        recordingStore.deleteAllRecordings()
        recordings.removeAll()
    }

    var isRecording: Bool {
        recorder.isRecording
    }

    var canStartRecording: Bool {
        microphoneService.getActiveMicrophone() != nil && recorder.canRecord
    }

}

enum GistSidebarSection: String, CaseIterable, Identifiable {
    case home
    case modes
    case vocabulary
    case configuration
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .modes: "Modes"
        case .vocabulary: "Dictionary"
        case .configuration: "Settings"
        case .history: "History"
        }
    }

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .modes: "sparkles"
        case .vocabulary: "book.closed"
        case .configuration: "gearshape"
        case .history: "clock.arrow.circlepath"
        }
    }

    var iconAsset: String {
        switch self {
        case .home: "OlmaIconHome"
        case .modes: "OlmaBrandRing"
        case .vocabulary: "OlmaIconDoc"
        case .configuration: "OlmaIconEdit"
        case .history: "OlmaIconDoc"
        }
    }

    var accent: Color {
        switch self {
        case .home: .orange
        case .modes: .primary
        case .vocabulary: .cyan
        case .configuration: .gray
        case .history: .purple
        }
    }
}

struct OlmaLogoMark: View {
    var color: Color = .primary
    var size: CGFloat = 38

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

struct OlmaCheck: View {
    var color: Color = .primary
    var size: CGFloat = 14

    var body: some View {
        Path { path in
            let s = size / 14
            path.move(to: CGPoint(x: 11.6666 * s, y: 3.5 * s))
            path.addLine(to: CGPoint(x: 5.24998 * s, y: 9.91667 * s))
            path.addLine(to: CGPoint(x: 2.33331 * s, y: 7 * s))
        }
        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct DropdownCaret: View {
    var color: Color = .primary
    var size: CGFloat = 10

    var body: some View {
        Path { path in
            let s = size / 12
            path.move(to: CGPoint(x: 3 * s, y: 4.5 * s))
            path.addLine(to: CGPoint(x: 6 * s, y: 7.5 * s))
            path.addLine(to: CGPoint(x: 9 * s, y: 4.5 * s))
        }
        .stroke(color, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct OlmaIconView: View {
    let name: String
    var size: CGFloat = 16
    var color: Color

    var body: some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .foregroundColor(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct ContentView: View {
    @StateObject private var viewModel = ContentViewModel()
    @StateObject private var permissionsManager = PermissionsManager()
    @StateObject private var modeStore = ModeStore.shared
    @StateObject private var settingsViewModel = SettingsViewModel()
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appearanceMode") private var appearanceModeRaw: String = "system"
    @State private var selectedSection: GistSidebarSection = .home
    @State private var selectedRecordingID: UUID?
    @State private var isSidebarCollapsed = false
    @State private var showDatabaseRecoveryNotice = false

    private var selectedRecording: Recording? {
        guard let selectedRecordingID else { return nil }
        return viewModel.recordings.first { $0.id == selectedRecordingID }
    }

    private var currentShortcutDescription: String {
        let modifierKey = ModifierKey(rawValue: AppPreferences.shared.modifierOnlyHotkey) ?? .none
        if modifierKey != .none {
            return modifierKey.shortSymbol
        } else if let shortcut = KeyboardShortcuts.getShortcut(for: .toggleRecord) {
            return shortcut.description
        }
        return ""
    }

    @ViewBuilder
    private var recordingNavigationShortcuts: some View {
        Group {
            Button("") { selectAdjacentRecording(offset: -1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button("") { selectAdjacentRecording(offset: 1) }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Button("") { deleteSelectedRecording() }
                .keyboardShortcut(.delete, modifiers: .command)
            Button("") { copySelectedRecording() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        .buttonStyle(.plain)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func selectAdjacentRecording(offset: Int) {
        guard !viewModel.recordings.isEmpty else { return }
        if let id = selectedRecordingID,
           let index = viewModel.recordings.firstIndex(where: { $0.id == id }) {
            let next = max(0, min(viewModel.recordings.count - 1, index + offset))
            selectedRecordingID = viewModel.recordings[next].id
        } else {
            selectedRecordingID = viewModel.recordings.first?.id
        }
        if selectedSection != .home && selectedSection != .history {
            selectedSection = .history
        }
    }

    private func deleteSelectedRecording() {
        guard let id = selectedRecordingID,
              let recording = viewModel.recordings.first(where: { $0.id == id }) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            viewModel.deleteRecording(recording)
            selectedRecordingID = nil
        }
    }

    private func copySelectedRecording() {
        guard let id = selectedRecordingID,
              let recording = viewModel.recordings.first(where: { $0.id == id }) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(recording.transcription, forType: .string)
    }

    /// Identity that drives the detail-pane crossfade. Changes whenever the user navigates
    /// between settings sections or to/from a selected recording.
    private var detailPaneIdentity: String {
        switch selectedSection {
        case .home, .history:
            if let id = selectedRecordingID { return "recording:\(id.uuidString)" }
            return "home-empty"
        default:
            return "section:\(selectedSection.rawValue)"
        }
    }


    var body: some View {
        ZStack {
            ThemePalette.windowBackground(colorScheme)
                .ignoresSafeArea()

            HStack(spacing: isSidebarCollapsed ? 0 : -GistDesign.Radius.contentPane) {
                if !isSidebarCollapsed {
                    ZStack {
                        ThemePalette.windowBackground(colorScheme)

                        GistSidebar(
                            selectedSection: $selectedSection,
                            selectedRecordingID: $selectedRecordingID,
                            recordings: viewModel.recordings,
                            hasLoadedRecordings: viewModel.hasLoadedRecordings,
                            onSelectRecording: { recording in
                                selectedRecordingID = recording.id
                                selectedSection = .history
                            },
                            onDeleteRecording: { recording in
                                var transaction = Transaction()
                                transaction.disablesAnimations = true
                                withTransaction(transaction) {
                                    viewModel.deleteRecording(recording)
                                    if selectedRecordingID == recording.id {
                                        selectedRecordingID = nil
                                        selectedSection = .home
                                    }
                                }
                            },
                            onDeleteAllRecordings: {
                                viewModel.deleteAllRecordings()
                                selectedRecordingID = nil
                                selectedSection = .home
                            },
                            onLoadMore: { viewModel.loadMore() }
                        )
                        .opacity(0.88)
                        .ignoresSafeArea(.container, edges: .top)
                    }
                    .frame(width: GistDesign.Sidebar.width)
                    .ignoresSafeArea(.container, edges: .top)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(0)
                }

                VStack(spacing: 0) {
                    Group {
                    if selectedSection == .home || selectedSection == .history {
                    let activeRecording = selectedRecording

                    if activeRecording == nil {
                        VStack(spacing: 0) {
                            GistHeader(
                                title: "",
                                showsControls: true,
                                showsModeSelector: true,
                                microphoneService: isSidebarCollapsed ? nil : viewModel.microphoneService,
                                recordShortcutDescription: selectedSection == .home ? currentShortcutDescription : nil,
                                modeStore: modeStore,
                                settingsViewModel: settingsViewModel
                            )
                            .padding(.horizontal, GistDesign.Spacing.pageX)
                            .frame(height: GistDesign.Size.headerHeight)

                            if selectedSection == .home {
                                Divider()
                                    .opacity(0.5)
                                    .padding(.horizontal, GistDesign.Spacing.pageX)
                            }
                        }

                        if !permissionsManager.isMicrophonePermissionGranted
                            || !permissionsManager.isAccessibilityPermissionGranted
                            || permissionsManager.accessibilityNeedsRestart
                            || permissionsManager.isInputMonitoringMissing {
                            PermissionNotice(permissionsManager: permissionsManager)
                                .padding(.horizontal, GistDesign.Spacing.pageX)
                                .padding(.top, 18)
                        }


                        if selectedSection == .home {
                            HomeDashboard(
                                shortcutDescription: currentShortcutDescription
                            )
                        } else {
                            HistoryEmptyState()
                        }
                    } else if let selectedRecording = activeRecording {
                        VStack(spacing: 0) {
                            RecordingDetailHeader(
                                recording: selectedRecording,
                                onDelete: {
                                    viewModel.deleteRecording(selectedRecording)
                                    selectedRecordingID = nil
                                    selectedSection = .home
                                }
                            )
                            .padding(.horizontal, GistDesign.Spacing.pageX)
                            .frame(height: GistDesign.Size.headerHeight)

                            Divider()
                                .opacity(0.5)
                                .padding(.horizontal, GistDesign.Spacing.pageX)

                            ScrollView(showsIndicators: false) {
                                RecordingDetailView(
                                    recording: selectedRecording,
                                    searchQuery: "",
                                    onRetry: { viewModel.retryTranscription($0) }
                                )
                                .padding(.horizontal, GistDesign.Spacing.pageX)
                                .padding(.top, 52)
                                .padding(.bottom, 52)
                            }
                            .overlay(alignment: .top) {
                                OlmaFadeOverlay(edge: .top)
                            }
                            .overlay(alignment: .bottom) {
                                OlmaFadeOverlay(edge: .bottom)
                            }
                        }
                    }
                    } else {
                        InlineSettingsContent(
                            selectedSection: selectedSection,
                            viewModel: settingsViewModel,
                            modeStore: modeStore,
                            microphoneService: viewModel.microphoneService
                        )
                    }
                    }
                }
                .background {
                    OlmaMainBackground()
                }
                .clipShape(RoundedRectangle(cornerRadius: GistDesign.Radius.contentPane, style: .continuous))
                .ignoresSafeArea(.container, edges: .top)
                .zIndex(1)
            }

            // Hidden keyboard shortcuts for recording navigation.
            recordingNavigationShortcuts

            VStack { ModelDownloadBanner(); Spacer() }
                .zIndex(8)
                .allowsHitTesting(false)

            // Fixed sidebar toggle — anchored right of traffic lights
            VStack {
                HStack {
                    SidebarToggleButton(
                        isCollapsed: isSidebarCollapsed,
                        action: {
                            withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.78, blendDuration: 0.1)) {
                                isSidebarCollapsed.toggle()
                            }
                        }
                    )
                    .padding(.leading, 86)
                    .padding(.top, 4)
                    Spacer()
                }
                Spacer()
            }
            .zIndex(10)
            .ignoresSafeArea(.container, edges: .top)
        }
        .animation(.interactiveSpring(response: 0.34, dampingFraction: 0.78, blendDuration: 0.1), value: isSidebarCollapsed)
        .frame(minWidth: 820, idealWidth: 820, maxWidth: 820, minHeight: 780, idealHeight: 780)
        .background(Color.clear)
        .tint(ThemePalette.primaryAccent(colorScheme))
        .accentColor(ThemePalette.primaryAccent(colorScheme))
        .preferredColorScheme((AppearanceMode(rawValue: appearanceModeRaw) ?? .system).colorScheme)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            viewModel.loadInitialData()
            // Surface the one-time recovery notice the first time the user
            // sees the main window after `RecordingStore.openWithRecovery`
            // had to quarantine a corrupt SQLite file.
            if AppPreferences.shared.didRecoverFromDatabaseCorruption {
                showDatabaseRecoveryNotice = true
            }
        }
        .alert("Olma recovered from a database error", isPresented: $showDatabaseRecoveryNotice) {
            Button("OK") {
                AppPreferences.shared.didRecoverFromDatabaseCorruption = false
            }
        } message: {
            Text("Your previous recordings list couldn't be opened (likely a force-quit during a write) and has been rebuilt. The old file is saved alongside the new one with a .corrupt-… suffix in Application Support, so nothing was deleted.")
        }
        .onReceive(NotificationCenter.default.publisher(for: RecordingStore.recordingProgressDidUpdateNotification)) { notification in
            guard let userInfo = notification.userInfo,
                  let id = userInfo["id"] as? UUID,
                  let progress = userInfo["progress"] as? Float,
                  let status = userInfo["status"] as? RecordingStatus else { return }

            let transcription = userInfo["transcription"] as? String
            let isRegeneration = userInfo["isRegeneration"] as? Bool

            viewModel.handleProgressUpdate(
                id: id,
                transcription: transcription,
                progress: progress,
                status: status,
                isRegeneration: isRegeneration
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: RecordingStore.recordingsDidUpdateNotification)) { notification in
            // Surgical in-place update where the notification tells us what
            // changed; falls back to a full reload only if no operation hint
            // is provided. Used to be an unconditional `loadInitialData()`
            // (full DB fetch + LazyVStack rebuild) on every notification.
            let op = (notification.userInfo?["operation"] as? String)
                .flatMap(RecordingStore.UpdateOperation.init(rawValue:))

            switch op {
            case .insert:
                if let recording = notification.userInfo?["recording"] as? Recording {
                    viewModel.handleInsert(recording)
                }
            case .update:
                if let recording = notification.userInfo?["recording"] as? Recording {
                    viewModel.handleUpdate(recording)
                }
            case .delete:
                if let id = notification.userInfo?["id"] as? UUID {
                    viewModel.handleDelete(id: id)
                    if selectedRecordingID == id { selectedRecordingID = nil }
                }
            case .deleteAll:
                viewModel.handleDeleteAll()
                selectedRecordingID = nil
            case .reload, .none:
                viewModel.loadInitialData()
                if let selectedRecordingID,
                   !viewModel.recordings.contains(where: { $0.id == selectedRecordingID }) {
                    self.selectedRecordingID = nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            selectedSection = .configuration
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleSidebar)) { _ in
            withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.78, blendDuration: 0.1)) {
                isSidebarCollapsed.toggle()
            }
        }
    }
}

private struct OlmaMainBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        ThemePalette.windowBackground(colorScheme)
    }
}

/// ScrollView that only shows the top fade overlay when content is scrolled past the top
/// edge, and the bottom fade only when more content extends below the visible area.
private struct EdgeFadingScrollView<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @State private var topVisible: Bool = true
    @State private var bottomVisible: Bool = true
    @State private var viewportHeight: CGFloat = 0

    private let coordinateSpace = "edgeFadingScroll"

    var body: some View {
        GeometryReader { outer in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .background(
                            GeometryReader { proxy in
                                Color.clear
                                    .preference(
                                        key: TopEdgeVisibleKey.self,
                                        value: proxy.frame(in: .named(coordinateSpace)).minY > -1
                                    )
                            }
                        )

                    content()

                    Color.clear
                        .frame(height: 0)
                        .background(
                            GeometryReader { proxy in
                                Color.clear
                                    .preference(
                                        key: BottomEdgeVisibleKey.self,
                                        value: proxy.frame(in: .named(coordinateSpace)).maxY <= outer.size.height + 1
                                    )
                            }
                        )
                }
            }
            .coordinateSpace(name: coordinateSpace)
            .onPreferenceChange(TopEdgeVisibleKey.self) { topVisible = $0 }
            .onPreferenceChange(BottomEdgeVisibleKey.self) { bottomVisible = $0 }
            .onAppear { viewportHeight = outer.size.height }
            .onChange(of: outer.size.height) { _, newValue in viewportHeight = newValue }
            .overlay(alignment: .top) {
                if !topVisible {
                    OlmaFadeOverlay(edge: .top)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                if !bottomVisible {
                    OlmaFadeOverlay(edge: .bottom)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: topVisible)
            .animation(.easeInOut(duration: 0.18), value: bottomVisible)
        }
    }
}

private struct TopEdgeVisibleKey: PreferenceKey {
    static var defaultValue: Bool = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue()
    }
}

private struct BottomEdgeVisibleKey: PreferenceKey {
    static var defaultValue: Bool = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue()
    }
}

private struct OlmaFadeOverlay: View {
    enum Edge {
        case top
        case bottom
    }

    let edge: Edge
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    gradient: Gradient(stops: stops),
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(height: 28)
            .allowsHitTesting(false)
    }

    private var stops: [Gradient.Stop] {
        switch edge {
        case .top:
            [
                .init(color: ThemePalette.windowBackground(colorScheme), location: 0),
                .init(color: ThemePalette.windowBackground(colorScheme).opacity(0.78), location: 0.34),
                .init(color: ThemePalette.windowBackground(colorScheme).opacity(0), location: 1)
            ]
        case .bottom:
            [
                .init(color: ThemePalette.windowBackground(colorScheme).opacity(0), location: 0),
                .init(color: ThemePalette.windowBackground(colorScheme).opacity(0.78), location: 0.66),
                .init(color: ThemePalette.windowBackground(colorScheme), location: 1)
            ]
        }
    }
}

struct PermissionRow: View {
    let isGranted: Bool
    let title: String
    let description: String
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                OlmaIconView(
                    name: isGranted ? "OlmaIconCheck" : "OlmaIconXmark",
                    size: 16,
                    color: isGranted ? .green : .red
                )

                Text(title)
                    .font(.headline)

                Spacer()

                if !isGranted {
                    Button("Allow") {
                        action()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Text(description)
                .font(.subheadline)
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
        }
        .padding()
        .background(ThemePalette.cardBackground(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(ThemePalette.cardBorder(colorScheme), lineWidth: 1)
        }
    }
}

/// Inline notice banner: a rounded 1px-border card with a title, message, and
/// an optional outlined action button. Used by `PermissionNotice`.
struct NoticeBanner: View {
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    /// Optional low-emphasis text link rendered below the row (e.g. a recovery
    /// path for an edge case). Hidden when nil.
    var secondaryActionTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))

                    Text(message)
                        .font(.system(size: 12))
                        .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                if let actionTitle, let action {
                    Button(action: action) {
                        Text(actionTitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .overlay {
                                RoundedRectangle(cornerRadius: GistDesign.Radius.control, style: .continuous)
                                    .stroke(ThemePalette.controlBorder(colorScheme), lineWidth: 1)
                            }
                    }
                    .buttonStyle(OlmaButtonStyle())
                }
            }

            if let secondaryActionTitle, let secondaryAction {
                Button(action: secondaryAction) {
                    Text(secondaryActionTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                }
                .buttonStyle(OlmaButtonStyle())
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .overlay {
            RoundedRectangle(cornerRadius: GistDesign.Radius.panel, style: .continuous)
                .stroke(ThemePalette.cardBorder(colorScheme), lineWidth: 1)
        }
    }
}

struct PermissionNotice: View {
    @ObservedObject var permissionsManager: PermissionsManager

    var body: some View {
        NoticeBanner(
            title: noticeTitle,
            message: noticeMessage,
            actionTitle: actionTitle,
            action: performAction,
            secondaryActionTitle: showsResetLink ? "Already enabled but not working? Reset & re-add" : nil,
            secondaryAction: showsResetLink ? { AccessibilityTrust.resetAndReprompt() } : nil
        )
    }

    /// The single notice to surface, in priority order. Mic gates everything, so
    /// it wins; the post-grant restart and accessibility states come next; the
    /// opt-in modifier-only Input Monitoring banner is the lowest priority (its
    /// `isInputMonitoringMissing` flag is only set when mic + accessibility are
    /// already satisfied).
    private enum Kind { case microphone, restart, accessibility, inputMonitoring }

    private var kind: Kind {
        if isMicrophoneMissing { return .microphone }
        if needsRestart { return .restart }
        if !permissionsManager.isAccessibilityPermissionGranted { return .accessibility }
        return .inputMonitoring
    }

    /// Microphone is the first thing we gate on, so it takes priority.
    private var isMicrophoneMissing: Bool {
        !permissionsManager.isMicrophonePermissionGranted
    }

    /// The stale-grant escape hatch only makes sense when Accessibility is the
    /// thing that's off (mic fine, not the post-grant restart state): the user
    /// may have a ticked-but-stale entry that "Allow" can't fix.
    private var showsResetLink: Bool {
        kind == .accessibility
    }

    /// Accessibility was granted this session but the process launched without
    /// it — on macOS 26 a relaunch is the reliable way to make synthetic paste
    /// work. Mic must be fine for this state to surface.
    private var needsRestart: Bool {
        permissionsManager.isMicrophonePermissionGranted
            && permissionsManager.isAccessibilityPermissionGranted
            && permissionsManager.accessibilityNeedsRestart
    }

    private var noticeTitle: String {
        switch kind {
        case .microphone: return "Microphone access is off"
        case .restart: return "Almost there"
        case .accessibility: return "Auto-paste is off"
        case .inputMonitoring: return "Your hotkey needs Input Monitoring"
        }
    }

    private var noticeMessage: String {
        switch kind {
        case .microphone:
            return "Grant access to record. You can still browse recordings and settings."
        case .restart:
            return "Accessibility is on. Restart Olma to finish enabling auto-paste."
        case .accessibility:
            return "Allow Accessibility access to use keyboard shortcuts and auto-paste."
        case .inputMonitoring:
            return "Allow Input Monitoring so your single-key shortcut can start dictation. Your regular shortcut still works in the meantime."
        }
    }

    private var actionTitle: String {
        kind == .restart ? "Restart Olma" : "Allow"
    }

    private func performAction() {
        switch kind {
        case .microphone:
            permissionsManager.requestMicrophonePermissionOrOpenSystemPreferences()
        case .restart:
            AccessibilityTrust.relaunchApp()
        case .accessibility:
            permissionsManager.openSystemPreferences(for: .accessibility)
        case .inputMonitoring:
            permissionsManager.requestInputMonitoringPermissionOrOpenSystemPreferences()
        }
    }
}

private struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct GistSidebar: View {
    @Binding var selectedSection: GistSidebarSection
    @Binding var selectedRecordingID: UUID?
    let recordings: [Recording]
    let hasLoadedRecordings: Bool
    let onSelectRecording: (Recording) -> Void
    let onDeleteRecording: (Recording) -> Void
    let onDeleteAllRecordings: () -> Void
    let onLoadMore: () -> Void
    @State private var showClearAllConfirmation = false
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var updater = UpdaterCoordinator.shared

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return ["Olma", version].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
                .frame(height: 47)

            VStack(alignment: .leading, spacing: GistDesign.Sidebar.navItemGap) {
                ForEach([GistSidebarSection.home, .modes, .vocabulary, .configuration]) { section in
                    GistSidebarItem(section: section, isSelected: selectedSection == section) {
                        selectedSection = section
                        selectedRecordingID = nil
                    }
                }
            }

            Rectangle()
                .fill(ThemePalette.sidebarBorder(colorScheme))
                .frame(height: 1)
                .padding(.vertical, GistDesign.Sidebar.dividerVerticalSpacing)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Recordings")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(ThemePalette.sidebarSectionText(colorScheme))

                    Spacer()

                    Menu {
                        Button("Clear all recordings", role: .destructive) {
                            showClearAllConfirmation = true
                        }
                        .disabled(recordings.isEmpty)
                    } label: {
                        OlmaIconView(
                            name: "OlmaIconMore",
                            size: 15,
                            color: ThemePalette.sidebarGreyMid(colorScheme)
                        )
                        .frame(width: 22, height: 22)
                    }
                    .buttonStyle(OlmaButtonStyle())
                    .help("Manage recordings")
                }
                .padding(.horizontal, 0)
                .padding(.bottom, GistDesign.Sidebar.recordingLabelBottomSpacing)
                .confirmationDialog(
                    "Clear All Recordings",
                    isPresented: $showClearAllConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Clear All", role: .destructive) {
                        onDeleteAllRecordings()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This will permanently delete every recording from Olma. Dashboard stats are kept.")
                }

                if recordings.isEmpty && !hasLoadedRecordings {
                    SidebarRecordingSkeletonList()
                } else if recordings.isEmpty {
                    Text("No recordings")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(ThemePalette.sidebarEmptyText(colorScheme))
                        .padding(.horizontal, 0)
                        .padding(.vertical, 2)
                } else {
                    EdgeFadingScrollView {
                        LazyVStack(alignment: .leading, spacing: GistDesign.Sidebar.itemGap) {
                            ForEach(Array(recordings.enumerated()), id: \.element.id) { index, recording in
                                SidebarRecordingRow(
                                    recording: recording,
                                    isSelected: selectedRecordingID == recording.id,
                                    onDelete: {
                                        onDeleteRecording(recording)
                                    }
                                ) {
                                    onSelectRecording(recording)
                                }
                                .transition(.identity)
                                // Trigger pagination as the user scrolls into the tail of the
                                // currently-loaded page so older recordings aren't permanently hidden.
                                .onAppear {
                                    if index >= recordings.count - 5 {
                                        onLoadMore()
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            Spacer()

            VStack(alignment: .leading, spacing: 6) {
                if updater.updateAvailable {
                    // Update found: footer becomes a clickable prompt to install.
                    Button {
                        updater.checkForUpdates()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Update available")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(ThemePalette.primaryAccentInk(colorScheme))
                    }
                    .buttonStyle(OlmaButtonStyle())
                } else {
                    HStack(spacing: 4) {
                        Text(appVersionText)
                        Text("Beta")
                    }
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(ThemePalette.sidebarGreyLight(colorScheme))
                }
            }
            .padding(.bottom, GistDesign.Sidebar.footerBottomSpacing)
        }
        .padding(.leading, GistDesign.Sidebar.edgePadding)
        .padding(.trailing, GistDesign.Sidebar.edgePadding + GistDesign.Sidebar.contentOverlap)
        .frame(width: GistDesign.Sidebar.width)
    }
}

struct SidebarGlassBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
    }
}

struct GistSidebarItem: View {
    let section: GistSidebarSection
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    private let rowPadding = GistDesign.Sidebar.rowPadding

    private var iconColor: Color {
        (isSelected || isHovered)
            ? ThemePalette.sidebarGreyBody(colorScheme)
            : ThemePalette.sidebarGreyMid(colorScheme).opacity(0.8)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                OlmaIconView(
                    name: section.iconAsset,
                    size: 12,
                    color: iconColor
                )
                .frame(width: 14, height: 14)

                Text(section.title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme))

                Spacer()
            }
            .padding(.horizontal, rowPadding.horizontal)
            .padding(.vertical, rowPadding.vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isSelected || isHovered) ? ThemePalette.sidebarHoverFill(colorScheme) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: GistDesign.Radius.control))
        }
        .buttonStyle(OlmaButtonStyle())
        .help(section.title)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .padding(.horizontal, -rowPadding.horizontal)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

struct SidebarRecordingRow: View {
    let recording: Recording
    let isSelected: Bool
    let onDelete: () -> Void
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    private let rowPadding = GistDesign.Sidebar.rowPadding

    private var title: String {
        let text = TextUtil.normalizeTranscriptLineBreaks(recording.transcription)
        if text.isEmpty || recording.isPending {
            return recording.isPending ? "Transcribing…" : "Untitled recording"
        }
        return text
    }

    private var titleColor: Color {
        (isHovered || isSelected)
            ? ThemePalette.sidebarGreyDark(colorScheme)
            : ThemePalette.sidebarGreyBody(colorScheme)
    }

    private static let accessibilityTimeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    private var rowAccessibilityLabel: String {
        let time = Self.accessibilityTimeFormatter.localizedString(for: recording.timestamp, relativeTo: Date())
        return "\(title), \(time)"
    }

    var body: some View {
        HStack(spacing: 12) {
            // The title + trailing space is the row's primary tap target. Wrapping
            // it in a plain Button (rather than a bare onTapGesture) gives the row
            // keyboard focus and VoiceOver activation while keeping the delete
            // control a separate, sibling Button. Layout is unchanged: the Button
            // expands to fill exactly as the old Spacer did, pinning the title left
            // and the delete button right.
            Button(action: action) {
                HStack(spacing: 12) {
                    Text(title)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(titleColor)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(rowAccessibilityLabel)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            // The delete control is hover-revealed for mouse users, so give
            // VoiceOver a reliable path to it that does not depend on hover.
            .accessibilityAction(named: "Delete") { onDelete() }

            Button(role: .destructive) {
                onDelete()
            } label: {
                OlmaIconView(
                    name: "OlmaIconTrash",
                    size: 12,
                    color: ThemePalette.sidebarGreyMid(colorScheme)
                )
                .frame(width: 14, height: 14)
            }
            .buttonStyle(OlmaIconButtonStyle())
            .accessibilityLabel("Delete recording")
            .opacity(isHovered ? 1 : 0)
            // Invisible until hovered, so keep it out of the VoiceOver cursor while
            // hidden. The row's "Delete" action above covers mouse-free use.
            .accessibilityHidden(!isHovered)
        }
        .padding(.vertical, rowPadding.vertical)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .pointerCursor()
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

struct SidebarRecordingSkeletonList: View {
    @State private var phase: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: GistDesign.Sidebar.itemGap) {
            ForEach(0..<5, id: \.self) { index in
                SidebarRecordingSkeletonRow(widthFraction: skeletonWidth(for: index), phase: phase)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { startAnimationIfActive() }
        .onChange(of: scenePhase) { _, newPhase in
            // The `.repeatForever` animation used to drive a 60 Hz Core
            // Animation commit even while the main window was hidden
            // (`.accessory` activation policy keeps the NSHostingView in the
            // tree). Pause when the scene isn't active.
            if newPhase == .active {
                startAnimationIfActive()
            } else {
                withAnimation(.linear(duration: 0)) { phase = 0 }
            }
        }
        .onChange(of: reduceMotion) { _, reduce in
            // Honour the system Reduce Motion setting if it changes while the
            // skeleton is on screen: stop the shimmer, or resume it when turned off.
            if reduce {
                withAnimation(.linear(duration: 0)) { phase = 0 }
            } else {
                startAnimationIfActive()
            }
        }
    }

    private func startAnimationIfActive() {
        guard scenePhase == .active else { return }
        // Reduce Motion: render the skeleton as a static placeholder with no
        // repeating shimmer.
        guard !reduceMotion else { phase = 0; return }
        phase = 0
        withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
            phase = 1
        }
    }

    private func skeletonWidth(for index: Int) -> CGFloat {
        let pattern: [CGFloat] = [0.92, 0.78, 0.86, 0.62, 0.74]
        return pattern[index % pattern.count]
    }
}

private struct SidebarRecordingSkeletonRow: View {
    let widthFraction: CGFloat
    let phase: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            shimmer.frame(height: 11).frame(maxWidth: .infinity).scaleEffect(x: widthFraction, anchor: .leading)
            shimmer.frame(height: 9).frame(maxWidth: 60, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var shimmer: some View {
        let base = ThemePalette.sidebarHoverFill(colorScheme)
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(base)
            .overlay(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: Color.white.opacity(0.32), location: 0.5),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: UnitPoint(x: phase - 0.4, y: 0.5),
                    endPoint: UnitPoint(x: phase + 0.4, y: 0.5)
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct InlineSettingsContent: View {
    let selectedSection: GistSidebarSection
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var modeStore: ModeStore
    @ObservedObject var microphoneService: MicrophoneService
    @Environment(\.colorScheme) private var colorScheme
    @State private var scrollOffset: CGFloat = 0
    @State private var appearanceMode: AppearanceMode = AppPreferences.shared.appearanceMode

    var body: some View {
        VStack(spacing: 0) {
            GistHeader(
                title: "",
                showsControls: false,
                modeStore: modeStore,
                settingsViewModel: viewModel
            )
            .padding(.horizontal, GistDesign.Spacing.pageX)
            .frame(height: inlineHeaderHeight)

            ScrollView(showsIndicators: false) {
                GeometryReader { proxy in
                    Color.clear
                        .preference(
                            key: ScrollOffsetPreferenceKey.self,
                            value: proxy.frame(in: .named("inlineSettingsScroll")).minY
                        )
                }
                .frame(height: 0)

                VStack(spacing: GistDesign.Spacing.heroSectionGap) {
                    if let title = heroTitle {
                        Text(title)
                            .font(GistDesign.Font.heroTitle)
                            .tracking(GistDesign.Font.heroTracking)
                            .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                            .multilineTextAlignment(.center)
                            .frame(width: 377)
                    }

                    switch selectedSection {
                    case .modes:
                        modesPanel
                    case .vocabulary:
                        vocabularyPanel
                    case .configuration:
                        preferencesPanel
                    case .home, .history:
                        EmptyView()
                    }
                }
                .padding(.horizontal, GistDesign.Spacing.pageX)
                .padding(.top, contentTopInset)
                .padding(.bottom, 28)
                .frame(maxWidth: GistDesign.Size.contentMaxWidth, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .id(selectedSection)
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .coordinateSpace(name: "inlineSettingsScroll")
            .onPreferenceChange(ScrollOffsetPreferenceKey.self) { value in
                scrollOffset = value
            }
            .overlay(alignment: .top) {
                OlmaFadeOverlay(edge: .top)
            }
            .overlay(alignment: .bottom) {
                OlmaFadeOverlay(edge: .bottom)
            }
        }
        .background(Color.clear)
        .onChange(of: appearanceMode) { _, newValue in
            AppPreferences.shared.appearanceMode = newValue
            newValue.apply()
        }
    }

    private var heroTitle: String? {
        switch selectedSection {
        case .modes:
            return "Pick your mode"
        case .vocabulary:
            return "Add your words"
        case .configuration:
            return "Settings"
        default:
            return nil
        }
    }

    private var inlineHeaderHeight: CGFloat {
        GistDesign.Size.headerHeight
    }

    private var contentTopInset: CGFloat {
        GistDesign.Spacing.pageY
    }

    private var modesPanel: some View {
        ModesPanel(
            modeStore: modeStore,
            selectedModeKey: $viewModel.selectedModeKey,
            settingsViewModel: viewModel
        )
    }

    private var vocabularyPanel: some View {
        DictionaryPanel(viewModel: viewModel)
    }

    private var configurationPanel: some View {
        VStack(spacing: GistDesign.Spacing.sectionGap) {
            PreferenceSection(title: "Shortcut") {
                PreferenceRow(title: "Shortcut type", controlColumnWidth: 300) {
                    PreferenceSegmentedSelector(
                        selection: Binding(
                        get: { viewModel.modifierOnlyHotkey != .none },
                        set: { enabled in
                            viewModel.modifierOnlyHotkey = enabled ? .leftCommand : .none
                        }
                        ),
                        options: [
                            .init(title: "Key combo", value: false),
                            .init(title: "One key", value: true)
                        ],
                        width: 270
                    )
                }

                if viewModel.modifierOnlyHotkey == .none {
                    PreferenceRow(title: "Keys") {
                        KeyboardShortcuts.Recorder("Shortcut", name: .toggleRecord, onChange: { _ in
                            // KeyboardShortcuts library doesn't notify us — push the change
                            // through so ShortcutManager re-registers the global hotkey.
                            NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
                        })
                    }
                } else {
                    PreferenceRow(title: "Key") {
                        PreferenceMenuSelector(
                            title: viewModel.modifierOnlyHotkey.displayName,
                            width: 170
                        ) {
                            ForEach(ModifierKey.allCases.filter { $0 != .none }) { key in
                                Button {
                                    viewModel.modifierOnlyHotkey = key
                                } label: {
                                    HStack {
                                        Text(key.displayName)
                                        Spacer()
                                        SelectionCheckbox(isSelected: viewModel.modifierOnlyHotkey == key)
                                    }
                                }
                                // The tick is the only visual selected cue; expose it
                                // to VoiceOver via the enclosing control's trait.
                                .accessibilityAddTraits(viewModel.modifierOnlyHotkey == key ? .isSelected : [])
                            }
                        }
                    }
                }

                PreferenceRow(
                    title: "Hold to record",
                    subtitle: "Hold the key to record, release to stop",
                    controlColumnWidth: GistDesign.Size.preferenceCompactControlColumnWidth
                ) {
                    OlmaFigmaCheckboxButton(
                        isOn: $viewModel.holdToRecord,
                        accessibilityLabel: "Hold to record"
                    )
                }
            }

            PreferenceSection(title: "Language") {
                PreferenceRow(
                    title: "Translate to English",
                    subtitle: "Translate your dictation to English before pasting. Requires Apple Intelligence.",
                    controlColumnWidth: GistDesign.Size.preferenceCompactControlColumnWidth
                ) {
                    OlmaFigmaCheckboxButton(
                        isOn: $viewModel.translateToEnglish,
                        accessibilityLabel: "Translate to English"
                    )
                }
            }

            PreferenceSection(title: "Application") {
                PreferenceRow(
                    title: "Auto-paste transcription",
                    subtitle: "Automatically paste the transcribed text wherever your cursor is",
                    controlColumnWidth: GistDesign.Size.preferenceCompactControlColumnWidth
                ) {
                    OlmaFigmaCheckboxButton(
                        isOn: $viewModel.pasteResultText,
                        accessibilityLabel: "Auto-paste transcription"
                    )
                }

                PreferenceRow(
                    title: "Recorder pill",
                    subtitle: "Default shows mode and controls. Minimal shows just the brand icon."
                ) {
                    PreferenceSegmentedSelector(
                        selection: $viewModel.recorderPillStyle,
                        options: [
                            .init(title: "Default", value: "default"),
                            .init(title: "Minimal", value: "minimal")
                        ],
                        width: 180
                    )
                }

                PreferenceRow(
                    title: "Recorder position",
                    subtitle: "Where the recording pill appears on screen."
                ) {
                    PreferenceSegmentedSelector(
                        selection: $viewModel.indicatorSnapPosition,
                        options: [
                            .init(title: "Top", value: "top"),
                            .init(title: "Bottom", value: "bottom")
                        ],
                        width: 180
                    )
                }

                PreferenceRow(
                    title: "Play sound cues",
                    subtitle: "Plays when recording starts, stops, completes, or fails",
                    controlColumnWidth: GistDesign.Size.preferenceCompactControlColumnWidth
                ) {
                    OlmaFigmaCheckboxButton(
                        isOn: $viewModel.soundCuesEnabled,
                        accessibilityLabel: "Play sound cues"
                    )
                }
            }

            PreferenceSection(title: "Appearance") {
                PreferenceRow(
                    title: "Theme",
                    subtitle: "Match the system, or always use light or dark."
                ) {
                    PreferenceSegmentedSelector(
                        selection: $appearanceMode,
                        options: [
                            .init(title: "System", value: AppearanceMode.system),
                            .init(title: "Light", value: AppearanceMode.light),
                            .init(title: "Dark", value: AppearanceMode.dark)
                        ],
                        width: 240
                    )
                }
            }
        }
    }

    private var preferencesPanel: some View {
        configurationPanel
    }

}

private struct ModesPanel: View {
    @ObservedObject var modeStore: ModeStore
    @Binding var selectedModeKey: String
    @ObservedObject var settingsViewModel: SettingsViewModel
    @ObservedObject private var aiAvailability = AppleIntelligenceAvailabilityModel.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: GistDesign.Spacing.sectionGap) {
            VStack(spacing: 0) {
                Divider()
                    .opacity(0.5)
                ForEach(modeStore.modes) { mode in
                    let gate = mode.availabilityGate(aiAvailability.availability)
                    ModeListRow(
                        mode: mode,
                        isSelected: mode.key == modeStore.selectedModeKey,
                        gate: gate
                    ) {
                        switch gate {
                        case .blockedDisabled:
                            break
                        case .blockedActionable:
                            // Don't switch to it; prompt to enable Apple Intelligence.
                            AppleIntelligencePresenter.shared.present(aiAvailability.availability)
                        case .selectable:
                            modeStore.selectMode(mode.key)
                            selectedModeKey = modeStore.selectedModeKey
                        }
                    }
                }
            }

            if modeStore.selectedMode.type == "email" {
                EmailOptionsSection(viewModel: settingsViewModel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct EmailOptionsSection: View {
    @ObservedObject var viewModel: SettingsViewModel
    @Environment(\.colorScheme) private var colorScheme

    private let greetingOptions = ["Hi", "Hey", "Hello"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Email options")
                .font(GistDesign.Font.body)
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))

            VStack(spacing: 0) {
                Divider()
                    .opacity(0.5)

                PreferenceRow(
                    title: "Greeting",
                    subtitle: "How emails begin (e.g. \"Hi Alex,\")"
                ) {
                    PreferenceMenuSelector(
                        title: viewModel.emailGreeting,
                        width: 130
                    ) {
                        ForEach(greetingOptions, id: \.self) { option in
                            Button {
                                viewModel.emailGreeting = option
                            } label: {
                                HStack {
                                    Text(option)
                                    Spacer()
                                    SelectionCheckbox(isSelected: viewModel.emailGreeting == option)
                                }
                            }
                            .accessibilityAddTraits(viewModel.emailGreeting == option ? .isSelected : [])
                        }
                    }
                }

                PreferenceRow(
                    title: "Sign-off",
                    subtitle: "Your name. Leave blank to end with \"Thanks\"."
                ) {
                    TextField("e.g. Your name", text: $viewModel.emailSignoff)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ModeListRow: View {
    let mode: DictationMode
    let isSelected: Bool
    let gate: DictationMode.AvailabilityGate
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var isDisabled: Bool {
        if case .blockedDisabled = gate { return true }
        return false
    }

    /// What to show under the description: the actionable/blocked reason when the
    /// model can't run, otherwise the plain "Requires Apple Intelligence" note.
    private var requirementNote: String? {
        gate.reason ?? (mode.requiresAppleIntelligence ? "Requires Apple Intelligence" : nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: GistDesign.Spacing.titleSubtitleGap) {
                    Text(mode.name)
                        .font(GistDesign.Font.body)
                        .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))

                    if let description = mode.description, !description.isEmpty {
                        Text(description)
                            .font(GistDesign.Font.caption)
                            .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                            .lineSpacing(GistDesign.Spacing.subtitleLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let requirementNote {
                        Text(requirementNote)
                            .font(GistDesign.Font.caption)
                            .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                            .opacity(0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !isDisabled {
                    OlmaFigmaCheckbox(isSelected: isSelected, onDarkBackground: false)
                }
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: GistDesign.Size.settingsRowMinHeight)

            Divider()
                .opacity(0.5)
        }
        .opacity(isDisabled ? 0.45 : 1.0)
        .contentShape(Rectangle())
        // A transparent fill Button gives the row keyboard focus and VoiceOver
        // activation. It sits over the (non-interactive) labels, so taps land here
        // exactly as the old onTapGesture did, with no visual change.
        .overlay {
            Button {
                guard !isDisabled else { return }
                action()
            } label: {
                Color.clear
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mode.name)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
        .pointerCursor()
    }
}

private struct OlmaFigmaCheckbox: View {
    let isSelected: Bool
    var onDarkBackground: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    private var uncheckedBorder: Color {
        onDarkBackground
            ? Color.olmaWarmWhite.opacity(0.5)
            : ThemePalette.cardBorder(colorScheme)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isSelected ? ThemePalette.warmDark : Color.clear)
            .frame(width: 20, height: 20)
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isSelected ? ThemePalette.warmDark : uncheckedBorder, lineWidth: 1)
            }
            .overlay {
                if isSelected {
                    OlmaCheck(color: .olmaWarmWhite, size: 12)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct OlmaFigmaCheckboxButton: View {
    @Binding var isOn: Bool
    var accessibilityLabel: String? = nil

    var body: some View {
        OlmaToggle(isOn: $isOn, accessibilityLabel: accessibilityLabel)
    }
}

struct OlmaToggle: View {
    @Binding var isOn: Bool
    /// What this switch controls, e.g. "Auto-paste transcription". Spoken by
    /// VoiceOver so the control is not announced as an unlabelled switch.
    var accessibilityLabel: String? = nil
    @Environment(\.colorScheme) private var colorScheme

    private let width: CGFloat = 36
    private let height: CGFloat = 20
    private let knobSize: CGFloat = 16

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                .fill(isOn ? ThemePalette.primaryAccent(colorScheme) : ThemePalette.controlSurface(colorScheme))
                .frame(width: width, height: height)

            Circle()
                .fill(isOn ? ThemePalette.primaryAccentInk(colorScheme) : Color.white)
                .frame(width: knobSize, height: knobSize)
                .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
                .padding(2)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                isOn.toggle()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel ?? "")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction {
            withAnimation(.easeInOut(duration: 0.2)) {
                isOn.toggle()
            }
        }
    }
}

private struct SelectionCheckbox: View {
    let isSelected: Bool

    var body: some View {
        OlmaFigmaCheckbox(isSelected: isSelected, onDarkBackground: false)
    }
}

private struct PreferenceMenuSelector<Content: View>: View {
    let title: String
    let width: CGFloat
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(GistDesign.Font.body)
                    .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                    .lineLimit(1)

                Spacer(minLength: 8)

                DropdownCaret(color: ThemePalette.sidebarGreyMid(colorScheme))
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: GistDesign.Size.controlHeight)
            .background(ThemePalette.controlSurface(colorScheme), in: RoundedRectangle(cornerRadius: GistDesign.Radius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(OlmaButtonStyle())
    }
}

private struct PreferenceSegmentedSelector<Value: Hashable>: View {
    struct Option: Identifiable {
        let title: String
        let value: Value

        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selection = option.value
                    }
                } label: {
                    Text(option.title)
                        .font(GistDesign.Font.body)
                        .foregroundColor(selection == option.value ? ThemePalette.primaryAccentInk(colorScheme) : ThemePalette.sidebarGreyBody(colorScheme))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: GistDesign.Size.controlHeight - 4)
                        .background {
                            if selection == option.value {
                                RoundedRectangle(cornerRadius: GistDesign.Radius.badge, style: .continuous)
                                    .fill(ThemePalette.primaryAccent(colorScheme))
                                    .matchedGeometryEffect(id: "segmentBackground", in: selectionNamespace)
                            }
                        }
                }
                .buttonStyle(OlmaButtonStyle())
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selection == option.value ? [.isButton, .isSelected] : .isButton)
                .animation(.easeInOut(duration: 0.2), value: selection)
            }
        }
        .padding(2)
        .frame(width: width, height: GistDesign.Size.controlHeight)
        .background(ThemePalette.controlSurface(colorScheme), in: RoundedRectangle(cornerRadius: GistDesign.Radius.control, style: .continuous))
    }
}

private struct DictionaryEntry: Identifiable {
    enum Kind {
        case word
        case replacement
    }

    let kind: Kind
    let source: String
    let target: String?

    var id: String {
        switch kind {
        case .word:
            return "word:\(source)"
        case .replacement:
            return "replacement:\(source)=>\(target ?? "")"
        }
    }
}

private struct DictionaryPanel: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var sourceText = ""
    @State private var replacementText = ""
    @Environment(\.colorScheme) private var colorScheme

    private var vocabularyEntries: [DictionaryEntry] {
        viewModel.vocabularyText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { DictionaryEntry(kind: .word, source: $0, target: nil) }
    }

    private var replacementEntries: [DictionaryEntry] {
        viewModel.replacementsText
            .components(separatedBy: .newlines)
            .compactMap { line -> DictionaryEntry? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      let range = trimmed.range(of: "=>") else { return nil }

                let source = trimmed[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                let target = trimmed[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !source.isEmpty, !target.isEmpty else { return nil }

                return DictionaryEntry(kind: .replacement, source: source, target: target)
            }
    }

    private var allEntries: [DictionaryEntry] {
        replacementEntries + vocabularyEntries
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            dictionaryComposer

            VStack(alignment: .leading, spacing: 0) {
                if allEntries.isEmpty {
                    Spacer(minLength: 72)
                    DictionaryEmptyState()
                } else {
                    dictionaryList
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .topLeading
        )
    }

    private var dictionaryComposer: some View {
        HStack(spacing: 12) {
            TextField("Type a word", text: $sourceText)
                .textFieldStyle(.plain)
                .font(GistDesign.Font.body)
                .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                .onSubmit(addEntry)

            Button {
                addEntry()
            } label: {
                HStack(spacing: 6) {
                    Text(replacementText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Add word" : "Replace")
                        .font(GistDesign.Font.body)
                    Keycap(symbol: "return")
                }
                .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme))
            }
            .buttonStyle(OlmaButtonStyle())
            .disabled(sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            TextField("Replace with…", text: $replacementText)
                .textFieldStyle(.plain)
                .font(GistDesign.Font.body)
                .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                .frame(width: 180)
                .onSubmit(addEntry)
        }
            .padding(.horizontal, 16)
            .frame(height: 42)
            .gistPanel(cornerRadius: GistDesign.Radius.control)
    }

    private var dictionaryList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(allEntries) { entry in
                DictionaryEntryRow(entry: entry) {
                    delete(entry)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func addEntry() {
        let source = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = replacementText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }

        if target.isEmpty {
            appendLine(source, to: \.vocabularyText)
        } else {
            appendLine("\(source) => \(target)", to: \.replacementsText)
        }

        sourceText = ""
        replacementText = ""
    }

    private func appendLine(_ line: String, to keyPath: ReferenceWritableKeyPath<SettingsViewModel, String>) {
        let existing = viewModel[keyPath: keyPath].trimmingCharacters(in: .whitespacesAndNewlines)
        // Idempotent add: skip if this exact entry already exists. Two identical lines
        // would otherwise create two DictionaryEntry rows with the same content-derived
        // id (undefined behaviour in ForEach) and make delete remove both (#84).
        let alreadyPresent = existing
            .components(separatedBy: .newlines)
            .contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == line }
        guard !alreadyPresent else { return }
        viewModel[keyPath: keyPath] = existing.isEmpty ? line : "\(existing)\n\(line)"
    }

    private func delete(_ entry: DictionaryEntry) {
        switch entry.kind {
        case .word:
            viewModel.vocabularyText = viewModel.vocabularyText
                .components(separatedBy: .newlines)
                .filter { $0.trimmingCharacters(in: .whitespacesAndNewlines) != entry.source }
                .joined(separator: "\n")
        case .replacement:
            viewModel.replacementsText = viewModel.replacementsText
                .components(separatedBy: .newlines)
                .filter { line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed != "\(entry.source) => \(entry.target ?? "")"
                }
                .joined(separator: "\n")
        }
    }
}

private struct DictionaryEntryRow: View {
    let entry: DictionaryEntry
    let onDelete: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(entry.source)
                    .font(GistDesign.Font.body)
                    .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme))
                    .lineLimit(1)

                // A vocabulary entry (word only, no replacement) gets a faint "word"
                // tag so it reads as an intentional custom word rather than a
                // half-finished replacement.
                if entry.kind == .word {
                    Text("word")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(ThemePalette.sidebarGreyLight(colorScheme).opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: GistDesign.Radius.badge))
                }

                if let target = entry.target {
                    OlmaIconView(
                        name: "OlmaIconArrowRight",
                        size: 14,
                        color: ThemePalette.sidebarGreyBody(colorScheme)
                    )
                        .frame(width: 26, height: 24)
                        .background(ThemePalette.sidebarGreyLight(colorScheme).opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: GistDesign.Radius.badge))

                    Text(target)
                        .font(GistDesign.Font.body)
                        .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme))
                        .lineLimit(1)
                }

                Spacer()

                Button(role: .destructive, action: onDelete) {
                    OlmaIconView(
                        name: "OlmaIconTrash",
                        size: 13,
                        color: ThemePalette.sidebarGreyMid(colorScheme)
                    )
                    .frame(width: 24, height: 24)
                }
                .buttonStyle(OlmaIconButtonStyle())
                .olmaTooltip("Delete entry")
                .accessibilityLabel("Delete entry")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .contentShape(Rectangle())

            Divider().opacity(0.5)
        }
    }
}

private struct Keycap: View {
    let symbol: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .regular))
            .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme))
            .frame(width: 24, height: 22)
            .background(ThemePalette.sidebarGreyLight(colorScheme).opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: GistDesign.Radius.badge))
    }
}

private struct DictionaryEmptyState: View {
    var body: some View {
        CenteredEmptyState(
            title: "Add your first word",
            description: "Teach Olma names, company names, acronyms, or jargon so it transcribes them correctly."
        )
    }
}

private struct CenteredEmptyState: View {
    let title: String
    let description: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(GistDesign.Font.bodyEmphasis)
                .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme).opacity(0.88))

            Text(description)
                .font(GistDesign.Font.caption)
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme).opacity(0.86))
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
    }
}

struct PreferenceSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PreferenceRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    var controlColumnWidth: CGFloat = GistDesign.Size.preferenceControlColumnWidth
    @ViewBuilder var control: Control
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: GistDesign.Spacing.titleSubtitleGap) {
                    Text(title)
                        .font(GistDesign.Font.body)
                        .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))

                    if let subtitle {
                        Text(subtitle)
                            .font(GistDesign.Font.caption)
                            .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                            .lineSpacing(GistDesign.Spacing.subtitleLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 16)

                control
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(
                        width: controlColumnWidth,
                        alignment: .trailing
                    )
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: GistDesign.Size.settingsRowMinHeight)

            Divider()
                .opacity(0.5)
        }
    }
}

struct PreferenceInfoRow: View {
    let title: String
    let subtitle: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: GistDesign.Spacing.titleSubtitleGap) {
                Text(title)
                    .font(GistDesign.Font.body)
                    .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))

                Text(subtitle)
                    .font(GistDesign.Font.caption)
                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                    .lineSpacing(GistDesign.Spacing.subtitleLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: GistDesign.Size.settingsRowMinHeight)

            Divider()
                .opacity(0.5)
        }
    }
}

struct PreferenceDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(ThemePalette.cardBorder(colorScheme))
            .frame(height: 1)
    }
}


struct RecordingActionIcon: View {
    let systemName: String
    var assetName: String? = nil
    var role: ButtonRole? = nil
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(role: role, action: action) {
            if let assetName {
                OlmaIconView(
                    name: assetName,
                    size: 32,
                    color: ThemePalette.sidebarGreyMid(colorScheme)
                )
                .frame(width: 38, height: 38)
            } else {
                Image(systemName: systemName)
                    .font(.system(size: 32, weight: .regular))
                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                    .frame(width: 38, height: 38)
            }
        }
        .buttonStyle(OlmaIconButtonStyle())
    }
}

struct RecordingDetailHeader: View {
    let recording: Recording
    let onDelete: () -> Void
    @State private var isDeleteHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            Text(RecordingDetailView.metadataText(for: recording))
                .font(GistDesign.Font.pageTitle)
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                .lineLimit(1)

            Spacer()

            Button(role: .destructive, action: onDelete) {
                Text("Delete")
                    .font(GistDesign.Font.pageTitle)
                    .foregroundColor(isDeleteHovered
                        ? ThemePalette.sidebarGreyBody(colorScheme)
                        : ThemePalette.sidebarGreyMid(colorScheme))
            }
            .buttonStyle(OlmaButtonStyle())
            .pointerCursor()
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.12)) {
                    isDeleteHovered = hovering
                }
            }
        }
    }
}

struct RecordingDetailView: View {
    let recording: Recording
    let searchQuery: String
    var onRetry: (Recording) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var isCopyHovered = false

    // Only a completed recording holds real transcript text. For every other
    // status `recording.transcription` is a placeholder or failure message, so
    // copying it would put an error string on the clipboard (issue #46).
    private var hasCopyableTranscript: Bool {
        recording.status == .completed
    }

    /// Offer "Try again" only for a failed recording whose source audio still
    /// exists on disk (the move-failed case has nothing to retry from).
    private var canRetry: Bool {
        recording.status == .failed
            && FileManager.default.fileExists(atPath: recording.url.path)
    }

    private var isRetrying: Bool {
        recording.status == .transcribing || recording.status == .converting
    }

    private var normalizedTranscript: String {
        TextUtil.normalizeTranscriptForDisplay(recording.transcription)
    }

    // Allocating a fresh `RelativeDateTimeFormatter` per recording cell was
    // surfacing in CPU samples on sidebar renders. Reuse one instance.
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    static func metadataText(for recording: Recording) -> String {
        let dateText = relativeDateFormatter.localizedString(for: recording.timestamp, relativeTo: Date())
        let durationText = TextUtil.formatDuration(recording.duration)
        let wordCount = TextUtil.wordCount(recording.transcription)
        let wordLabel = wordCount == 1 ? "word" : "words"

        return "\(dateText) • \(durationText) • \(wordCount) \(wordLabel)"
    }

    var body: some View {
        VStack(alignment: .center, spacing: 34) {
            if hasCopyableTranscript {
                Button {
                    ClipboardUtil.copyText(recording.transcription)
                    didCopy = true
                    copyResetTask?.cancel()
                    copyResetTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        guard !Task.isCancelled else { return }
                        didCopy = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        OlmaIconView(
                            name: "OlmaIconCopy",
                            size: 14,
                            color: isCopyHovered
                                ? ThemePalette.sidebarGreyBody(colorScheme)
                                : ThemePalette.sidebarGreyMid(colorScheme)
                        )
                        Text(didCopy ? "Copied" : "Copy")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundColor(isCopyHovered
                                ? ThemePalette.sidebarGreyBody(colorScheme)
                                : ThemePalette.sidebarGreyMid(colorScheme))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overlay {
                        RoundedRectangle(cornerRadius: GistDesign.Radius.control, style: .continuous)
                            .stroke(ThemePalette.cardBorder(colorScheme), lineWidth: 1)
                    }
                }
                .buttonStyle(OlmaButtonStyle())
                .pointerCursor()
                .olmaTooltip("Copy transcript")
                .animation(.easeInOut(duration: 0.18), value: didCopy)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.12)) {
                        isCopyHovered = hovering
                    }
                }
            }

            detailTranscript
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var detailTranscript: some View {
        if isRetrying {
            Text("Transcribing…")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 530, alignment: .center)
        } else if recording.status == .failed {
            VStack(spacing: 14) {
                Text(recording.transcription)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 530, alignment: .center)

                if canRetry {
                    Button { onRetry(recording) } label: {
                        Text("Try again")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundColor(ThemePalette.linkText(colorScheme))
                    }
                    .buttonStyle(OlmaButtonStyle())
                    .pointerCursor()
                }
            }
        } else {
            Text(normalizedTranscript)
                .font(.system(size: 14, weight: .regular))
                .lineSpacing(8.4)
                .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme))
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .frame(maxWidth: 530, alignment: .leading)
                .padding(24)
        }
    }
}

struct TranscriptionView: View {
    let transcribedText: String
    let searchQuery: String
    @Binding var isExpanded: Bool
    @Environment(\.colorScheme) private var colorScheme

    @State private var highlightedAttributedString: AttributedString?
    @State private var computeTask: Task<Void, Never>?
    @State private var highlightPulse: Double = 1.0

    private var hasMoreLines: Bool {
        !transcribedText.isEmpty && transcribedText.count > 150
    }

    private var highlightedText: Text {
        guard !searchQuery.isEmpty else {
            return Text(transcribedText)
        }
        if let attributed = highlightedAttributedString {
            return Text(attributed)
        }
        return Text(transcribedText)
    }

    private func computeHighlighting() {
        computeTask?.cancel()

        guard !searchQuery.isEmpty else {
            highlightedAttributedString = nil
            return
        }

        let text = transcribedText
        let query = searchQuery

        computeTask = Task.detached(priority: .userInitiated) {
            var attributedString = AttributedString(text)
            let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

            var searchStartIndex = text.startIndex
            while let range = text.range(of: query, options: searchOptions, range: searchStartIndex..<text.endIndex) {
                guard !Task.isCancelled else { return }
                if let attributedRange = Range(range, in: attributedString) {
                    attributedString[attributedRange].backgroundColor = .yellow
                    attributedString[attributedRange].foregroundColor = .black
                }
                searchStartIndex = range.upperBound
            }

            guard !Task.isCancelled else { return }

            await MainActor.run {
                self.highlightedAttributedString = attributedString
                self.pulseHighlight()
            }
        }
    }

    private func pulseHighlight() {
        highlightPulse = 0.4
        withAnimation(.easeOut(duration: 0.45)) {
            highlightPulse = 1.0
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if isExpanded {
                    ScrollView {
                        highlightedText
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .opacity(highlightPulse)
                    }
                    .frame(maxHeight: 200)
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        TapGesture()
                            .onEnded {
                                if hasMoreLines {
                                    isExpanded.toggle()
                                }
                            }
                    )
                } else {
                    if hasMoreLines {
                        Button(action: { isExpanded.toggle() }) {
                        highlightedText
                            .font(.body)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                        }
                        .buttonStyle(OlmaButtonStyle())
                    } else {
                        highlightedText
                            .font(.body)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(8)

            if hasMoreLines {
                Button(action: { isExpanded.toggle() }) {
                    HStack(spacing: 4) {
                        Text(isExpanded ? "Show less" : "Show more")
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    }
                    .foregroundColor(ThemePalette.linkText(colorScheme))
                    .font(.footnote)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            computeHighlighting()
        }
        .onChange(of: searchQuery) { _, _ in
            computeHighlighting()
        }
        .onChange(of: transcribedText) { _, _ in
            computeHighlighting()
        }
        .onDisappear {
            computeTask?.cancel()
        }
    }
}

/// Shown inside the microphone picker popovers when no input device is found.
/// Gives the user a one-line explanation and a way into the macOS Sound settings,
/// rather than a dead-end "No microphones available" label. The picker re-queries
/// on device-change notifications, so reconnecting a mic refreshes it automatically.
private struct NoMicrophonesEmptyState: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No microphone detected. Connect one, or open Sound settings.")
                .font(GistDesign.Font.caption)
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            Button("Open Sound Settings") {
                if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.sound?input")
                {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(OlmaButtonStyle())
            .foregroundColor(ThemePalette.linkText(colorScheme))
        }
        .padding()
    }
}

/// Shown in the History pane when nothing is selected (navigated there directly,
/// or the previously selected recording was deleted), instead of a blank panel.
private struct HistoryEmptyState: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            Text("No recording selected")
                .font(GistDesign.Font.body)
                .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
            Text("Pick a recording from the list to see its transcript here.")
                .font(GistDesign.Font.caption)
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

#if DEBUG
#Preview("No microphones empty state") {
    NoMicrophonesEmptyState()
        .frame(minWidth: 240)
}
#endif

struct MicrophonePickerIconView: View {
    @ObservedObject var microphoneService: MicrophoneService
    @State private var showMenu = false
    @Environment(\.colorScheme) private var colorScheme

    private var builtInMicrophones: [MicrophoneService.AudioDevice] {
        microphoneService.availableMicrophones.filter { $0.isBuiltIn }
    }

    private var externalMicrophones: [MicrophoneService.AudioDevice] {
        microphoneService.availableMicrophones.filter { !$0.isBuiltIn }
    }

    private var rawName: String {
        microphoneService.currentMicrophone?.displayName ?? "No microphone"
    }

    /// Compact label for the pill — strips common suffixes and truncates so long device
    /// names ("Jermaine's MacBook Pro Microphone") don't blow out the header layout.
    private var currentName: String {
        var name = rawName
        let suffixes = [" Microphone", " (Built-in)", " Default Audio Device"]
        for suffix in suffixes where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        let maxLength = 18
        if name.count > maxLength {
            return String(name.prefix(maxLength - 1)) + "…"
        }
        return name
    }

    var body: some View {
        Button(action: {
            showMenu.toggle()
        }) {
            HeaderSelectorPill(label: "Mic", title: currentName)
        }
        .buttonStyle(OlmaButtonStyle())
        .help("Select microphone: \(rawName)")
        .popover(isPresented: $showMenu, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                if microphoneService.availableMicrophones.isEmpty {
                    NoMicrophonesEmptyState()
                } else {
                    ForEach(builtInMicrophones) { microphone in
                        Button(action: {
                            microphoneService.selectMicrophone(microphone)
                            showMenu = false
                        }) {
                            HStack {
                                Text(microphone.displayName)
                                Spacer()
                                if let current = microphoneService.currentMicrophone,
                                   current.id == microphone.id {
                                    OlmaCheck(color: ThemePalette.sidebarGreyBody(colorScheme), size: 12)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(OlmaButtonStyle())
                        .accessibilityAddTraits(microphoneService.currentMicrophone?.id == microphone.id ? [.isButton, .isSelected] : .isButton)
                    }

                    if !builtInMicrophones.isEmpty && !externalMicrophones.isEmpty {
                        Divider()
                            .padding(.vertical, 4)
                    }

                    ForEach(externalMicrophones) { microphone in
                        Button(action: {
                            microphoneService.selectMicrophone(microphone)
                            showMenu = false
                        }) {
                            HStack {
                                Text(microphone.displayName)
                                Spacer()
                                if let current = microphoneService.currentMicrophone,
                                   current.id == microphone.id {
                                    OlmaCheck(color: ThemePalette.sidebarGreyBody(colorScheme), size: 12)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(OlmaButtonStyle())
                        .accessibilityAddTraits(microphoneService.currentMicrophone?.id == microphone.id ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
            .frame(minWidth: 200)
            .padding(.vertical, 8)
        }
    }
}

struct MicrophoneHeaderPicker: View {
    @ObservedObject var microphoneService: MicrophoneService
    @State private var showMenu = false
    @Environment(\.colorScheme) private var colorScheme

    private var builtInMicrophones: [MicrophoneService.AudioDevice] {
        microphoneService.availableMicrophones.filter { $0.isBuiltIn }
    }

    private var externalMicrophones: [MicrophoneService.AudioDevice] {
        microphoneService.availableMicrophones.filter { !$0.isBuiltIn }
    }

    private var currentName: String {
        microphoneService.currentMicrophone?.displayName ?? "No microphone"
    }

    var body: some View {
        Button {
            showMenu.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: microphoneService.availableMicrophones.isEmpty ? "mic.slash" : "mic")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))

            Text(currentName)
                    .font(GistDesign.Font.body)
                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                    .lineLimit(1)
                    .truncationMode(.tail)

                DropdownCaret(color: ThemePalette.sidebarGreyLight(colorScheme))
            }
            .padding(.horizontal, 9)
            .frame(height: GistDesign.Size.controlHeight)
            .gistPillSurface()
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(OlmaButtonStyle())
        .help("Select microphone: \(currentName)")
        .popover(isPresented: $showMenu, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                if microphoneService.availableMicrophones.isEmpty {
                    NoMicrophonesEmptyState()
                } else {
                    ForEach(builtInMicrophones) { microphone in
                        microphoneButton(microphone)
                    }

                    if !builtInMicrophones.isEmpty && !externalMicrophones.isEmpty {
                        Divider()
                            .padding(.vertical, 4)
                    }

                    ForEach(externalMicrophones) { microphone in
                        microphoneButton(microphone)
                    }
                }
            }
            .frame(minWidth: 240)
            .padding(.vertical, 8)
        }
    }

    private func microphoneButton(_ microphone: MicrophoneService.AudioDevice) -> some View {
        Button {
            microphoneService.selectMicrophone(microphone)
            showMenu = false
        } label: {
            HStack {
                Text(microphone.displayName)
                Spacer()
                if microphoneService.currentMicrophone?.id == microphone.id {
                    OlmaCheck(color: ThemePalette.sidebarGreyBody(colorScheme), size: 12)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(OlmaButtonStyle())
        .accessibilityAddTraits(microphoneService.currentMicrophone?.id == microphone.id ? [.isButton, .isSelected] : .isButton)
    }
}

struct GistHeader: View {
    let title: String
    let showsControls: Bool
    var showsModeSelector: Bool = true
    var microphoneService: MicrophoneService? = nil
    var recordShortcutDescription: String? = nil
    @ObservedObject var modeStore: ModeStore
    @ObservedObject var settingsViewModel: SettingsViewModel
    @ObservedObject private var aiAvailability = AppleIntelligenceAvailabilityModel.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var showModeMenu = false
    @State private var showModelMenu = false

    var body: some View {
        ZStack {
            // Center: "Start recording" prompt with shortcut. Geometrically centred regardless
            // of the asymmetric widths of the left/right control clusters.
            if let shortcut = recordShortcutDescription {
                Button {
                    ShortcutManager.shared.toggleRecording()
                } label: {
                    HStack(spacing: 8) {
                        Text("Speak")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme).opacity(0.85))

                        if !shortcut.isEmpty {
                            Text(shortcut)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme).opacity(0.85))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(ThemePalette.controlSurface(colorScheme))
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(ThemePalette.cardBorder(colorScheme).opacity(0.6), lineWidth: 1)
                                }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(OlmaButtonStyle())
                .pointerCursor()
            }

            HStack(alignment: .center, spacing: 8) {
                // Left: mic picker. Negative leading padding cancels the pill's internal
                // horizontal padding so its text aligns with the page label gutter.
                if let microphoneService, showsControls {
                    MicrophonePickerIconView(microphoneService: microphoneService)
                        .padding(.leading, -11)
                }

                Text(title)
                    .font(GistDesign.Font.pageTitle)
                    .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if showsControls {
                    HStack(spacing: 8) {
                        if showsModeSelector {
                        Button {
                            showModeMenu.toggle()
                        } label: {
                            HeaderSelectorPill(
                                label: "Mode",
                                title: modeStore.selectedMode.name
                            )
                        }
                        .buttonStyle(OlmaButtonStyle())
                        .fixedSize()
                        .help("Select mode: \(modeStore.selectedMode.name)")
                        .popover(isPresented: $showModeMenu, arrowEdge: .top) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(modeStore.modes) { mode in
                                    let gate = mode.availabilityGate(aiAvailability.availability)
                                    // Hard-disable (greyed, not tappable) for ineligible
                                    // devices. Actionable states stay tappable so the tap
                                    // can prompt to enable AI.
                                    let hardDisabled: Bool = {
                                        if case .blockedDisabled = gate { return true }
                                        return false
                                    }()
                                    let reason: String? = gate.reason
                                    Button {
                                        guard !hardDisabled else { return }
                                        // selectMode commits only when usable; otherwise prompts.
                                        modeStore.selectMode(mode.key)
                                        showModeMenu = false
                                    } label: {
                                        HStack {
                                            Text(mode.name)
                                                .foregroundColor(ThemePalette.sidebarGreyBody(colorScheme).opacity(hardDisabled ? 0.4 : 1.0))
                                            Spacer()
                                            if let reason {
                                                Text(reason)
                                                    .font(.system(size: 11))
                                                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                                            } else {
                                                SelectionCheckbox(isSelected: mode.key == modeStore.selectedModeKey)
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(OlmaButtonStyle())
                                    .disabled(hardDisabled)
                                    .accessibilityAddTraits(mode.key == modeStore.selectedModeKey ? [.isButton, .isSelected] : .isButton)
                                }
                            }
                            .frame(minWidth: 180)
                            .padding(.vertical, 8)
                        }
                    }

                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            }
        }
        .padding(.top, 2)
    }
}

struct SidebarToggleButton: View {
    let isCollapsed: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            OlmaIconView(
                name: isCollapsed ? "OlmaIconSidebarRight" : "OlmaIconSidebarLeft",
                size: 18,
                color: ThemePalette.sidebarGreyMid(colorScheme)
            )
            .frame(width: 30, height: 30)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(OlmaButtonStyle())
        .olmaTooltip(isCollapsed ? "Show sidebar" : "Hide sidebar", edge: .bottom)
        .accessibilityLabel(isCollapsed ? "Show sidebar" : "Hide sidebar")
    }
}


struct HeaderSelectorPill: View {
    let label: String
    let title: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let resolvedTitle = title.isEmpty ? "Unknown" : title

        HStack(spacing: 4) {
            Text(label)
                .foregroundColor(Color(red: 169/255, green: 162/255, blue: 157/255))

            Text(resolvedTitle)
                .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                .lineLimit(1)

            DropdownCaret(color: ThemePalette.sidebarGreyLight(colorScheme))
        }
        .font(.system(size: 14, weight: .regular))
        .frame(height: 20)
        .contentShape(Rectangle())
    }
}

struct FaintSelectorPill: View {
    let label: String
    let title: String
    var minWidth: CGFloat? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundColor(Color(red: 169/255, green: 162/255, blue: 157/255))

            Text(title.isEmpty ? "Unknown" : title)
                .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                .lineLimit(1)

            DropdownCaret(color: ThemePalette.sidebarGreyMid(colorScheme))
        }
        .font(.system(size: 14, weight: .regular))
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(minWidth: minWidth)
        .background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.10))
        }
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

extension View {
    func gistPanel(cornerRadius: CGFloat = GistDesign.Radius.panel) -> some View {
        modifier(GistPanelModifier(cornerRadius: cornerRadius))
    }

    func gistControlSurface(cornerRadius: CGFloat = GistDesign.Radius.control) -> some View {
        modifier(GistControlSurfaceModifier(cornerRadius: cornerRadius))
    }

    func gistPillSurface(cornerRadius: CGFloat = GistDesign.Radius.control) -> some View {
        modifier(GistPillSurfaceModifier(cornerRadius: cornerRadius))
    }

    func olmaFigmaRowSurface(isSelected: Bool = false) -> some View {
        modifier(OlmaFigmaRowSurfaceModifier(isSelected: isSelected))
    }

    func gistGlass(
        cornerRadius: CGFloat,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(GistLegacySurfaceModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }
}

private struct OlmaFigmaRowSurfaceModifier: ViewModifier {
    let isSelected: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: GistDesign.Radius.figmaRow, style: .continuous)
                    .fill(Color.black.opacity(colorScheme == .dark ? 0.18 : 0.025))
            }
    }
}

private struct GistPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(ThemePalette.cardBackground(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(ThemePalette.cardBorder(colorScheme), lineWidth: 1)
            }
    }
}

private struct GistControlSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(ThemePalette.controlSurface(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(ThemePalette.controlBorder(colorScheme), lineWidth: 1)
            }
    }
}

private struct GistPillSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(Color.clear)
    }
}

private struct GistLegacySurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let interactive: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(tint ?? ThemePalette.controlSurface(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(ThemePalette.controlBorder(colorScheme), lineWidth: 1)
            }
    }
}


// MARK: - Home Dashboard

struct HomeDashboard: View {
    let shortcutDescription: String
    @ObservedObject private var statsStore = StatsStore.shared
    @Environment(\.colorScheme) private var colorScheme

    private var totalRecordedHours: Double {
        statsStore.lifetime.totalDurationSeconds / 3600.0
    }

    private var heatmapData: [Date: Double] {
        statsStore.heatmap
    }

    private var totalWords: Int {
        statsStore.lifetime.totalWords
    }

    /// Estimate of how much typing time the user saved by dictating instead.
    /// Baseline: 40 wpm typing.
    private var minutesSaved: Double {
        Double(totalWords) / 40.0
    }

    private var dailyWordCounts: [Double] {
        statsStore.recent14DaysWordCounts
    }

    private var dailyMinutesSaved: [Double] {
        dailyWordCounts.map { $0 / 40.0 }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                DashboardCard(
                    label: "Recording hours",
                    metric: formattedHours(totalRecordedHours),
                    metricSuffix: "hours",
                    bottomVisualizationPadding: 0
                ) {
                    ContributionHeatmap(values: heatmapData)
                        .frame(height: 100)
                }

                Divider().opacity(0.5)

                HStack(spacing: 0) {
                    DashboardCard(
                        label: "Words transcribed",
                        metric: formattedNumber(totalWords),
                        metricSuffix: "words"
                    ) {
                        Sparkline(values: dailyWordCounts)
                            .frame(height: 48)
                    }
                    .padding(.trailing, 24)

                    Divider()
                        .opacity(0.5)

                    DashboardCard(
                        label: "Time saved vs typing",
                        metric: formattedDurationFromMinutes(minutesSaved),
                        metricSuffix: nil
                    ) {
                        Sparkline(values: dailyMinutesSaved)
                            .frame(height: 48)
                    }
                    .padding(.leading, 24)
                }
                .fixedSize(horizontal: false, vertical: true)

                feedbackFooter
            }
            .padding(.horizontal, GistDesign.Spacing.pageX)
            .padding(.top, 0)
            .padding(.bottom, 40)
        }
        .overlay(alignment: .bottom) {
            OlmaFadeOverlay(edge: .bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var feedbackFooter: some View {
        HStack {
            Spacer()
            Button {
                if let url = FeedbackURL.current() {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text("Share feedback")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
            }
            .buttonStyle(OlmaButtonStyle())
            Spacer()
        }
        .padding(.top, 12)
    }

    private func formattedHours(_ value: Double) -> String {
        if value >= 100 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }

    private static let groupedNumberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f
    }()

    private func formattedNumber(_ value: Int) -> String {
        Self.groupedNumberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func formattedDurationFromMinutes(_ minutes: Double) -> String {
        let totalMinutes = Int(minutes.rounded())
        if totalMinutes < 60 {
            return "\(totalMinutes)m"
        }
        let hours = totalMinutes / 60
        let remaining = totalMinutes % 60
        if remaining == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(remaining)m"
    }
}

/// A simple bar sparkline for short time series. Bars scale relative to the max value
/// in the supplied series; an all-zero series renders as a flat low row.
struct Sparkline: View {
    let values: [Double]
    var spacing: CGFloat = 4

    @Environment(\.colorScheme) private var colorScheme

    private var maxValue: Double {
        max(values.max() ?? 0, 1)
    }

    var body: some View {
        GeometryReader { proxy in
            let count = max(values.count, 1)
            let totalSpacing = CGFloat(count - 1) * spacing
            let barWidth = max(2, (proxy.size.width - totalSpacing) / CGFloat(count))

            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(values.indices, id: \.self) { index in
                    let value = values[index]
                    let normalized = CGFloat(value / maxValue)
                    let height = max(3, normalized * proxy.size.height)
                    Rectangle()
                        .fill(value > 0
                              ? ThemePalette.primaryAccent(colorScheme).opacity(0.78)
                              : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)))
                        .frame(width: barWidth, height: height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

struct DashboardCard<Visualization: View>: View {
    let label: String
    let metric: String
    var metricSuffix: String? = nil
    var bottomVisualizationPadding: CGFloat = 12
    @ViewBuilder var visualization: () -> Visualization

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(metric)
                    .font(.custom("Maitree", size: 44))
                    .foregroundColor(ThemePalette.sidebarGreyDark(colorScheme))
                    .tracking(GistDesign.Font.heroTracking)
                if let suffix = metricSuffix {
                    Text(suffix)
                        .font(.custom("Maitree", size: 18))
                        .foregroundColor(ThemePalette.sidebarGreyMid(colorScheme))
                }
            }
            .padding(.bottom, 8)

            visualization()
                .padding(.bottom, bottomVisualizationPadding)
        }
        .padding(.top, 28)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// GitHub-style activity heatmap. Each column is a week; each row is a day of the week.
/// Values represent any per-day quantity (we use minutes recorded). Levels 0–4 are derived
/// from the value's percentile within the dataset so the chart adapts to the user's volume.
struct ContributionHeatmap: View {
    let values: [Date: Double]
    var weeks: Int = 52
    var spacing: CGFloat = 3
    var maxCellSize: CGFloat = 16

    @Environment(\.colorScheme) private var colorScheme

    // Recompute grid + maxValue once per `values` change instead of on every
    // body invocation. Was: 52×7 = 364 Calendar.date(byAdding:) ops + 364
    // dictionary maxValue scans per render.
    @State private var cachedGrid: [[DayCell]] = []
    @State private var cachedMaxValue: Double = 0

    private struct DayCell: Identifiable {
        let id: Date
        let date: Date
        let value: Double
    }

    private static func buildGrid(values: [Date: Double], weeks: Int) -> [[DayCell]] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        guard let weekStart = calendar.date(byAdding: .day, value: -(weekday - 1), to: today),
              let firstDay = calendar.date(byAdding: .day, value: -(weeks - 1) * 7, to: weekStart) else {
            return []
        }
        var columns: [[DayCell]] = []
        columns.reserveCapacity(weeks)
        for w in 0..<weeks {
            var column: [DayCell] = []
            column.reserveCapacity(7)
            for d in 0..<7 {
                if let cellDate = calendar.date(byAdding: .day, value: w * 7 + d, to: firstDay) {
                    let value = values[cellDate] ?? 0
                    column.append(DayCell(id: cellDate, date: cellDate, value: value))
                }
            }
            columns.append(column)
        }
        return columns
    }

    private func level(for value: Double) -> Int {
        guard cachedMaxValue > 0, value > 0 else { return 0 }
        let normalized = value / cachedMaxValue
        switch normalized {
        case 0.75...: return 4
        case 0.5..<0.75: return 3
        case 0.25..<0.5: return 2
        default: return 1
        }
    }

    private func color(for level: Int) -> Color {
        let accent = ThemePalette.primaryAccent(colorScheme)
        switch level {
        case 4: return accent.opacity(0.92)
        case 3: return accent.opacity(0.62)
        case 2: return accent.opacity(0.40)
        case 1: return accent.opacity(0.20)
        default: return colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.05)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let widthBased = (proxy.size.width - CGFloat(weeks - 1) * spacing) / CGFloat(weeks)
            let heightBased = (proxy.size.height - 6 * spacing) / 7
            let cellSize = max(2, min(maxCellSize, min(widthBased, heightBased)))

            HStack(alignment: .top, spacing: spacing) {
                ForEach(Array(cachedGrid.enumerated()), id: \.offset) { _, column in
                    VStack(spacing: spacing) {
                        ForEach(column) { cell in
                            Rectangle()
                                .fill(color(for: level(for: cell.value)))
                                .frame(width: cellSize, height: cellSize)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { recompute() }
        .onChange(of: values) { recompute() }
        .onChange(of: weeks) { recompute() }
        // The grid is hundreds of decorative cells. Collapse it into one element
        // with a short spoken summary so VoiceOver does not read every cell.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let activeDays = cachedGrid.reduce(0) { $0 + $1.filter { $0.value > 0 }.count }
        let dayWord = activeDays == 1 ? "day" : "days"
        return "Recording activity for the last \(weeks) weeks. \(activeDays) \(dayWord) with recordings."
    }

    private func recompute() {
        cachedGrid = Self.buildGrid(values: values, weeks: weeks)
        cachedMaxValue = values.values.max() ?? 0
    }
}

enum GistDesign {
    enum Radius {
        static let control: CGFloat = 10
        static let panel: CGFloat = 14
        static let card: CGFloat = 16
        static let badge: CGFloat = 6
        static let contentPane: CGFloat = 16
        static let figmaRow: CGFloat = 13
    }

    enum Padding {
        static let controlHorizontal: CGFloat = 10
    }

    enum Spacing {
        static let pageX: CGFloat = 32
        static let pageY: CGFloat = 4
        static let panelX: CGFloat = 24
        static let rowY: CGFloat = 24
        static let sectionGap: CGFloat = 22
        static let sectionTitleGap: CGFloat = 14
        static let cardGap: CGFloat = 10
        static let minimalRowY: CGFloat = 18
        static let titleSubtitleGap: CGFloat = 7
        static let subtitleLineSpacing: CGFloat = 1.5
        static let heroSectionGap: CGFloat = 28
        static let figmaRowGap: CGFloat = 16
    }

    enum Size {
        static let headerHeight: CGFloat = 60
        static let settingsRowMinHeight: CGFloat = 56
        static let controlHeight: CGFloat = 30
        static let contentMaxWidth: CGFloat = 720
        static let dictionaryPanelMinHeight: CGFloat = 610
        static let preferenceControlColumnWidth: CGFloat = 240
        static let preferenceCompactControlColumnWidth: CGFloat = 44
    }

    enum Font {
        static let pageTitle = SwiftUI.Font.system(size: 14, weight: .regular)
        static let heroTitle = SwiftUI.Font.custom("Maitree", size: 33)
        static let homeHeroTitle = SwiftUI.Font.custom("Maitree", size: 31)
        static let heroTracking: CGFloat = -0.33
        static let sectionTitle = SwiftUI.Font.system(size: 14, weight: .regular)
        static let body = SwiftUI.Font.system(size: 14, weight: .regular)
        static let bodyEmphasis = SwiftUI.Font.system(size: 13, weight: .regular)
        static let caption = SwiftUI.Font.system(size: 13, weight: .regular)
        static let sidebar = SwiftUI.Font.system(size: 13, weight: .regular)
        static let sidebarMeta = SwiftUI.Font.system(size: 12, weight: .regular)
    }

    enum Sidebar {
        static let width: CGFloat = 265
        static let edgePadding: CGFloat = 22
        static let contentOverlap: CGFloat = Radius.contentPane
        static let rowPadding = (horizontal: CGFloat(10), vertical: CGFloat(5))
        static let itemGap: CGFloat = 8
        static let navItemGap: CGFloat = 4
        static let dividerVerticalSpacing: CGFloat = 20
        static let sectionLabelBottomSpacing: CGFloat = 14
        static let recordingLabelBottomSpacing: CGFloat = 14
        static let footerBottomSpacing: CGFloat = 20
    }
}

enum ThemePalette {
    static let warmDark = Color.olmaAdaptive(
        light: (41.0 / 255.0, 37.0 / 255.0, 36.0 / 255.0), dark: (0.85, 0.85, 0.85))
    static let figmaInk = Color.olmaAdaptive(
        light: (41.0 / 255.0, 37.0 / 255.0, 36.0 / 255.0), dark: (0.85, 0.85, 0.85))
    static let figmaSidebar = Color.olmaAdaptive(
        light: (250.0 / 255.0, 250.0 / 255.0, 249.0 / 255.0),
        dark: (30.0 / 255.0, 30.0 / 255.0, 30.0 / 255.0))

    static func windowBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 28.0 / 255.0)
            : Color(red: 250.0 / 255.0, green: 250.0 / 255.0, blue: 249.0 / 255.0)
    }

    static func panelSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.07)
            : Color.black.opacity(0.035)
    }

    static func panelBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.075)
    }

    static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.white.opacity(0.86)
    }

    static func cardBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.10)
            : Color.black.opacity(0.085)
    }

    static func recordButtonBase(_ scheme: ColorScheme) -> Color {
        Color.black
    }

    static func primaryAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.93, green: 0.93, blue: 0.92)
            : Color(red: 0.10, green: 0.105, blue: 0.115)
    }

    static func primaryAccentInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.10, green: 0.105, blue: 0.115)
            : Color.white
    }

    static func iconAccent(_ scheme: ColorScheme) -> Color {
        primaryAccent(scheme)
    }

    static func linkText(_ scheme: ColorScheme) -> Color {
        primaryAccent(scheme)
    }

    static func controlSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.04)
    }

    static func pillSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.035)
    }

    static func headerSelectorSurface(_ scheme: ColorScheme) -> Color {
        pillSurface(scheme)
    }

    static func dictionaryTipSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.035) : Color.white.opacity(0.34)
    }

    static func dictionaryTipIconSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.035)
    }

    static func controlBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    static func recorderDeck(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.54)
    }

    static func sidebarTint(_ scheme: ColorScheme) -> Color {
        figmaSidebar.opacity(0.90)
    }

    static func contentPaneShadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.22) : Color.black.opacity(0.06)
    }

    static func sidebarGlassTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black.opacity(0.22)
            : Color(red: 0.92, green: 0.96, blue: 0.91).opacity(0.40)
    }

    static func cardGlassTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? cardBackground(scheme)
            : cardBackground(scheme)
    }

    static func controlGlassTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? controlSurface(scheme)
            : controlSurface(scheme)
    }

    static func sidebarGreyDark(_ scheme: ColorScheme) -> Color {
        figmaInk
    }

    static func sidebarGreyBody(_ scheme: ColorScheme) -> Color {
        figmaInk.opacity(0.82)
    }

    static func sidebarGreyMid(_ scheme: ColorScheme) -> Color {
        figmaInk.opacity(0.58)
    }

    static func sidebarGreyLight(_ scheme: ColorScheme) -> Color {
        figmaInk.opacity(0.42)
    }

    static func sidebarSectionText(_ scheme: ColorScheme) -> Color {
        figmaInk.opacity(0.50)
    }

    static func sidebarEmptyText(_ scheme: ColorScheme) -> Color {
        figmaInk.opacity(0.32)
    }

    static func sidebarBorder(_ scheme: ColorScheme) -> Color {
        sidebarGreyLight(scheme).opacity(0.2)
    }

    static func sidebarHoverFill(_ scheme: ColorScheme) -> Color {
        sidebarGreyLight(scheme).opacity(0.05)
    }

    static func brandSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white : Color.black
    }

    static func brandInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black : Color.white
    }
}
