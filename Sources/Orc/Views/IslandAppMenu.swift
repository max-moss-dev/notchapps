import AppKit
import SwiftUI

/// What the right-click menu of an app's tile on the launcher offers.
@MainActor
enum IslandAppMenu {
    struct Item {
        var title: String
        var icon: String
        var enabled = true
        var run: () -> Void
    }

    /// The island's settings, at the end of every tile's menu.
    static func settingsItem(store: AppStore) -> Item {
        Item(title: "Settings…", icon: "slider.horizontal.3") {
            withAnimation(IslandMotion.open) { IslandService.shared.openSettings(store: store) }
        }
    }

    /// Groups of items, separated in the menu: closing, hiding, deleting, settings. Opening and bringing to the notch are not
    /// here: a click on the row or the app already does them.
    static func groups(for appID: UUID, store: AppStore = .shared) -> [[Item]] {
        let service = IslandService.shared
        let running = service.activity(for: appID)
        var close: [Item] = []
        if let running {
            close.append(Item(title: running.waits ? "Dismiss" : "Close", icon: "xmark.circle") {
                withAnimation(IslandMotion.close) {
                    service.dismiss(running)
                }
            })
        }
        var delete: [Item] = []
        if let app = store.miniApp(with: appID), store.isDeletable(app) {
            // No second question: the app goes to the Trash, where it can be taken back.
            delete.append(Item(title: "Delete app", icon: "trash") {
                // The pointer is on the menu, maybe off the island: it stays open to show the tile go.
                service.waitsForPointer = true
                withAnimation(OrcMotion.snappy) { service.delete(app, store: store) }
            })
        }
        var hide: [Item] = []
        if let app = store.miniApp(with: appID), store.canHideFromLauncher(app) {
            let hidden = store.isHiddenFromLauncher(app)
            hide.append(Item(title: hidden ? "Show in Apps" : "Hide from Apps", icon: hidden ? "eye" : "eye.slash") {
                withAnimation(OrcMotion.snappy) { store.setHiddenFromLauncher(app, hidden: !hidden) }
            })
        }
        return [close, hide, delete, [settingsItem(store: store)]].filter { !$0.isEmpty }
    }
}
