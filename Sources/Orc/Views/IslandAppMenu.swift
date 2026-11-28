import SwiftUI

/// What the right-click menu of an app's tile on the launcher offers: hiding the tile and, for an app made by Claude,
/// deleting the app. Nothing else.
@MainActor
enum IslandAppMenu {
    struct Item {
        var title: String
        var icon: String
        var destructive = false
        var run: () -> Void
    }

    static func items(for appID: UUID, store: AppStore = .shared) -> [Item] {
        guard let app = store.miniApp(with: appID) else { return [] }
        let service = IslandService.shared
        var items: [Item] = []
        if store.canHideFromLauncher(app) {
            items.append(Item(title: "Hide", icon: "eye.slash") {
                // The pointer is on the menu, maybe off the island: it stays open to show the tile go.
                service.waitsForPointer = true
                withAnimation(OrcMotion.snappy) { store.setHiddenFromLauncher(app, hidden: true) }
            })
        }
        // The bundled apps are part of NotchApps: they can only be hidden. No second question: a deleted app goes to
        // the Trash, where it can be taken back.
        if store.isDeletable(app) {
            items.append(Item(title: "Delete", icon: "trash", destructive: true) {
                service.waitsForPointer = true
                withAnimation(OrcMotion.snappy) { service.delete(app, store: store) }
            })
        }
        return items
    }
}
