import ApplicationServices
import SwiftUI

/// The island's settings, shown inside the open island in place of the app (the gear in its corner): which apps the
/// island carries, how it opens, and how much of a title the closed island shows.
struct IslandSettingsView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    /// In its own window (`IslandSettingsPopup`): wider rows, chips wrap onto more lines instead of scrolling sideways.
    var roomy = false
    @ObservedObject private var tracker = DayTracker.shared
    @ObservedObject private var rivals = RivalNotchApps.shared
    @State private var claudeConnected = ClaudeCodeHooks.isConnected()
    @State private var axTrusted = AXIsProcessTrusted()
    /// The rarely changed rows (what announces, system overlays, notices, timings) stay folded until asked for.
    @ObservedObject private var navigation = IslandSettingsNavigation.shared
    private var showMore: Bool { navigation.showMore }

    var body: some View {
        let apps = service.islandCapableApps(in: store)
        VStack(alignment: .leading, spacing: roomy ? 16 : 11) {
            if !rivals.running.isEmpty {
                row("Which notch") {
                    chips {
                        IslandChip(title: RivalNotchApps.selfName, icon: "capsule.tophalf.filled", on: rivals.isOwner(RivalNotchApps.selfKey)) {
                            withAnimation(OrcMotion.snappy) { rivals.choose(RivalNotchApps.selfKey) }
                        }
                        .help("NotchApps draws the notch. Orc is told and keeps working without drawing its own.")
                        ForEach(rivals.running) { rival in
                            IslandChip(title: rival.name, icon: "rectangle.topthird.inset.filled", on: rivals.isOwner(rival.key)) {
                                withAnimation(OrcMotion.snappy) { rivals.choose(rival.key) }
                            }
                            .help("Show \(rival.name)'s notch: NotchApps keeps working but draws nothing while it runs.")
                        }
                    }
                }
            }
            row("Apps") {
                if apps.isEmpty {
                    Text("No app has an island yet").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                } else {
                    chips {
                        ForEach(apps, id: \.id) { app in
                            let shown = service.isShown(app.id, in: store)
                            IslandChip(title: app.name, icon: app.icon.isEmpty ? "app.dashed" : app.icon, on: shown, check: true) {
                                withAnimation(OrcMotion.snappy) { store.setIslandApp(app.id, shown: !shown) }
                            }
                            .help(shown ? "Shown in the island: click to take \(app.name) out" : "Click to show \(app.name) in the island")
                        }
                    }
                }
            }
            row("Opens on") {
                chips {
                    ForEach(IslandOpenMode.allCases) { mode in
                        IslandChip(title: mode.title, on: service.openMode(in: store) == mode) {
                            withAnimation(OrcMotion.snappy) { store.setIslandOpenMode(mode) }
                        }
                        .help(mode.help)
                    }
                }
            }
            row("Timers") {
                chips {
                    let several = store.settings.islandSeveralTimers ?? false
                    IslandChip(title: "One at a time", icon: "1.circle", on: !several) { withAnimation(OrcMotion.snappy) { store.setIslandSeveralTimers(false) } }
                        .help("Starting a task timer (Tasks, Productive, ...) stops the one that ran")
                    IslandChip(title: "Several at once", icon: "square.stack", on: several) { withAnimation(OrcMotion.snappy) { store.setIslandSeveralTimers(true) } }
                        .help("Task timers run side by side")
                }
            }
            row("Day tracker") {
                chips {
                    IslandChip(title: tracker.isOn ? "On" : "Off", icon: tracker.isOn ? "clock.fill" : "clock", on: tracker.isOn, check: true) {
                        withAnimation(OrcMotion.snappy) { tracker.setOn(!tracker.isOn) }
                    }
                    .help(tracker.isOn ? "Tracks your day: task timers in the island, Untitled when none runs. Click to stop"
                                       : "Click to track your day: time on task timers, and Untitled time between them")
                    IslandChip(title: "Time log", icon: "list.bullet.rectangle", on: false) { tracker.showLog() }
                        .help("Every tracked stretch per day, with how much was Untitled and when")
                }
            }
            Button {
                withAnimation(OrcMotion.snappy) { navigation.showMore.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(showMore ? "Fewer settings" : "More settings")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showMore ? 180 : 0))
                }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            if showMore {
            if !apps.isEmpty {
                row("Announces") {
                    chips {
                        ForEach(apps, id: \.id) { app in
                            let allowed = service.mayAnnounce(app.id, in: store)
                            IslandChip(title: app.name, icon: allowed ? "bell.fill" : "bell.slash", on: allowed, check: true) {
                                withAnimation(OrcMotion.snappy) { store.setIslandAnnounces(app.id, allowed: !allowed) }
                            }
                            .help(allowed ? "Shows a process of \(app.name) larger for a moment when it starts: click to keep it quiet"
                                          : "Quiet: its processes join the list without being announced")
                        }
                    }
                }
            }
            row("Notch") {
                chips {
                    let follows = store.settings.islandMiniFollowsOpened ?? true
                    IslandChip(title: "Last opened", on: follows) { withAnimation(OrcMotion.snappy) { store.setIslandMiniFollowsOpened(true) } }
                        .help("The process you opened last in the island shows in the closed island")
                    IslandChip(title: "Keeps first", on: !follows) { withAnimation(OrcMotion.snappy) { store.setIslandMiniFollowsOpened(false) } }
                        .help("The closed island keeps the process it shows until that one stops")
                }
            }
            row("Width") {
                chips {
                    let current = store.settings.islandScale ?? 1
                    ForEach([1.0, 1.5, 2.0, 2.5], id: \.self) { value in
                        IslandChip(title: value == 1 ? "Normal" : "\(Int(value * 100))%", on: abs(current - value) < 0.1) { withAnimation(OrcMotion.snappy) { store.setIslandScale(value) } }
                            .help(value == 1 ? "The usual island: a list, one app at a time" : "A wider island with the active apps side by side")
                    }
                }
            }
            row("Paused") {
                chips {
                    let keep = store.settings.islandKeepPausedMedia ?? true
                    IslandChip(title: "Leaves", on: !keep) { withAnimation(OrcMotion.snappy) { store.setIslandKeepPausedMedia(false) } }
                        .help("A paused process (music, a timer) leaves the island until it runs again")
                    IslandChip(title: "Stays", on: keep) { withAnimation(OrcMotion.snappy) { store.setIslandKeepPausedMedia(true) } }
                        .help("Paused processes stay in the island")
                }
            }
            row("Wave") {
                chips {
                    let on = store.settings.islandWaves ?? true
                    IslandChip(title: "Off", on: !on) { withAnimation(OrcMotion.snappy) { store.setIslandWaves(false) } }
                        .help("Questions and notices do not send rings across the screen")
                    IslandChip(title: "On", on: on) {
                        withAnimation(OrcMotion.snappy) { store.setIslandWaves(true) }
                        IslandWave.shared.play(tint: nil, geometry: service.geometry, store: store)
                    }
                    .help("Rings spread from the notch across the screen when something asks for attention (a preview plays now)")
                }
            }
            row("Announce") {
                chips {
                    ForEach([0.0, 2, 3, 5], id: \.self) { seconds in
                        IslandChip(title: seconds == 0 ? "Off" : "\(Int(seconds)) s", on: service.announceSeconds(in: store) == seconds) {
                            withAnimation(OrcMotion.snappy) { store.setIslandAnnounceSeconds(seconds) }
                        }
                        .help(seconds == 0 ? "New processes join the list without being shown larger" : "How long a new process is shown larger before it settles")
                    }
                }
            }
            row("Closes") {
                chips {
                    ForEach([0.0, 0.4, 0.8, 1.5], id: \.self) { seconds in
                        IslandChip(title: seconds == 0 ? "At once" : "After \(seconds.formatted()) s", on: IslandService.closeDelay(in: store) == seconds) {
                            withAnimation(OrcMotion.snappy) { store.setIslandCloseDelay(seconds) }
                        }
                        .help("How long the island stays after the pointer leaves it")
                    }
                }
            }
            row("System") {
                chips {
                    ForEach(IslandHUD.Kind.allCases) { kind in
                        let on = SystemHUD.enabled(kind, in: store)
                        IslandChip(title: kind.title, icon: kind.icon, on: on, check: true) {
                            withAnimation(OrcMotion.snappy) { store.setIslandHUD(kind, on: !on) }
                        }
                        .help(on ? "Shows \(kind.title.lowercased()) changes in the island: click to stop" : "Click to show \(kind.title.lowercased()) changes in the island")
                    }
                }
            }
            row("Notices") {
                chips {
                    let also = store.settings.islandNotificationsAlsoMacOS ?? false
                    IslandChip(title: "Island", on: !also) { withAnimation(OrcMotion.snappy) { store.setIslandNotificationsAlsoMacOS(false) } }
                        .help("NotchApps' notifications show in the island only")
                    IslandChip(title: "Island + macOS", on: also) { withAnimation(OrcMotion.snappy) { store.setIslandNotificationsAlsoMacOS(true) } }
                        .help("NotchApps' notifications show in the island and as macOS banners")
                }
            }
            row("Other apps") {
                chips {
                    let current = IslandSystemNoticeMode.current(in: store)
                    ForEach(IslandSystemNoticeMode.allCases) { mode in
                        IslandChip(title: mode.title, on: current == mode) {
                            withAnimation(OrcMotion.snappy) { store.setIslandSystemNotices(mode) }
                        }
                        .help(mode.help)
                    }
                    if current != .off && !axTrusted {
                        IslandChip(title: "Allow Accessibility", icon: "lock.open", on: false) {
                            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                        }
                        .help("Reading other apps' banners needs Accessibility access for NotchApps (System Settings › Privacy & Security › Accessibility)")
                    }
                }
            }
            row("Outside") {
                chips {
                    IslandChip(title: claudeConnected ? "Claude Code hooks" : "Connect Claude Code", icon: "sparkle", on: claudeConnected, check: true) {
                        do {
                            try ClaudeCodeHooks.setConnected(!claudeConnected)
                            claudeConnected = ClaudeCodeHooks.isConnected()
                            // Connecting is the user's yes: Claude Code does not ask again in the island.
                            if claudeConnected { IslandIngress.shared.allow(key: "claude-code") }
                        } catch {
                            AppLog.error("Claude Code hooks: \(error.localizedDescription)", source: "island")
                        }
                    }
                    .help(claudeConnected ? "Claude Code reports its sessions here (hooks in ~/.claude/settings.json). Click to remove the hooks"
                                          : "Adds NotchApps' hooks to ~/.claude/settings.json (a backup is kept), so Claude Code shows work, questions and Allow / Deny here")
                    ForEach(store.settings.islandSources ?? [], id: \.id) { source in
                        IslandChip(title: source.name, icon: source.icon, on: source.allowed, check: true) {
                            withAnimation(OrcMotion.snappy) { IslandIngress.shared.setAllowed(source, !source.allowed) }
                        }
                        .help(source.allowed ? "Allowed to show in the island: click to refuse \(source.name)" : "Refused: click to allow \(source.name)")
                    }
                }
            }
            }
        }
        .padding(.horizontal, roomy ? 22 : 18)
        .padding(.top, roomy ? 4 : 10)
        .padding(.bottom, roomy ? 18 : 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: roomy ? .firstTextBaseline : .center, spacing: roomy ? 14 : 10) {
            Text(title)
                .font(.system(size: roomy ? 12.5 : 11, weight: .medium))
                .foregroundStyle(.white.opacity(roomy ? 0.55 : 0.45))
                .frame(width: roomy ? 96 : 62, alignment: .leading)
            content()
        }
    }

    /// A row of chips. In the island it scrolls sideways when it does not fit, with soft fades at the edges; in the
    /// settings window the chips wrap.
    @ViewBuilder private func chips<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if roomy {
            WrapLayout(spacing: 7, lineSpacing: 7) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { content() }.padding(.horizontal, 2).padding(.vertical, 1)
            }
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 6)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                }
            )
        }
    }
}

/// One choice in the island's settings: a capsule, filled when on. With `check`, it reads as a checkbox.
private struct IslandChip: View {
    let title: String
    var icon: String?
    let on: Bool
    var check = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
                }
                Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                if check {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(on ? 0.95 : 0.35))
                }
            }
            .foregroundStyle(.white.opacity(on ? 0.95 : 0.55))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(on ? 0.18 : (hovering ? 0.1 : 0.06))))
            .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0.16 : 0.06), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(OrcMotion.snappy, value: on)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
