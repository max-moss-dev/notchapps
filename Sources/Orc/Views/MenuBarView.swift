import SwiftUI

struct MenuBarView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var updater: AppUpdater
    @ObservedObject var overflow = MenuBarOverflow.shared
    @ObservedObject var rivals = RivalNotchPanels.shared

    var body: some View {
        Text("\(AppIdentity.name) · \(store.allMiniApps.count) apps")
        Button("Open Island") { IslandService.shared.toggleOpen(store: store) }
            .keyboardShortcut(.space, modifiers: [.control, .option])
        notchPicker
        Button("Settings…") { OrcSettings.open() }
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheck)
        hiddenItems
        Divider()
        Button("Quit \(AppIdentity.name)") { NSApp.terminate(nil) }
    }

    /// Which notch is drawn when another notch app runs (Orc is told and agrees), and what the closed notch shows when
    /// several things run.
    @ViewBuilder private var notchPicker: some View {
        if !rivals.running.isEmpty {
            Divider()
            Section("Notch app (active: ●)") {
                choice(RivalNotchPanels.selfName, on: rivals.isOwner(RivalNotchPanels.selfKey)) { rivals.choose(RivalNotchPanels.selfKey) }
                ForEach(rivals.running) { rival in
                    choice(rival.name, on: rivals.isOwner(rival.key)) { rivals.choose(rival.key) }
                }
            }
        }
        Divider()
    }

    @ViewBuilder private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Plain text: a menu bar menu does not draw a Label's image, so the active one carries its own mark.
            Text((on ? "●  " : "○  ") + title)
        }
    }

    /// Other apps' menu bar items the notch or the island hides; choosing one opens it.
    @ViewBuilder private var hiddenItems: some View {
        if !overflow.items.isEmpty {
            Divider()
            Section("Hidden menu bar items") {
                ForEach(overflow.items) { item in
                    Button { overflow.open(item) } label: {
                        if let image = item.image {
                            Label { Text(item.name) } icon: { Image(nsImage: image) }
                        } else if let icon = item.appIcon {
                            Label { Text(item.name) } icon: { Image(nsImage: icon) }
                        } else {
                            Text(item.name)
                        }
                    }
                }
            }
            if !overflow.canShowIcons {
                Button("Show Item Icons (Screen Recording)…") { overflow.requestScreenRecording() }
            }
            if !overflow.canClick {
                Button("Name and Open Items (Accessibility)…") { overflow.requestAccessibility() }
            }
        }
    }
}
