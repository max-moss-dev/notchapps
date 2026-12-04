import ServiceManagement
import SwiftUI

/// One everyday switch of the notch: a colour of its own, lit while on, grey while off.
@MainActor
struct IslandSwitch: Identifiable {
    let id: String
    let title: String
    let icon: String
    let colors: [Color]
    let help: String
    let isOn: Bool
    let set: (Bool) -> Void

    /// The switches in the order the grid shows them: Claude first.
    static func all(store: AppStore, service: IslandService, claude: ClaudeConnection) -> [IslandSwitch] {
        let settings = store.settings
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        func plain(_ key: WritableKeyPath<AppSettings, Bool?>) -> (Bool) -> Void { { store.setIslandSwitch(key, on: $0) } }
        let huds = IslandHUD.Kind.allCases
        return [
            IslandSwitch(id: "claude", title: "Claude", icon: "sparkle",
                         colors: [ClaudeLook.soft, ClaudeLook.deep],
                         help: "Claude Code sessions in the notch: what runs, questions to answer, finished replies. Adds hooks to ~/.claude/settings.json.",
                         isOn: claude.connected) { claude.set($0) },
            IslandSwitch(id: "waves", title: "Waves", icon: "water.waves",
                         colors: [rgb(0.45, 0.86, 0.98), rgb(0.22, 0.52, 0.95)],
                         help: "Light under the menu bar and a wave across the screen when something starts, ends or needs you.",
                         isOn: settings.islandWaves ?? true) { on in
                             store.setIslandSwitch(\.islandWaves, on: on)
                             if on { service.sendWave(tint: ClaudeLook.tintHex) }
                         },
            IslandSwitch(id: "sounds", title: "Sounds", icon: "speaker.wave.2.fill",
                         colors: [rgb(1.0, 0.62, 0.80), rgb(0.91, 0.32, 0.62)],
                         help: "A soft chime with a wave and when something lands in the notch.",
                         isOn: settings.islandSounds ?? true, set: plain(\.islandSounds)),
            IslandSwitch(id: "hero", title: "Hero", icon: "eyes",
                         colors: [rgb(1.0, 0.80, 0.45), rgb(0.96, 0.55, 0.30)],
                         help: "The little creature in the idle notch that watches the pointer (displays without a camera notch).",
                         isOn: settings.islandMascot ?? true, set: plain(\.islandMascot)),
            IslandSwitch(id: "media", title: "Player", icon: "music.note",
                         colors: [rgb(1.0, 0.48, 0.52), rgb(0.80, 0.24, 0.75)],
                         help: "What plays on this Mac: music, videos, podcasts.",
                         isOn: settings.islandMedia ?? true) { on in
                             store.setIslandSwitch(\.islandMedia, on: on)
                             NowPlayingService.shared.sync(store: store)
                         },
            IslandSwitch(id: "shelf", title: "File shelf", icon: "tray.and.arrow.down.fill",
                         colors: [rgb(1.0, 0.86, 0.42), rgb(0.93, 0.62, 0.14)],
                         help: "Carry a file to the notch and a pad slides out to keep it.",
                         isOn: settings.islandShelf ?? true, set: plain(\.islandShelf)),
            IslandSwitch(id: "snow", title: "Snow", icon: "snowflake",
                         colors: [rgb(0.80, 0.92, 1.0), rgb(0.48, 0.70, 0.95)],
                         help: "A few soft snowflakes drifting inside the open notch.",
                         isOn: settings.islandSnow ?? true, set: plain(\.islandSnow)),
            IslandSwitch(id: "hud", title: "Volume HUD", icon: "slider.horizontal.3",
                         colors: [rgb(0.66, 0.62, 1.0), rgb(0.42, 0.34, 0.90)],
                         help: "Volume, brightness, keyboard light and power changes shown in the notch.",
                         isOn: huds.contains { !(settings.islandHUDOff ?? []).contains($0.rawValue) }) { on in
                             huds.forEach { store.setIslandHUD($0, on: on) }
                         },
            IslandSwitch(id: "notices", title: "Alerts", icon: "bell.badge.fill",
                         colors: [rgb(1.0, 0.56, 0.42), rgb(0.93, 0.26, 0.26)],
                         help: "Other apps' notifications shown in the notch (needs Accessibility access).",
                         isOn: (settings.islandSystemNotices ?? IslandSystemNoticeMode.island.rawValue) != IslandSystemNoticeMode.off.rawValue) { on in
                             store.setIslandSystemNotices(on ? .island : .off)
                         },
            IslandSwitch(id: "hover", title: "Hover open", icon: "cursorarrow.rays",
                         colors: [rgb(0.55, 0.93, 0.66), rgb(0.14, 0.66, 0.52)],
                         help: "On: resting the pointer on the notch opens it, and leaving closes it. Off: a click opens it, and a click outside closes it.",
                         isOn: service.openMode(in: store) == .hover || service.openMode(in: store) == .delayed) { on in
                             store.setIslandOpenMode(on ? .hover : .preview)
                         },
            IslandSwitch(id: "login", title: "At login", icon: "power",
                         colors: [rgb(0.72, 0.90, 0.40), rgb(0.32, 0.68, 0.22)],
                         help: "Start the app when you log in.",
                         isOn: claude.opensAtLogin) { claude.setOpensAtLogin($0) },
            IslandSwitch(id: "hotkey", title: "Hotkey ⌃⌥␣", icon: "keyboard.fill",
                         colors: [rgb(0.62, 0.80, 0.92), rgb(0.30, 0.48, 0.66)],
                         help: "Control-Option-Space opens and closes the notch.",
                         isOn: settings.hotKeyEnabled) { store.setHotKeyEnabled($0) },
        ]
    }
}

