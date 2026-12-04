import Foundation

/// Bundled apps the island draws itself in SwiftUI. Each still has a folder in `Apps/` (manifest and a placeholder
/// page), so it is listed, launched and hidden like any other island app; the page is never loaded.
/// Dragging real files out, reading transcripts and the system's now playing need AppKit, not a web view.
enum NativeApp: String, CaseIterable {
    case claude
    case media
    case files
    case tryOn = "tryon"
    case artifacts
    // The id differs from the name: older state already uses other ids.
    case tasks = "todo"
    case calendar
    case clipboard
    case recorder
    case screenshot
    case mirror

    /// The bundled apps in the order the launcher shows them: Claude first, everything else is secondary.
    static let launcherOrder = ["claude", "media", "files", "tryon", "artifacts", "todo", "calendar", "clipboard", "recorder", "screenshot", "mirror",
                                "running-apps"]

    var runtimeID: String { rawValue }
}

extension MiniAppDefinition {
    /// The native view of a bundled app; nil for apps that are web pages (their ids can never be a bundled one's:
    /// `AppStore` refuses a second app with the same id).
    var nativeApp: NativeApp? { runtimeID.flatMap(NativeApp.init(rawValue:)) }

    /// Where the app sits in the launcher: the bundled ones first, in `NativeApp.launcherOrder`, then the rest.
    var launcherRank: Int { runtimeID.flatMap { NativeApp.launcherOrder.firstIndex(of: $0) } ?? NativeApp.launcherOrder.count }
}
