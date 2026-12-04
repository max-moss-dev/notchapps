import Carbon.HIToolbox
import SwiftUI

/// The pages of the notch's expanded settings.
enum IslandSettingsTab: String, CaseIterable, Identifiable {
    case general, integrations, apps, advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .integrations: "Integrations"
        case .apps: "Apps"
        case .advanced: "Advanced"
        }
    }

    var icon: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .integrations: "puzzlepiece.extension"
        case .apps: "square.grid.2x2"
        case .advanced: "gearshape"
        }
    }
}

/// Every setting that does not fit the quick switches, shown inside the notch once it has grown wider and taller:
/// a tab bar on top, one calm page below, and the rarely used things folded under Advanced.
struct IslandMoreSettings: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    @State private var tab = IslandSettingsTab.general
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 10) {
            tabBar
            ScrollView(.vertical, showsIndicators: false) {
                page
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
                    .id(tab)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .padding(.top, 2)
        .animation(IslandMotion.swipe, value: tab)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(IslandSettingsTab.allCases) { item in
                let selected = item == tab
                Button {
                    withAnimation(IslandMotion.swipe) { tab = item }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.icon).font(.system(size: 10.5, weight: .semibold))
                        Text(item.title).font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(IslandLamp.cream.opacity(selected ? 0.95 : 0.55))
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background {
                        if selected {
                            Capsule().fill(IslandLamp.cream.opacity(0.14)).matchedGeometryEffect(id: "tab", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6))
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .general: IslandGeneralSettings(store: store, service: service)
        case .integrations: IntegrationsSettingsView(store: store, island: true)
        case .apps: IslandAppsSettings(store: store, service: service)
        case .advanced: IslandAdvancedSettings(store: store, service: service)
        }
    }
}

// MARK: - General

private struct IslandGeneralSettings: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService

    var body: some View {
        let mode = service.openMode(in: store)
        let titleMode = service.titleMode(in: store)
        VStack(spacing: 12) {
            IslandSettingsGroup("Open the notch") {
                IslandChoiceRow {
                    ForEach(IslandOpenMode.allCases) { item in
                        IslandChip(title: item.title, selected: mode == item, help: item.help) { store.setIslandOpenMode(item) }
                    }
                }
                if mode == .delayed {
                    let pause = store.settings.islandOpenDelay ?? IslandOpenMode.defaultPause
                    HStack(spacing: 10) {
                        Text("Pause").font(.system(size: 11.5)).foregroundStyle(IslandLamp.cream.opacity(0.6))
                        Slider(value: Binding(get: { pause }, set: { store.setIslandOpenDelay(($0 * 20).rounded() / 20) }), in: 0.1...2, step: 0.05)
                            .controlSize(.small)
                        Text(String(format: "%.2f s", pause))
                            .font(.system(size: 11.5)).monospacedDigit()
                            .foregroundStyle(IslandLamp.cream.opacity(0.8))
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                IslandNote(mode.closesOnLeave
                           ? "Opened by hovering, the notch closes when the pointer leaves it, unless it is pinned."
                           : "Opened by a click, the notch stays until you click outside it. The pin keeps it open then too.")
            }
            IslandSettingsGroup("Shortcuts") {
                ForEach(HotKeyAction.allCases) { action in
                    HotKeyRow(store: store, action: action)
                }
                IslandNote("Work in every app. Click a shortcut, then press the new keys (at least one of ⌃ ⌥ ⌘); Esc cancels, ⌫ turns it off.")
            }
            IslandSettingsGroup("Title in the closed notch") {
                IslandChoiceRow {
                    ForEach(IslandTitleMode.allCases) { item in
                        IslandChip(title: item.title, selected: titleMode == item, help: item.help) { store.setIslandTitleMode(item) }
                    }
                }
            }
        }
    }
}

// MARK: - Apps

private struct IslandAppsSettings: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

    var body: some View {
        let apps = service.islandCapableApps(in: store)
        VStack(spacing: 12) {
            IslandSettingsGroup("Apps in the notch") {
                if apps.isEmpty {
                    IslandNote("No app declares the notch yet.")
                } else {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(apps, id: \.id) { app in
                            let shown = service.isShown(app.id, in: store)
                            let glyph = IslandAppGlyph(app: app)
                            HStack(spacing: 9) {
                                Image(systemName: app.icon.isEmpty ? "app.dashed" : app.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(LinearGradient(colors: glyph.colors.isEmpty ? [IslandLamp.glow] : glyph.colors,
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .opacity(shown ? 1 : 0.3))
                                Text(app.name).font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(IslandLamp.cream.opacity(shown ? 0.95 : 0.5))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                IslandMiniSwitch(isOn: Binding(get: { shown }, set: { store.setIslandApp(app.id, shown: $0) }), label: app.name)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.04)))
                        }
                    }
                    IslandNote("Apps taken out keep running; their status and page stay out of the notch.")
                }
            }
            if !store.runtimeMiniAppIssues.isEmpty {
                IslandSettingsGroup("Needs a look") {
                    ForEach(store.runtimeMiniAppIssues) { issue in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.folderName).font(.system(size: 12, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.9))
                                IslandNote(issue.message)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Advanced

private struct IslandAdvancedSettings: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        VStack(spacing: 8) {
            IslandSettingsDisclosure(title: "Position", icon: "display") { position }
            IslandSettingsDisclosure(title: "Updates", icon: "arrow.triangle.2.circlepath",
                                     badge: updater.versionString) { updates }
            IslandSettingsDisclosure(title: "Turn the notch off", icon: "power") { master }
        }
    }

    @ViewBuilder private var position: some View {
        let current = store.settings.islandDisplay
        VStack(alignment: .leading, spacing: 10) {
            IslandChoiceRow {
                IslandChip(title: "Automatic", selected: current == nil, help: "The display with a notch, else the main display.") { store.setIslandDisplay(nil) }
                IslandChip(title: "Main display", selected: current == "main", help: "The display with the menu bar.") { store.setIslandDisplay("main") }
                ForEach(IslandGeometry.displayNames, id: \.self) { name in
                    IslandChip(title: name, selected: current == name, help: "Show the notch on this display.") { store.setIslandDisplay(name) }
                }
            }
            if service.geometry.hasNotch {
                IslandNote("The notch sits on the camera notch of this display and cannot move sideways.")
            } else {
                let offset = store.settings.islandOffsetX ?? 0
                HStack(spacing: 10) {
                    Text("Sideways").font(.system(size: 11.5)).foregroundStyle(IslandLamp.cream.opacity(0.6))
                    Slider(value: Binding(get: { offset }, set: { store.setIslandOffsetX($0.rounded()) }), in: -400...400, step: 10)
                        .controlSize(.small)
                    Text(offset == 0 ? "Centre" : "\(Int(offset)) pt")
                        .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(IslandLamp.cream.opacity(0.8))
                        .frame(width: 54, alignment: .trailing)
                    Button("Reset") { store.setIslandOffsetX(0) }.buttonStyle(SecondaryButtonStyle()).disabled(offset == 0)
                }
                IslandNote("This display has no notch, so the notch is a pill at the top; move it sideways here.")
            }
        }
    }

    @ViewBuilder private var updates: some View {
        if updater.isAvailable {
            HStack(spacing: 12) {
                IslandSettingRow(title: "Check automatically", detail: "Version \(updater.versionString)") {
                    IslandMiniSwitch(isOn: Binding(get: { updater.automaticallyChecks }, set: { updater.automaticallyChecks = $0 }),
                                     label: "Check for updates automatically")
                }
                Button("Check now") { updater.checkForUpdates() }
                    .buttonStyle(PrimaryButtonStyle(compact: true)).disabled(!updater.canCheck)
            }
        } else {
            IslandNote("Updates are not configured in this build (version \(updater.versionString)).")
        }
    }

    @ViewBuilder private var master: some View {
        IslandSettingRow(title: "Show the notch", detail: "Off hides the notch everywhere. Turn it back on from the menu bar.") {
            IslandMiniSwitch(isOn: Binding(get: { store.settings.islandEnabled ?? true }, set: { store.setIslandEnabled($0) }),
                             label: "Show the notch")
        }
    }
}

// MARK: - Building blocks

/// A softly lit group with a quiet title: one thing the page is about.
struct IslandSettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.6)
                .foregroundStyle(IslandLamp.cream.opacity(0.42))
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 11) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6))
        }
    }
}

