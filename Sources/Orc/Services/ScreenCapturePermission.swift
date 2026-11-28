import AppKit
import CoreGraphics
import OSLog
import ScreenCaptureKit

/// Screen Recording, checked the way that reflects the switch in System Settings now.
///
/// `CGPreflightScreenCaptureAccess` answers once per process: it stays false after the user turns the switch on, until
/// the app is reopened. ScreenCaptureKit asks the system each time, so a grant made while NotchApps runs counts at once.
/// The grant itself only survives a rebuild because the bundle is signed with a fixed designated requirement
/// (script/lib/bundle.sh); an ad-hoc signature's default one is the build's hash, which TCC then no longer matches.
enum ScreenCapturePermission {
    private static let log = Logger(subsystem: "app.notchapps.mac", category: "ScreenCapture")

    /// True when this app may capture the screen right now.
    @MainActor
    static func isGranted() async -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        do {
            // Throws (TCC declined) without permission; returns displays with it.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return !content.displays.isEmpty
        } catch {
            return false
        }
    }

    /// Checks, and the first time shows macOS's own request. False means the user must turn the switch on.
    @MainActor
    static func ensure() async -> Bool {
        if await isGranted() { return true }
        if CGRequestScreenCaptureAccess() { return true }
        // The request may have just been answered in its box: ask the live source once more.
        return await isGranted()
    }

    static func openSettings() {
        PrivacyPane.open("Privacy_ScreenCapture")
    }

    /// Logs the launch-time answer (no prompt), so a grant the signature no longer matches shows in Console.
    static func logAtLaunch() {
        let state = CGPreflightScreenCaptureAccess() ? "granted" : "not granted"
        log.notice("Screen Recording at launch: \(state, privacy: .public)")
        AppLog.info("Screen Recording at launch: \(state)", source: "permissions")
    }

    /// Asks macOS once (per `requestGeneration`) at launch while access is missing, so after a reset of a stale grant
    /// the system's own box shows by itself and the user only flips the switch it leads to.
    static func requestOnceAtLaunch() {
        let key = "screenCaptureRequestGeneration"
        let requestGeneration = 2
        guard !CGPreflightScreenCaptureAccess(), UserDefaults.standard.integer(forKey: key) < requestGeneration else { return }
        UserDefaults.standard.set(requestGeneration, forKey: key)
        let granted = CGRequestScreenCaptureAccess()
        AppLog.info("Screen Recording requested at launch: \(granted ? "granted" : "waiting for the switch")", source: "permissions")
    }

    static let deniedMessage = "Allow NotchApps under Screen Recording in System Settings, then try again."
}
