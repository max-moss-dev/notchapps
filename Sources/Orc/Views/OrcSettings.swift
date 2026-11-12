import Foundation

/// Anything that wants Settings calls `open()`; they live in their own window.
@MainActor
enum OrcSettings {
    static func open(_ section: SettingsSection? = nil) {
        SettingsWindowController.shared.show(section)
    }
}
