import Foundation

/// Anything that wants Settings calls `open()`: they are one popup under the notch (`IslandSettingsPopup`), with the
/// integrations, apps and updates as its tabs.
@MainActor
enum OrcSettings {
    static func open(_ section: SettingsSection? = nil) {
        IslandSettingsPopup.shared.show(tab: section.map(IslandSettingsTab.init) ?? nil)
    }
}
