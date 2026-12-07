import AVFoundation
import SwiftUI
import AppKit
import Combine
import CoreText

@main
struct OlmaApp: App {
    @StateObject private var appState = AppState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if DevConfig.shared.forceShowOnboarding == true {
                    OnboardingView()
                } else if !appState.hasCompletedOnboarding {
                    OnboardingView()
                } else {
                    ContentView()
                }
                #else
                if !appState.hasCompletedOnboarding {
                    OnboardingView()
                } else {
                    ContentView()
                }
                #endif
            }
            .frame(minWidth: 820, idealWidth: 820, maxWidth: 820, minHeight: 780)
            .environmentObject(appState)
            .olmaFontSmoothing()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 820, height: 780)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}

            CommandGroup(replacing: .appInfo) {
                Button("About Olma") {
                    NSApplication.shared.orderFrontStandardAboutPanel(nil)
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    if let delegate = NSApplication.shared.delegate as? AppDelegate {
                        delegate.showMainWindow()
                    }
                    NotificationCenter.default.post(name: .openSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)

                Button("Check for Updates…") {
                    if let delegate = NSApplication.shared.delegate as? AppDelegate {
                        delegate.checkForUpdates()
                    }
                }
            }

            CommandMenu("View") {
                Button("Toggle Sidebar") {
                    NotificationCenter.default.post(name: .toggleSidebar, object: nil)
                }
                .keyboardShortcut("b", modifiers: .command)
            }

            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") {
                    if let delegate = NSApplication.shared.delegate as? AppDelegate {
                        delegate.showKeyboardShortcuts()
                    }
                }
                Divider()
                Button("Send Feedback") {
                    if let url = URL(string: "mailto:hi@olma.app") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .handlesExternalEvents(matching: Set(arrayLiteral: "openMainWindow"))
    }

    init() {
        FontSmoothing.configureForProcess()
        FontRegistrar.registerBundledFonts()
        ServiceContainer.shared.bootstrap()
    }
}

enum FontRegistrar {
    static func registerBundledFonts() {
        registerFont(named: "Maitree-Regular", extension: "ttf")
    }

    private static func registerFont(named name: String, extension fileExtension: String) {
        let url = Bundle.main.url(forResource: name, withExtension: fileExtension)
            ?? Bundle.main.url(forResource: name, withExtension: fileExtension, subdirectory: "Resources/Fonts")
        guard let url else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

class AppState: ObservableObject {
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            AppPreferences.shared.hasCompletedOnboarding = hasCompletedOnboarding
        }
    }

