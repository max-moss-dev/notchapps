import AppKit
import CoreGraphics

/// Where a card should fly from when the source is an app on this Mac. Needs no Screen Recording permission: window
/// bounds and owner PIDs come from `CGWindowListCopyWindowInfo` without it.
@MainActor
enum FlightSource {
    /// The card's size when it has no picture of its own.
    nonisolated static let cardSize = CGSize(width: 300, height: 64)

    /// Bounds of the frontmost on-screen window of any of these apps, in Cocoa screen coordinates; nil when the apps
    /// have no visible window.
    static func frontWindow(bundleIDs: [String]) -> CGRect? {
        let pids = Set(NSWorkspace.shared.runningApplications.filter { app in
            app.bundleIdentifier.map(bundleIDs.contains) ?? false
        }.map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let bounds = windowBounds(in: list, pids: pids)
        guard let first = bounds.first, let primary = NSScreen.screens.first else { return nil }
        return cocoaRect(first, primaryHeight: primary.frame.height)
    }

    /// Windows of those PIDs, front to back, that look like real windows (normal layer, visible, not tiny). Pure, tested.
    nonisolated static func windowBounds(in list: [[String: Any]], pids: Set<pid_t>) -> [CGRect] {
        list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int, pids.contains(pid_t(pid)),
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  rect.width >= 160, rect.height >= 100 else { return nil }
            return rect
        }
    }

    /// Core Graphics puts the origin at the top left of the main display, Cocoa at its bottom left.
    nonisolated static func cocoaRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A card-sized rect inside the window, near its lower middle (where a player's bar or a task list sits).
    nonisolated static func card(in window: CGRect, size: CGSize = cardSize) -> CGRect {
        let width = min(size.width, window.width - 24), height = min(size.height, window.height - 24)
        return CGRect(x: window.midX - width / 2, y: window.minY + min(48, window.height * 0.12), width: width, height: height)
    }

    /// A rect of `size` (no larger than `rect`) centred on `rect`.
    nonisolated static func centred(_ size: CGSize, in rect: CGRect) -> CGRect {
        let width = min(size.width, rect.width), height = min(size.height, rect.height)
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// Whether the user is in one of these apps now: only then does something they started there fly.
    static func isFrontmost(_ bundleIDs: [String]) -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(bundleIDs.contains) ?? false
    }

    /// No window to fly from: a small card just below the menu bar at the top centre of the island's screen.
    static func topCentre(size: CGSize = CGSize(width: 220, height: 48)) -> CGRect {
        let geometry = IslandService.shared.geometry
        let top = geometry.screenFrame.maxY - max(geometry.notch.height, 24) - 24
        return CGRect(x: geometry.screenFrame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }

    /// The rect a card for these apps starts from: their frontmost window, else the top centre.
    static func rect(forBundleIDs ids: [String]) -> CGRect {
        if let window = frontWindow(bundleIDs: ids) { return card(in: window) }
        return topCentre()
    }
}