/// The switches whose state lives outside the app's settings: the Claude Code hooks and the login item.
@MainActor
final class ClaudeConnection: ObservableObject {
    static let shared = ClaudeConnection()
    @Published private(set) var connected = false
    @Published private(set) var opensAtLogin = false
    @Published private(set) var problem: String?

    func refresh() {
        connected = ClaudeCodeHooks.isConnected()
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Adds or removes this app's hooks in Claude Code's settings; the user's own hooks stay as they are.
    func set(_ connect: Bool) {
        problem = nil
        do {
            try ClaudeCodeHooks.setConnected(connect)
            if connect { IslandIngress.shared.allow(key: "claude-code") }
            AppLog.info(connect ? "Claude Code hooks added" : "Claude Code hooks removed", source: "island")
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }

    func setOpensAtLogin(_ on: Bool) {
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Login item: \(error.localizedDescription)"
        }
        refresh()
    }
}

/// Settings inside the notch: a grid of coloured switches, and a way to the detailed window.
struct IslandQuickSettings: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    @ObservedObject private var claude = ClaudeConnection.shared
    @State private var hovered: String?
    @State private var appeared = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        let switches = IslandSwitch.all(store: store, service: service, claude: claude)
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Array(switches.enumerated()), id: \.element.id) { index, item in
                        IslandSwitchTile(item: item) { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
                            .modifier(IslandMotion.Stagger(index: index / 2, shown: appeared))
                    }
                    detailedTile
                        .modifier(IslandMotion.Stagger(index: 6, shown: appeared))
                }
                // One line that explains what is under the pointer, or what went wrong.
                Text(claude.problem ?? switches.first { $0.id == hovered }?.help ?? "Colour is on, grey is off.")
                    .font(.system(size: 11))
                    .foregroundStyle(claude.problem == nil ? IslandLamp.cream.opacity(0.5) : Color(red: 1, green: 0.5, blue: 0.45))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .animation(IslandLamp.hover, value: hovered)
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
        .onAppear {
            claude.refresh()
            appeared = true
        }
    }

    /// Everything else lives in the settings window.
    private var detailedTile: some View {
        Button {
            service.close(store: store)
            SettingsWindowController.shared.show(.island)
        } label: {
            VStack(spacing: 7) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(IslandLamp.cream.opacity(0.75))
                    .frame(width: 38, height: 38)
                    .background(Circle().strokeBorder(IslandLamp.cream.opacity(0.28), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])))
                Text("More…").font(.system(size: 11, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.75))
            }
            .frame(maxWidth: .infinity, minHeight: IslandSwitchTile.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("All settings")
    }
}

private struct IslandSwitchTile: View {
    static let height: CGFloat = 80
    let item: IslandSwitch
    let hover: (Bool) -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(OrcMotion.bouncy) { item.set(!item.isOn) }
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(item.isOn
                              ? AnyShapeStyle(LinearGradient(colors: item.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                              : AnyShapeStyle(Color.white.opacity(0.07)))
                    Image(systemName: item.icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(item.isOn ? Color.white : Color.white.opacity(0.34))
                        .shadow(color: .black.opacity(item.isOn ? 0.25 : 0), radius: 1, y: 1)
                }
                .frame(width: 38, height: 38)
                .shadow(color: item.colors[0].opacity(item.isOn ? 0.55 : 0), radius: 9, y: 2)
                .scaleEffect(hovering ? 1.1 : 1)
                Text(item.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandLamp.cream.opacity(item.isOn ? 0.95 : 0.45))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: Self.height)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(item.isOn ? item.colors[1].opacity(hovering ? 0.22 : 0.14) : Color.white.opacity(hovering ? 0.07 : 0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(item.isOn ? item.colors[0].opacity(0.28) : Color.white.opacity(0.05), lineWidth: 0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0; hover($0) }
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: hovering)
        .help(item.help)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.isOn ? "On" : "Off")
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
    }
}