/// A folded group: a row with a chevron; the settings inside slide open under it.
struct IslandSettingsDisclosure<Content: View>: View {
    let title: String
    var icon: String?
    var badge: String?
    var open: Binding<Bool>?
    @ViewBuilder let content: Content
    @State private var ownOpen = false
    @State private var hovering = false

    init(title: String, icon: String? = nil, badge: String? = nil, open: Binding<Bool>? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.badge = badge
        self.open = open
        self.content = content()
    }

    private var isOpen: Bool { open?.wrappedValue ?? ownOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(IslandMotion.swipe) {
                    if let open { open.wrappedValue.toggle() } else { ownOpen.toggle() }
                }
            } label: {
                HStack(spacing: 9) {
                    if let icon {
                        Image(systemName: icon).font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(IslandLamp.cream.opacity(0.6)).frame(width: 18)
                    }
                    Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.92))
                    Spacer(minLength: 6)
                    if let badge {
                        Text(badge).font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(IslandLamp.cream.opacity(0.6))
                            .padding(.horizontal, 7).frame(height: 18)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(IslandLamp.cream.opacity(0.4))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 12).frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { hovering = $0 }
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 12)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(hovering && !isOpen ? 0.065 : 0.045)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(IslandLamp.hover, value: hovering)
    }
}

