import AppKit
import SwiftUI

@main
struct OrcApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.shared
    @StateObject private var updater = AppUpdater.shared

    init() {
        // First: nothing may read settings or create a folder before the move from the previous identity.
        IdentityMigration.runAtLaunch()
        // A new menu bar item goes to the far left of the others, which on a full bar is behind the notch, where
        // macOS hides it. Until the user moves it (⌘-drag, which macOS then remembers), start it near the right:
        // the value is its distance in points from the screen's right edge.
        let key = "NSStatusItem Preferred Position Item-0"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(420.0, forKey: key) }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(store: store, updater: updater)
        } label: {
            Image(nsImage: ChubiGlyph.menuBar)
        }
        .menuBarExtraStyle(.menu)

        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { OrcSettings.open() }.keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prompts go to CLIs over a pipe; a CLI that quits before reading it must fail that write, not end the app.
        signal(SIGPIPE, SIG_IGN)
        AppLog.install()
        IdentityMigration.logLaunchReport()
        ScreenCapturePermission.logAtLaunch()
        ScreenCapturePermission.requestOnceAtLaunch()
        CursorWatch.install()
        // The notch is the app: no Dock icon, no main window. Settings switch to .regular while open.
        NSApp.setActivationPolicy(.accessory)
        if let iconURL = Bundle.main.url(forResource: AppIdentity.name, withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        NotificationService.shared.requestAuthorization()
        AppStore.shared.startActiveAppsMonitoring()
        Task { @MainActor in
            IslandController.shared.install(store: .shared)
            IslandIngress.shared.start()
            IntegrationRunner.shared.start(store: .shared)
            RivalNotchPanels.shared.start()
            TaskTimerCoordinator.shared.start()
            SystemHUD.shared.start()
            SystemNotifications.shared.start()
            MenuBarOverflow.shared.start()
            NowPlayingService.shared.sync(store: .shared)
            ClipboardHistory.shared.start()
            CodexService.shared.refresh()
            CalendarFeed.shared.start()
            TasksStore.shared.announce()
            // Captures a quit left unfinished, and those of earlier versions, join the shared storage.
            CaptureStore.shared.keepLeftovers()
            CaptureStore.shared.moveEarlier()
            ClaudeConnection.shared.refresh()
        }

        HotKeyService.shared.handler = { action in
            Task { @MainActor in
                let store = AppStore.shared
                switch action {
                case .island: IslandService.shared.toggleOpen(store: store)
                case .screenshot: IslandService.shared.quickScreenshot(store: store)
                case .recorder: IslandService.shared.quickRecord(store: store, pinned: true)
                }
            }
        }
        HotKeyService.shared.apply(AppStore.shared.settings)
    }

    /// `chubi://oauth/…` after a "Sign in with" in the browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                // chubi://settings opens the island's settings; chubi://settings/integrations (apps, island,
                // updates) opens that page of the detailed settings window.
                if url.host == "settings" {
                    OrcSettings.open(SettingsSection(rawValue: url.lastPathComponent) ?? (url.lastPathComponent == "about" ? .updates : nil))
                } else if url.host == "timer" {
                    // chubi://timer/start?title=… from a Claude artifact's timer button (see ArtifactTimerIntegration).
                    AppLog.info("Artifact timer link: \(url.absoluteString.prefix(120))", source: "island")
                    let registry = IntegrationRegistry.shared
                    if registry.isEnabled(ArtifactTimerIntegration.id, in: .shared),
                       let integration = registry.integration(ArtifactTimerIntegration.id) as? ArtifactTimerIntegration,
                       let command = ArtifactTimerIntegration.parse(link: url) {
                        integration.handle(link: command, mouse: NSEvent.mouseLocation)
                    }
                } else { OAuthSignIn.shared.handle(url: url) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in OrcSettings.open() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            // What is being recorded right now is saved before the app goes.
            ScreenRecorder.shared.stopAndWait()
        }
        AppStore.shared.resumeAllActiveApps()
        MiniAppBackendService.shared.stopAll()
    }
}