    init() {
        var onboarding = AppPreferences.shared.hasCompletedOnboarding
        #if DEBUG
        if let force = DevConfig.shared.forceShowOnboarding {
            onboarding = !force
        }
        #endif
        self.hasCompletedOnboarding = onboarding
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    private var statusItem: NSStatusItem?
    private var mainWindow: NSWindow?
    private var translateMenuItem: NSMenuItem?
    private var microphoneService = ServiceContainer.shared.microphone
    private var microphoneObserver: AnyCancellable?
    private var modeObserver: AnyCancellable?
    private var commandShortcutsMonitor: Any?
    private var backgroundClickMonitor: Any?
    private let updater = UpdaterCoordinator.shared

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Hard-reject any incoming `olma://` URL. The scheme is registered in
    /// `Info.plist` but no real handler exists yet. Until one ships, refuse
    /// all inbound URLs so a future code change can't accidentally let an
    /// attacker-supplied URL land in a permissive default handler.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            SecureLogger.info(
                "Ignored inbound olma:// URL; no handler shipped yet",
                metadata: ["scheme": url.scheme ?? "(none)"]
            )
        }
    }

    /// Returns `true` if another running instance of this bundle was found
    /// and activated. Caller is expected to terminate the current process
    /// immediately afterwards.
    private static func activateExistingInstanceIfRunning() -> Bool {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let myBundleID = Bundle.main.bundleIdentifier ?? "com.othershapes.olma"
        let existing = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == myBundleID && $0.processIdentifier != myPID
        }
        guard let existing else { return false }
        SecureLogger.info(
            "Another Olma instance is already running; activating it and quitting",
            metadata: ["existingPID": "\(existing.processIdentifier)"]
        )
        existing.activate(options: [.activateIgnoringOtherApps])
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let signpost = PerformanceMetrics.begin("app_did_finish_launching")
        defer { PerformanceMetrics.end("app_did_finish_launching", signpost) }

        // When the unit-test runner hosts this app, skip every side-effecting
        // launch step: the single-instance guard would terminate the runner
        // (the user's installed Olma is "another instance"), and the menu-bar
        // / window setup pulls in services tests don't need.
        if NSClassFromString("XCTestCase") != nil {
            return
        }

        // Single-instance guard: refuse to run if another Olma is already
        // alive (Time Machine restore, dev + TestFlight, double-launch from
        // Spotlight). Two instances would race the SQLite store and the global
        // event tap.
        if Self.activateExistingInstanceIfRunning() {
            NSApp.terminate(nil)
            return
        }

        NSApplication.shared.setActivationPolicy(.regular)
        // Apply the saved appearance (System / Light / Dark) before the UI paints.
        AppPreferences.shared.appearanceMode.apply()
        // Capture whether we launched with Accessibility trust before any UI can
        // appear, so a later mid-session grant is correctly recognised as
        // "granted this session, may need a relaunch" (macOS 26 cache quirk).
        _ = AccessibilityTrust.launchedUntrusted
        setupStatusBarItem()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(translatePreferenceChanged),
            name: .appPreferencesTranslateChanged,
            object: nil
        )

        if let window = NSApplication.shared.windows.first(where: { isMainAppWindow($0) }) {
            self.mainWindow = window
            window.delegate = self

            window.minSize = NSSize(width: 820, height: 780)
            window.maxSize = NSSize(width: 820, height: 1100)
            let targetDesignSize = NSSize(width: 820, height: 780)
            if abs(window.frame.width - targetDesignSize.width) > 1 || abs(window.frame.height - targetDesignSize.height) > 1 {
                window.setContentSize(targetDesignSize)
                window.center()
            }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.toolbarStyle = .unifiedCompact
            window.titlebarSeparatorStyle = .none
            alignTrafficLightButtons(in: window)
            FontSmoothing.apply(to: window.contentView)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if NSApplication.shared.windows.first(where: { self.isMainAppWindow($0) }) == nil {
                    self.createMainWindow()
                }
            }
        }

        IndicatorWindowManager.shared.prepareForFastShow()
        observeMicrophoneChanges()
        installCommandShortcutsMonitor()
        installBackgroundClickMonitor()

        // Clean up stuck `.pending` / `.transcribing` rows from a previous
        // session that was force-quit mid-job. Off-main so it doesn't add to
        // cold-launch latency.
        Task.detached {
            await RecordingStore.shared.sweepOrphanedInProgress()
        }

        prewarmServicesAfterLaunch()
        scheduleUpdaterStartAfterLaunch()
        // SwiftUI builds the app menu; its command actions are inert because our
        // window is a manual AppKit window (see installCommandShortcutsMonitor).
        // Rebind the app-menu "Check for Updates…" item to the working AppKit
        // action so a click actually fires. Deferred so SwiftUI has built the menu.
        DispatchQueue.main.async { [weak self] in self?.rebindAppMenuActions() }

        #if DEBUG
        PillMeasurementRunner.runIfRequested()
        PillStateSimulator.runIfRequested()
        FailStateGallery.runIfRequested()
        LatencySelfTest.runIfRequested()
        AccuracySelfTest.runIfRequested()
        #endif
    }

    private func prewarmServicesAfterLaunch() {
        ServiceContainer.shared.prewarmAfterLaunch()
    }

    private func scheduleUpdaterStartAfterLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            // Start the updater and run a silent check so the sidebar footer can
            // reflect "Update available" without popping a modal.
            self?.updater.checkInBackground()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if NSApplication.shared.windows.first(where: { $0.isVisible && isMainAppWindow($0) }) == nil {
            createMainWindow()
        }
        // Re-apply in case SwiftUI rebuilt the menu and reset our binding.
        rebindAppMenuActions()
    }

    /// Point the SwiftUI-created app-menu "Check for Updates…" item at our AppKit
    /// action. SwiftUI command actions don't fire here (manual window isn't the
    /// WindowGroup's key window), so the menu item exists but does nothing until
    /// we give it a real target/action that AppKit dispatches on click.
    private func rebindAppMenuActions() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
        if let item = appMenu.items.first(where: { $0.title == "Check for Updates…" }) {
            item.target = self
            item.action = #selector(checkForSparkleUpdates(_:))
        }
    }

    private func observeMicrophoneChanges() {
        microphoneObserver = microphoneService.$availableMicrophones
            .sink { [weak self] _ in
                self?.updateStatusBarMenu()
            }

        // Keep the menu-bar Mode submenu checkmark in sync when the active mode is
        // changed from outside the menu (e.g. the Modes pane or the recorder pill).
        // @Published emits in willSet, so hop to the next main-loop cycle to read
        // the committed selectedModeKey before rebuilding.
        modeObserver = ModeStore.shared.$selectedModeKey
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusBarMenu()
            }
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            if let iconImage = NSImage(named: "tray_icon") {
                iconImage.size = NSSize(width: 16, height: 16)
                iconImage.isTemplate = true
                button.imageScaling = .scaleProportionallyDown
                button.image = iconImage
            } else {
                button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Olma")
                button.imageScaling = .scaleProportionallyDown
            }

            // The bundled tray_icon asset carries no accessibility description, so
            // VoiceOver would read the status item as an unlabelled button. Name it.
            button.setAccessibilityLabel("Olma")

            // No explicit action: the status item's menu (attached in updateStatusBarMenu)
            // handles clicks. Wiring an action that calls performClick would re-enter.
        }

        updateStatusBarMenu()
    }

    private func updateStatusBarMenu() {
        let menu = NSMenu()

        menu.addItem(NSMenuItem(title: "Olma", action: #selector(openApp), keyEquivalent: "o"))

        let translateItem = NSMenuItem(title: "Translate to English", action: #selector(toggleTranslateToEnglish(_:)), keyEquivalent: "")
        translateItem.target = self
        translateItem.state = AppPreferences.shared.translateToEnglish ? .on : .off
        menu.addItem(translateItem)
        translateMenuItem = translateItem

        menu.addItem(NSMenuItem.separator())

        let modesMenuItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        let modesSubmenu = NSMenu()
        // We set item.isEnabled manually for ineligible modes, so opt out of
        // AppKit's automatic enable/disable based on responder validation.
        modesSubmenu.autoenablesItems = false
        let aiAvailability = OnDeviceRewriteAvailability.current
        for mode in ModeStore.shared.modes {
            let item = NSMenuItem(title: mode.name, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.key
            item.state = mode.key == ModeStore.shared.selectedModeKey ? .on : .off
            // Grey out a rewriting mode the user can't run on this Mac (can't run
            // Apple Intelligence). Actionable states (AI off / downloading) stay
            // enabled so selecting one prompts to turn it on.
            if case .blockedDisabled(let reason) = mode.availabilityGate(aiAvailability) {
                item.isEnabled = false
                item.toolTip = reason
            }
            modesSubmenu.addItem(item)
        }
        modesMenuItem.submenu = modesSubmenu
        menu.addItem(modesMenuItem)

        menu.addItem(NSMenuItem.separator())

        let microphoneMenu = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let microphones = microphoneService.availableMicrophones
        let currentMic = microphoneService.currentMicrophone

        if microphones.isEmpty {
            let noDeviceItem = NSMenuItem(title: "No microphone detected", action: nil, keyEquivalent: "")
            noDeviceItem.isEnabled = false
            submenu.addItem(noDeviceItem)

            let soundSettingsItem = NSMenuItem(
                title: "Open Sound Settings…",
                action: #selector(openSoundInputSettings),
                keyEquivalent: ""
            )
            soundSettingsItem.target = self
            submenu.addItem(soundSettingsItem)
        } else {
            let builtInMicrophones = microphones.filter { $0.isBuiltIn }
            let externalMicrophones = microphones.filter { !$0.isBuiltIn }

            for microphone in builtInMicrophones {
                let item = NSMenuItem(
                    title: microphone.displayName,
                    action: #selector(selectMicrophone(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = microphone

                if let current = currentMic, current.id == microphone.id {
                    item.state = .on
                }

                submenu.addItem(item)
            }

            if !builtInMicrophones.isEmpty && !externalMicrophones.isEmpty {
                submenu.addItem(NSMenuItem.separator())
            }

            for microphone in externalMicrophones {
                let item = NSMenuItem(
                    title: microphone.displayName,
                    action: #selector(selectMicrophone(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = microphone

                if let current = currentMic, current.id == microphone.id {
                    item.state = .on
                }

                submenu.addItem(item)
            }
        }

        microphoneMenu.submenu = submenu
        menu.addItem(microphoneMenu)

        menu.addItem(NSMenuItem.separator())
        let feedbackItem = NSMenuItem(
            title: "Send Feedback…",
            action: #selector(sendFeedback),
            keyEquivalent: ""
        )
        feedbackItem.target = self
        menu.addItem(feedbackItem)

        menu.addItem(NSMenuItem.separator())
        let checkForUpdatesItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(checkForSparkleUpdates(_:)),
            keyEquivalent: ""
        )
        checkForUpdatesItem.target = self
        menu.addItem(checkForUpdatesItem)
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))

        statusItem?.menu = menu
    }

    @objc private func checkForSparkleUpdates(_ sender: Any?) {
        updater.checkForUpdates()
    }

    @objc private func sendFeedback() {
        guard let url = FeedbackURL.current() else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func selectMicrophone(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? MicrophoneService.AudioDevice else { return }
        microphoneService.selectMicrophone(device)
        updateStatusBarMenu()
    }

    @objc private func openSoundInputSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound?input") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        ModeStore.shared.selectMode(key)
        updateStatusBarMenu()
    }

    @objc private func openApp() {
        showMainWindow()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func toggleTranslateToEnglish(_ sender: NSMenuItem) {
        AppPreferences.shared.translateToEnglish.toggle()
        sender.state = AppPreferences.shared.translateToEnglish ? .on : .off
        NotificationCenter.default.post(name: .appPreferencesTranslateChanged, object: nil)
    }

    @objc private func translatePreferenceChanged() {
        updateTranslateMenuSelection()
    }

    private func updateTranslateMenuSelection() {
        translateMenuItem?.state = AppPreferences.shared.translateToEnglish ? .on : .off
    }

    func checkForUpdates() {
        updater.checkForUpdates()
    }

    func showKeyboardShortcuts() {
        let alert = NSAlert()
        alert.messageText = "Keyboard Shortcuts"
        alert.informativeText = """
        Start / stop recording   Configurable hotkey
        Cancel recording             Esc
        Toggle sidebar                ⌘B
        Open settings                 ⌘,
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Done")
        alert.runModal()
    }

    func showMainWindow() {
        NSApplication.shared.setActivationPolicy(.regular)

        if let window = mainWindow {
            if !window.isVisible {
                window.makeKeyAndOrderFront(nil)
            }
            window.orderFrontRegardless()
            NSApplication.shared.activate(ignoringOtherApps: true)
        } else {
            createMainWindow()
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    /// Builds and configures the main app window's chrome. Extracted as a static
    /// factory so the lifecycle-critical `isReleasedWhenClosed = false` is locked
    /// by a unit test (`MainWindowTests`).
    ///
    /// `mainWindow` holds a *strong* reference to this window. `NSWindow` defaults
    /// to `isReleasedWhenClosed = true`, which deallocates the window when the user
    /// closes it and leaves `mainWindow` dangling. The next
    /// `applicationDidBecomeActive` recreates the window, and the
    /// `mainWindow = window` reassignment then over-releases the freed pointer — an
    /// `EXC_BAD_ACCESS` in `objc_release` (the 1.1.1 launch/reactivate crash).
    /// Opting out keeps the strong reference valid across a close.
    static func makeMainWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.center()
        window.title = "Olma"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width: 820, height: 780)
        window.maxSize = NSSize(width: 820, height: 1100)
        return window
    }

    private func createMainWindow() {
        // `AppState.init` already reads `AppPreferences.shared.hasCompletedOnboarding`
        // (and respects `DevConfig.forceShowOnboarding` in DEBUG). Force-setting
        // it here used to silently mark onboarding complete for users still in
        // the onboarding flow when this fallback path fires.
        let appState = AppState()

        let window = Self.makeMainWindow()
        window.delegate = self
        if appState.hasCompletedOnboarding {
            window.contentView = NSHostingView(rootView: ContentView().environmentObject(appState))
        } else {
            window.contentView = NSHostingView(rootView: OnboardingView().environmentObject(appState))
        }
        mainWindow = window
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        alignTrafficLightButtons(in: window)
        FontSmoothing.apply(to: window.contentView)
        installCommandShortcutsMonitor()
        installBackgroundClickMonitor()
    }

    /// SwiftUI `.commands` only fire when the WindowGroup window is key. Our manually-created
    /// AppKit window doesn't participate in that, so cmd+, and cmd+B silently do nothing on
    /// re-show. A single local monitor routes those keystrokes to the same notifications the
    /// `.commands` Buttons would have posted.
    private func installCommandShortcutsMonitor() {
        guard commandShortcutsMonitor == nil else { return }
        commandShortcutsMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.contains(.command) else { return event }
            let chars = event.charactersIgnoringModifiers ?? ""
            switch chars {
            case ",":
                NotificationCenter.default.post(name: .openSettings, object: nil)
                return nil
            case "b":
                NotificationCenter.default.post(name: .toggleSidebar, object: nil)
                return nil
            default:
                return event
            }
        }
    }

    /// Clicks anywhere outside the focused text field should drop focus. SwiftUI
    /// doesn't do this for us, so we watch left mouse-downs at the window level
    /// and resign the field editor when the click lands elsewhere.
    private func installBackgroundClickMonitor() {
        guard backgroundClickMonitor == nil else { return }
        backgroundClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self,
                  let window = event.window,
                  self.mainWindow === window,
                  let fieldEditor = window.firstResponder as? NSText else { return event }
            let point = event.locationInWindow
            let editorFrame = fieldEditor.convert(fieldEditor.bounds, to: nil)
            if editorFrame.contains(point) { return event }
            if let owner = fieldEditor.delegate as? NSView {
                let ownerFrame = owner.convert(owner.bounds, to: nil)
                if ownerFrame.contains(point) { return event }
            }
            window.makeFirstResponder(nil)
            return event
        }
    }

    /// Identifies the main SwiftUI window without picking up status-bar or panel windows
    /// that happen to satisfy `canBecomeKey`. Filters by class name + the styleMask
    /// the main window is created with.
    private func isMainAppWindow(_ window: NSWindow) -> Bool {
        guard window.canBecomeKey else { return false }
        let className = String(describing: type(of: window))
        if className.contains("StatusBar") || className.contains("Popover") || className.contains("Panel") {
            return false
        }
        return window.styleMask.contains(.titled)
    }

    private func alignTrafficLightButtons(in window: NSWindow) {
        DispatchQueue.main.async {
            let adjustedIdentifier = NSUserInterfaceItemIdentifier("OlmaTrafficLightAdjusted")
            let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let buttons = buttonTypes.compactMap { window.standardWindowButton($0) }

            guard buttons.count == buttonTypes.count,
                  buttons.first?.identifier != adjustedIdentifier else { return }

            for button in buttons {
                button.identifier = adjustedIdentifier
                button.frame.origin.x += 8
                button.frame.origin.y -= 3
            }
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        return NSSize(width: 820, height: frameSize.height)
    }
}