/// A label with a line of explanation on the left and its control on the right.
struct IslandSettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.92))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control
        }
    }
}

/// A small explanatory line under a control.
struct IslandNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row of chips that wraps.
struct IslandChoiceRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { WrapLayout(spacing: 6, lineSpacing: 6) { content } }
}

/// One choice among a few: lit cream when it is the one.
struct IslandChip: View {
    let title: String
    let selected: Bool
    var help = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(selected ? IslandLamp.ink : IslandLamp.cream.opacity(hovering ? 0.95 : 0.72))
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(selected ? AnyShapeStyle(IslandLamp.cream.opacity(0.92))
                                                    : AnyShapeStyle(Color.white.opacity(hovering ? 0.13 : 0.07))))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .animation(IslandLamp.hover, value: selected)
        .help(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The notch's own switch: a small capsule, amber when on.
struct IslandMiniSwitch: View {
    @Binding var isOn: Bool
    var label = ""

    var body: some View {
        Button {
            withAnimation(OrcMotion.snappy) { isOn.toggle() }
        } label: {
            ZStack {
                Capsule().fill(isOn ? AnyShapeStyle(IslandLamp.glow.opacity(0.9)) : AnyShapeStyle(Color.white.opacity(0.14)))
                Circle().fill(Color.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .frame(width: 15, height: 15)
                    .offset(x: isOn ? 6.5 : -6.5)
            }
            .frame(width: 32, height: 19)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}


// MARK: - Shortcuts

/// One global shortcut: its keys as a pill; a click listens for the next combination.
private struct HotKeyRow: View {
    @ObservedObject var store: AppStore
    let action: HotKeyAction
    @State private var listening = false
    @State private var monitor: Any?
    @State private var hovering = false

    private var combo: HotKeyCombo { store.settings.hotKeyBindings?[action.rawValue] ?? action.defaultCombo }
    private var isDefault: Bool { store.settings.hotKeyBindings?[action.rawValue] == nil }

    var body: some View {
        IslandSettingRow(title: action.title, detail: action.detail) {
            HStack(spacing: 6) {
                if !isDefault {
                    Button { store.setHotKey(action, to: nil) } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(IslandLamp.cream.opacity(0.55)).frame(width: 22, height: 22).contentShape(Circle())
                    }
                    .buttonStyle(.plain).focusable(false).help("Back to \(action.defaultCombo.label)")
                }
                Button { listening ? stop() : listen() } label: {
                    Text(listening ? "Press keys…" : combo.label)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(listening ? IslandLamp.ink : IslandLamp.cream.opacity(combo.isCleared ? 0.45 : 0.92))
                        .padding(.horizontal, 11).frame(minWidth: 64, minHeight: 26)
                        .background(Capsule().fill(listening ? AnyShapeStyle(IslandLamp.cream.opacity(0.92))
                                                             : AnyShapeStyle(Color.white.opacity(hovering ? 0.13 : 0.07))))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).focusable(false)
                .onHover { hovering = $0 }
                .help("Click, then press the new shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func listen() {
        listening = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = HotKeyCombo.modifiers(of: event.modifierFlags)
            if event.keyCode == 53 { stop(); return nil }                       // Escape
            if (event.keyCode == 51 || event.keyCode == 117), modifiers == 0 {   // Delete: off
                store.setHotKey(action, to: .cleared); stop(); return nil
            }
            // Plain keys would take typing away from every app.
            guard modifiers & UInt32(controlKey | optionKey | cmdKey) != 0 else { NSSound.beep(); return nil }
            store.setHotKey(action, to: HotKeyCombo(keyCode: UInt32(event.keyCode), modifiers: modifiers))
            stop()
            return nil
        }
    }

    private func stop() {
        listening = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
