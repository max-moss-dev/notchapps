import AppKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case integrations, island, apps, updates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .integrations: "Integrations"
        case .island: "Island"
        case .apps: "Apps"
        case .updates: "Updates"
        }
    }

    var icon: String {
        switch self {
        case .integrations: "puzzlepiece.extension"
        case .island: "capsule.tophalf.filled"
        case .apps: "square.grid.2x2"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }
}

/// One page of Settings. Each group is a card.
struct SettingsView: View {
    @ObservedObject var store: AppStore
    var section: SettingsSection
    /// Inside the settings popup: no title (the tab says it), no own background.
    var embedded = false
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        ScrollView(showsIndicators: !embedded) {
            VStack(alignment: .leading, spacing: 22) {
                if !embedded { Text(section.title).font(.system(size: 22, weight: .semibold, design: .rounded)) }
                switch section {
                case .integrations: IntegrationsSettingsView(store: store)
                case .island: islandSection
                case .apps: appsSection
                case .updates: updatesSection
                }
            }
            .padding(.horizontal, embedded ? 22 : 28).padding(.vertical, embedded ? 6 : 28)
            .padding(.bottom, embedded ? 12 : 0)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(embedded ? Color.clear : WorkspaceChrome.contentColor)
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            OrcSectionTitle(title).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 12, content: content).modifier(OrcCard())
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.system(size: 13))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).toggleStyle(OrcCheckboxStyle())
    }

    private var divider: some View { Divider().opacity(0.6) }

    // MARK: Sections

    private var updatesSection: some View {
        section("Updates") {
            row("Version", updater.versionString)
            if updater.isAvailable {
                toggle("Check for updates automatically", isOn: Binding(
                    get: { updater.automaticallyChecks },
                    set: { updater.automaticallyChecks = $0 }
                ))
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .buttonStyle(PrimaryButtonStyle(compact: true)).disabled(!updater.canCheck)
            } else {
                note("Updates are not configured in this build.")
            }
        }
    }

    @ViewBuilder
    private func choice(_ title: String, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        if selected {
            Button(title, action: action).buttonStyle(PrimaryButtonStyle(compact: true)).help(help)
        } else {
            Button(title, action: action).buttonStyle(SecondaryButtonStyle()).help(help)
        }
    }

    private var islandSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            section("Island") {
                toggle("Show apps in the island at the top of the screen", isOn: Binding(
                    get: { store.settings.islandEnabled ?? true },
                    set: { store.setIslandEnabled($0) }
                ))
                note("Apps that declare the island zone show live status around the notch (or at the top centre on screens without one). Open the full view as set below, double-click it to open the app; the gear in the open island and right-click both reach these settings.")
            }
            section("Apps in the island") {
                let apps = IslandService.shared.islandCapableApps(in: store)
                if apps.isEmpty {
                    note("No app declares the island yet.")
                } else {
                    WrapLayout {
                        ForEach(apps, id: \.id) { app in
                            let shown = IslandService.shared.isShown(app.id, in: store)
                            choice((shown ? "✓ " : "") + app.name, selected: shown, help: shown ? "Click to take it out of the island" : "Click to show it in the island") {
                                store.setIslandApp(app.id, shown: !shown)
                            }
                        }
                    }
                    note("Apps taken out keep running; their status and island page stay out of the island. The gear in the open island has the same switches.")
                }
            }
            section("Open the full view") {
                WrapLayout {
                    let current = IslandService.shared.openMode(in: store)
                    ForEach(IslandOpenMode.allCases) { mode in
                        choice(mode.title, selected: current == mode, help: mode.help) { store.setIslandOpenMode(mode) }
                    }
                }
                if IslandService.shared.openMode(in: store) == .delayed {
                    let pause = store.settings.islandOpenDelay ?? IslandOpenMode.defaultPause
                    HStack(spacing: 10) {
                        Text("Pause").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { pause }, set: { store.setIslandOpenDelay(($0 * 20).rounded() / 20) }), in: 0.1...2, step: 0.05)
                        Text(String(format: "%.2f s", pause)).frame(width: 60, alignment: .trailing).monospacedDigit()
                        Button("Reset") { store.setIslandOpenDelay(IslandOpenMode.defaultPause) }
                            .buttonStyle(SecondaryButtonStyle()).disabled(abs(pause - IslandOpenMode.defaultPause) < 0.001)
                    }
                    .font(.system(size: 13))
                }
                note(IslandService.shared.openMode(in: store) == .click
                     ? "Click mode: the island stays open when the pointer leaves, until you click outside it."
                     : "How the island opens to its full view. It closes the moment the pointer leaves it, unless it is pinned: the pin button in the open island keeps it open until you unpin it.")
            }
            section("Title in the closed island") {
                WrapLayout {
                    let current = IslandService.shared.titleMode(in: store)
                    ForEach(IslandTitleMode.allCases) { mode in
                        choice(mode.title, selected: current == mode, help: mode.help) { store.setIslandTitleMode(mode) }
                    }
                }
            }
            section("Position") {
                let current = store.settings.islandDisplay
                WrapLayout {
                    choice("Automatic", selected: current == nil, help: "The display with a notch, else the main display.") { store.setIslandDisplay(nil) }
                    choice("Main display", selected: current == "main", help: "The display with the menu bar.") { store.setIslandDisplay("main") }
                    ForEach(IslandGeometry.displayNames, id: \.self) { name in
                        choice(name, selected: current == name, help: "Show the island on this display.") { store.setIslandDisplay(name) }
                    }
                }
                if IslandService.shared.geometry.hasNotch {
                    note("The island sits on the notch of this display and cannot move sideways.")
                } else {
                    divider
                    let offset = store.settings.islandOffsetX ?? 0
                    HStack(spacing: 10) {
                        Text("Sideways").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { offset }, set: { store.setIslandOffsetX($0.rounded()) }), in: -400...400, step: 10)
                        Text(offset == 0 ? "Centre" : "\(Int(offset)) pt").frame(width: 60, alignment: .trailing).monospacedDigit()
                        Button("Reset") { store.setIslandOffsetX(0) }.buttonStyle(SecondaryButtonStyle()).disabled(offset == 0)
                    }
                    .font(.system(size: 13))
                    note("This display has no notch, so the island is a pill at the top; move it sideways here.")
                }
            }
        }
    }

    /// The apps NotchApps ships. They live in the island; the switches for which ones show are under Island.
    private var appsSection: some View {
        section("Apps") {
            ForEach(store.runtimeWebApps, id: \.id) { app in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: app.icon.isEmpty ? "app.dashed" : app.icon)
                        .font(.system(size: 15)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.system(size: 13, weight: .medium))
                        if !app.details.isEmpty { note(app.details) }
                    }
                }
            }
            note("Each app opens in the island. Island → Apps in the island chooses which ones show.")
            ForEach(store.runtimeMiniAppIssues) { issue in
                divider
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.folderName).font(.system(size: 13))
                        note(issue.message)
                    }
                }
            }
        }
    }
}
