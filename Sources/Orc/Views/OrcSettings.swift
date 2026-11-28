import Foundation

/// Anything that wants Settings calls `open()`: the everyday switches live inside the island; a section opens that page
/// of the detailed settings window.
@MainActor
enum OrcSettings {
    static func open(_ section: SettingsSection? = nil) {
        if let section { SettingsWindowController.shared.show(section) }
        else if IslandController.shared.isShowing { IslandService.shared.openSettings(store: .shared) }
        else { SettingsWindowController.shared.show() }
    }
}
