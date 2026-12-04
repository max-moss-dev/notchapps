import AppKit
import SwiftUI

/// Native content for an island app without a page of its own: what it last sent with `orc.island.update`.
struct NativeIslandCard: View {
    let app: MiniAppDefinition
    let content: IslandContent?
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    var body: some View {
        if let content, content.style == .media { mediaBody(content) } else { statusBody }
    }

    /// Playback, after a system player: big cover, title and artist, a thin progress line and icon-only controls.
    private func mediaBody(_ content: IslandContent) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                if let image = content.image {
                    IslandArtwork(source: image, size: IslandGeometry.mediaArtwork, radius: 12)
                } else {
                    Image(systemName: content.displayIcon ?? "music.note")
                        .font(.system(size: 22, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.7))
                        .frame(width: IslandGeometry.mediaArtwork, height: IslandGeometry.mediaArtwork)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(0.08)))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(content.title.isEmpty ? app.name : content.title)
                        .font(IslandLamp.title(14)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                    if let subtitle = content.subtitle {
                        Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                IslandEqualizer(playing: content.playing ?? true, tint: IslandArtworkStore.shared.tint(for: content))
            }
            .contentShape(Rectangle())
            .onTapGesture { service.openApp(app.id, store: store) }
            if let progress = content.progress {
                HStack(spacing: 10) {
                    if let duration = content.duration {
                        Text(IslandContent.clock(progress * duration, roundingUp: false)).frame(minWidth: 30, alignment: .leading)
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(IslandLamp.warm.opacity(0.14))
                            Capsule().fill(IslandLamp.warm.opacity(0.85)).frame(width: max(3, proxy.size.width * progress))
                        }
                    }
                    .frame(height: 4)
                    .animation(.linear(duration: 1), value: progress)
                    if let duration = content.duration {
                        Text("-" + IslandContent.clock((1 - progress) * duration)).frame(minWidth: 34, alignment: .trailing)
                    }
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(IslandLamp.cream.opacity(0.55))
                .frame(height: 14)
            }
            HStack(spacing: 18) {
                ForEach(Array(content.actions.enumerated()), id: \.element.id) { index, action in
                    IslandTransportButton(action: action, prominent: content.actions.count == 3 && index == 1) {
                        service.sendAction(action, to: app.id, key: service.activity(for: app.id)?.key ?? "main", store: store)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 10)
    }

    private var statusBody: some View {
        let tint = Color(islandHex: content?.displayTint) ?? IslandLamp.cream
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let image = content?.image {
                    IslandArtwork(source: image, size: 38, radius: 10)
                } else {
                    Image(systemName: content?.displayIcon ?? (app.icon.isEmpty ? "app.dashed" : app.icon))
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
                        .frame(width: 38, height: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandLamp.warm.opacity(0.08)))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(content?.title.isEmpty == false ? content!.title : app.name)
                        .font(IslandLamp.title(14)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                    if let subtitle = content?.subtitle {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.6)).lineLimit(1)
                    } else if content == nil {
                        Text("Nothing running").font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.45))
                    }
                }
                Spacer(minLength: 8)
                if let content {
                    IslandLiveText(content: content) { text in
                        Text(text).font(IslandLamp.title(18).monospacedDigit()).foregroundStyle(IslandLamp.cream)
                    }
                }
            }
            if let progress = content?.progress {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(IslandLamp.warm.opacity(0.12))
                        Capsule().fill(tint).frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 4)
            }
            if let actions = content?.actions, !actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(actions, id: \.id) { action in
                        Button { service.sendAction(action, to: app.id, key: service.activity(for: app.id)?.key ?? "main", store: store) } label: {
                            Label(action.title, systemImage: action.icon ?? "")
                                .labelStyle(IslandActionLabelStyle(hasIcon: action.icon != nil))
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12).frame(height: 26)
                                .background(Capsule().fill(IslandLamp.warm.opacity(0.12)))
                                .foregroundStyle(IslandLamp.cream)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12)
        .contentShape(Rectangle())
        .onTapGesture { service.openApp(app.id, store: store) }
    }
}

/// Everything on one screen: what waits for the user, then what runs and what Claude finished, each as one row with its
/// controls. A row opens where it happens.
struct IslandOverview: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    var shown = true

    var body: some View {
        let rows = service.overviewActivities
        if rows.isEmpty {
            IslandEmptyState(title: "All quiet", action: "Browse apps") {
                withAnimation(IslandMotion.swipe) { service.select(.launcher, store: store) }
            }
            .modifier(IslandMotion.Stagger(index: 0, shown: shown))
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) { activityList(rows) }
                    .onChange(of: service.expandedID) { id in
                        guard let id else { return }
                        // Once the panel is measured and the island has grown, its row is brought into view.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            guard service.expandedID == id else { return }
                            withAnimation(IslandMotion.swipe) { proxy.scrollTo(id) }
                        }
                    }
            }
        }
    }

    private func activityList(_ rows: [IslandService.Activity]) -> some View {
        VStack(alignment: .leading, spacing: IslandGeometry.overviewSpacing) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, activity in
                IslandActivityRow(activity: activity, app: store.miniApp(with: activity.appID), service: service,
                                  store: store, prominent: index == 0)
                    .overlay(alignment: .bottom) {
                        // A hairline that starts under the text, not the icon, so the icons read as one column.
                        if index < rows.count - 1 {
                            Rectangle().fill(IslandLamp.warm.opacity(0.07)).frame(height: 0.5)
                                .padding(.leading, 44)
                                .offset(y: IslandGeometry.overviewSpacing / 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .modifier(IslandMotion.Stagger(index: index, shown: shown))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, IslandGeometry.overviewPadding)
        .animation(OrcMotion.snappy, value: rows.map(\.id))
    }
}

/// Nothing to show: the little hero, a calm title and the one action that fills the space.
struct IslandEmptyState: View {
    let title: String
    let action: String
    let perform: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 8) {
            IslandMascot(mood: .calm)
                .frame(width: 44, height: 34)
            Text(title)
                .font(IslandLamp.title(13, .medium)).foregroundStyle(IslandLamp.cream.opacity(0.7))
                .lineLimit(1)
            Button(action: perform) {
                HStack(spacing: 4) {
                    Text(action)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : 0.85))
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(Capsule().fill(IslandLamp.warm.opacity(hovering ? 0.16 : 0.09)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(IslandLamp.hover, value: hovering)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: IslandGeometry.emptyHeight)
        .padding(.bottom, 8)
    }
}

/// and for something waiting an orange mark and a close button. A thin line under it shows progress.
struct IslandActivityRow: View {
    let activity: IslandService.Activity
    let app: MiniAppDefinition?
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    var prominent = false
    @State private var hovering = false

    var body: some View {
        Group {
            if activity.content.alarm {
                VStack(alignment: .leading, spacing: 0) {
                    alarmBody
                    panel
                }
            } else {
                rowBody
            }
        }
        .padding(.horizontal, 2)
    }

    /// A session's row opens a panel in place; any other row opens where it happens.
    private var opensPanel: Bool { service.opensPanel(activity) }
    private var open: Bool { service.expandedID == activity.id }

    @ViewBuilder private var panel: some View {
        if opensPanel && open {
            IslandTaskPanel(task: service.panelTask(for: activity), activity: activity, service: service, store: store)
                .id(activity.id)
                .transition(.opacity)
        }
    }

    /// The same mark on every session's row: the panel under it opens and closes.
    private var disclosure: some View {
        IslandRowButton(icon: open ? "chevron.up" : "chevron.down", title: open ? "Hide details" : "Details", small: true) {
            withAnimation(IslandMotion.swipe) { service.togglePanel(activity.id) }
        }
    }

    /// An alarm or a question is never cut short: full title and text, and buttons that say what they do.
    private var alarmBody: some View {
        let content = activity.content
        let tint = Color(islandHex: content.displayTint) ?? IslandLamp.cream
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                leading(content, tint: tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title.isEmpty ? app?.name ?? "" : content.title)
                        .font(IslandLamp.title(14)).foregroundStyle(IslandLamp.cream)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(content.subtitle ?? app?.name ?? "")
                        .font(.system(size: 11.5)).foregroundStyle(IslandLamp.cream.opacity(0.6))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                IslandLiveText(content: content) { text in
                    Text(text).font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundStyle(tint).lineLimit(1).fixedSize()
                }
                if opensPanel { disclosure }
            }
            .contentShape(Rectangle())
            .onTapGesture { if opensPanel { tapped() } }
            HStack(spacing: 6) {
                ForEach(Array(content.actions.enumerated()), id: \.element.id) { index, action in
                    IslandAlarmButton(icon: action.icon, title: action.title, primary: index == 0,
                                      tint: IslandAlarmButton.tint(for: action, row: tint)) {
                        service.sendAction(action, to: activity.appID, key: activity.key, store: store)
                    }
                }
                Spacer(minLength: 0)
                // A session is dismissed from its panel, like every other.
                if !opensPanel {
                    IslandRowButton(icon: "xmark", title: "Dismiss", small: true) {
                        withAnimation(OrcMotion.snappy) { service.dismiss(activity) }
                    }
                }
            }
        }
        .frame(height: IslandGeometry.alarmRow, alignment: .top)
        .padding(.top, 4)
    }

    private var rowBody: some View {
        let content = activity.content
        let tint = Color(islandHex: content.displayTint) ?? IslandLamp.cream
        let detail = content.subtitle ?? app?.name ?? ""
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                leading(content, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(content.title.isEmpty ? app?.name ?? "" : content.title)
                        .font(prominent ? IslandLamp.title(16) : .system(size: 12.5, weight: .semibold))
                        .foregroundStyle(IslandLamp.cream).lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.55)).lineLimit(1)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                if content.style == .media {
                    IslandEqualizer(playing: content.playing ?? true, tint: IslandArtworkStore.shared.tint(for: content))
                } else {
                    IslandLiveText(content: content) { text in
                        Text(text)
                            .font(IslandLamp.title(prominent ? 16 : 12.5, .medium)).monospacedDigit()
                            .foregroundStyle(activity.waits ? tint : IslandLamp.cream.opacity(0.86))
                            .lineLimit(1).fixedSize()
                    }
                }
                HStack(spacing: 2) {
                    ForEach(content.actions, id: \.id) { action in
                        IslandRowButton(icon: action.icon, title: action.title) {
                            service.sendAction(action, to: activity.appID, key: activity.key, store: store)
                        }
                    }
                    if opensPanel {
                        disclosure
                    } else if activity.waits {
                        IslandRowButton(icon: "xmark", title: "Dismiss", small: true) {
                            withAnimation(OrcMotion.snappy) { service.dismiss(activity) }
                        }
                    }
                }
            }
            .frame(height: prominent ? IslandGeometry.leadRow : IslandGeometry.overviewRow)
            .contentShape(Rectangle())
            .onTapGesture { tapped() }
            panel
            if content.hasProgress {
                IslandLiveProgress(content: content) { progress in
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(IslandLamp.warm.opacity(0.12))
                            Capsule().fill(content.style == .media ? IslandLamp.warm.opacity(0.8) : tint).frame(width: max(2, proxy.size.width * progress))
                        }
                    }
                    .animation(.linear(duration: 1), value: progress)
                }
                .frame(height: 2)
                .padding(.leading, prominent ? 50 : 42)
                .padding(.bottom, IslandGeometry.overviewProgress - 2)
            }
        }
        // A soft highlight under the pointer says the row can be clicked (it opens its panel or the app's page).
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.07 : 0)).padding(.horizontal, -8))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }

    /// A session's row opens its panel, whatever its state; anything else opens where it happens.
    private func tapped() {
        if opensPanel {
            withAnimation(IslandMotion.swipe) { service.togglePanel(activity.id) }
            return
        }
        // A notice does what its Open button does; a running picture job opens Try-on.
        if activity.appID == IslandService.noticesID, service.tapNotice(activity.key, store: store) { return }
        if activity.appID == GenerationStatus.sourceID {
            if let app = service.app(.tryOn, in: store) { service.openApp(app.id, store: store) }
            return
        }
        // An integration's row opens where it happens (the browser tab, Spotify, the task) and the island closes.
        if IntegrationRegistry.shared.integration(source: activity.appID) != nil {
            IntegrationRunner.shared.perform("open", source: activity.appID, key: activity.key)
            service.close(store: store)
            return
        }
        withAnimation(IslandMotion.swipe) { service.launch(activity.appID, store: store) }
    }

    @ViewBuilder private func leading(_ content: IslandContent, tint: Color) -> some View {
        let size: CGFloat = prominent && !content.alarm ? 40 : 32
        Group {
            if let image = content.image {
                IslandArtwork(source: image, size: size, radius: 8)
            } else {
                Image(systemName: content.displayIcon ?? (app?.icon.isEmpty == false ? app!.icon : "app.dashed"))
                    .font(.system(size: prominent && !content.alarm ? 18 : 13, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.11)))
            }
        }
        .overlay(alignment: .topTrailing) {
            if activity.waits && !content.alarm {
                Circle().fill(tint).frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color.black, lineWidth: 1.5)).offset(x: 3, y: -3)
            }
        }
        .overlay(alignment: .bottomTrailing) { stateBadge(content).offset(x: 4, y: 4) }
        .overlay(alignment: .bottomTrailing) {
            // Where it runs (the browser), small, on the corner of the app's icon.
            if let badge = content.badge {
                IslandArtwork(source: badge, size: 14, radius: 4)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.black, lineWidth: 1.5))
                    .offset(x: 4, y: 4)
            }
        }
    }

    /// Working, done, waiting or idle, drawn on an agent's app icon, which has no state of its own.
    @ViewBuilder private func stateBadge(_ content: IslandContent) -> some View {
        let state: (symbol: String, color: Color)? = {
            guard content.image != nil else { return nil }
            let key = activity.key
            if key.hasPrefix("work-") || key.hasPrefix("chat-") { return ("ellipsis", Color(red: 0.95, green: 0.62, blue: 0.2)) }
            if key.hasPrefix("done-") { return ("checkmark", Color(red: 0.3, green: 0.8, blue: 0.5)) }
            if key.hasPrefix("wait-") || key.hasPrefix("ask-") { return ("hand.raised.fill", Color(red: 0.95, green: 0.8, blue: 0.25)) }
            if key.hasPrefix("idle-") { return ("moon.zzz.fill", Color.gray) }
            return nil
        }()
        if let state {
            Image(systemName: state.symbol).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.black)
                .frame(width: 15, height: 15)
                .background(Circle().fill(state.color))
                .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
        }
    }
}

struct IslandCompactFace: View {
    let activity: IslandService.Activity
    let app: MiniAppDefinition?
    let notch: CGSize
    let ears: (left: CGFloat, right: CGFloat)
    /// The name between the ears of a floating pill, where a notch would have its camera.
    var title: (text: String, width: CGFloat)?
    var floating = false
    var strip: CGFloat = 32
    var frozen = false
    /// Given while a screen recording runs: its Stop ends the right ear.
    var stop: (() -> Void)? = nil

    @ObservedObject private var artwork = IslandArtworkStore.shared

    var body: some View {
        let content = activity.content
        let tint = Color(islandHex: content.displayTint) ?? IslandLamp.cream
        HStack(spacing: 0) {
            Group {
                if let image = content.image {
                    IslandArtwork(source: image, size: IslandService.compactArtworkSize(content, strip: strip),
                                  radius: floating ? IslandService.compactArtworkSize(content, strip: strip) / 2 : 6)
                } else {
                    Image(systemName: content.displayIcon ?? (app?.icon.isEmpty == false ? app!.icon : "app.dashed"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 15)
                }
            }
            .padding(.leading, IslandGeometry.earPadding)
            .frame(width: ears.left, alignment: .leading)
            if floating {
                Group {
                    if let title {
                        Text(title.text).font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(IslandLamp.cream.opacity(0.88)).lineLimit(1)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: title?.width ?? 14)
            } else {
                Color.clear.frame(width: notch.width)
            }
            HStack(spacing: IslandGeometry.chipSpacing) {
                if content.style == .media {
                    IslandEqualizer(playing: content.playing ?? true, tint: artwork.tint(for: content), frozen: frozen)
                } else if IslandService.valueWidth(content) > 0 {
                    HStack(spacing: IslandGeometry.chipSpacing) {
                        if content.hasProgress {
                            IslandLiveProgress(content: content, frozen: frozen) { progress in
                                IslandRing(progress: progress, tint: tint)
                            }
                            .frame(width: min(14, strip - 7), height: min(14, strip - 7))
                        }
                        if frozen {
                            if let text = content.trailingText(at: Date()) { timeLabel(text) }
                        } else {
                            IslandLiveText(content: content) { timeLabel($0) }
                        }
                    }
                }
                if let stop { IslandRecordingStop(strip: strip, stop: stop) }
            }
            .padding(.trailing, IslandGeometry.earPadding)
            .frame(width: ears.right, alignment: .trailing)
        }
        .frame(height: strip)
        // With a Stop the face keeps its parts apart, so the button can be reached by itself.
        .accessibilityElement(children: stop == nil ? .combine : .contain)
        .accessibilityLabel(content.title.isEmpty ? app?.name ?? "Activity" : content.title)
    }

    private func timeLabel(_ value: String) -> some View {
        Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(IslandLamp.cream).lineLimit(1).fixedSize()
    }
}

/// The Stop of a running screen recording in the closed island. It takes its own click: the island does not open.
struct IslandRecordingStop: View {
    var strip: CGFloat = 32
    let stop: () -> Void
    @State private var hovering = false

    private static let red = Color(red: 0.98, green: 0.30, blue: 0.38)

    var body: some View {
        let side = min(16, strip - 5)
        Button(action: stop) {
            Image(systemName: "stop.fill")
                .font(.system(size: side * 0.45, weight: .black))
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(Circle().fill(Self.red.opacity(hovering ? 1 : 0.85)))
                .scaleEffect(hovering ? 1.1 : 1)
                // The whole height of the row takes the press, not only the circle.
                .frame(width: IslandGeometry.recordingStop, height: strip)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help("Stop recording")
        .accessibilityLabel("Stop recording")
    }
}

struct IslandBanner: View {
    let activity: IslandService.Activity
    let app: MiniAppDefinition?
    var frozen = false
    /// Answers a question from the banner itself.
    var answer: ((IslandContent.Action) -> Void)? = nil
    /// A banner over the open island says that a click shows the session's panel.
    var disclosure = false
    /// A finished or waiting session's banner: opens the session in its app / closes the banner for good.
    var onOpen: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @ObservedObject private var artwork = IslandArtworkStore.shared

    var body: some View {
        let content = activity.content
        let tint = Color(islandHex: content.displayTint) ?? artwork.tint(for: content)
        HStack(spacing: 11) {
            if let image = content.image {
                IslandArtwork(source: image, size: 36, radius: 8)
            } else {
                Image(systemName: content.displayIcon ?? (app?.icon.isEmpty == false ? app!.icon : "app.dashed"))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.11)))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(content.title.isEmpty ? app?.name ?? "" : content.title)
                    .font(IslandLamp.title(15)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                if let subtitle = content.subtitle ?? app?.name {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.61)).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if let answer, activity.waits, !content.actions.isEmpty, !content.alarm {
                ForEach(Array(content.actions.prefix(2).enumerated()), id: \.element.id) { index, action in
                    IslandAlarmButton(icon: action.icon, title: action.title, primary: index == 0,
                                      tint: IslandAlarmButton.tint(for: action, row: tint)) { answer(action) }
                }
            } else if content.style == .media {
                IslandEqualizer(playing: content.playing ?? true, tint: tint, frozen: frozen)
            } else if frozen {
                if let text = content.trailingText(at: Date()) { valueLabel(text, tint: tint) }
            } else {
                IslandLiveText(content: content) { valueLabel($0, tint: tint) }
            }
            if disclosure {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(IslandLamp.cream.opacity(0.55))
            }
            if let onOpen { roundButton("arrow.up.right", help: "Open in Claude", action: onOpen) }
            if let onClose { roundButton("xmark", help: "Close", action: onClose) }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 7)
        .frame(height: IslandGeometry.bannerHeight)
    }

    private func roundButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
                .foregroundStyle(IslandLamp.cream.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(Circle().fill(IslandLamp.warm.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(help)
        .accessibilityLabel(help)
    }

    private func valueLabel(_ text: String, tint: Color) -> some View {
        Text(text).font(.system(size: 12, weight: .bold).monospacedDigit())
            .foregroundStyle(activity.waits ? tint : IslandLamp.cream.opacity(0.86))
            .lineLimit(1).fixedSize()
    }
}

/// The preview's line under the closed island's row: the process's symbol and "title · subtitle", sliding when it is
/// longer than the island, like Alcove's now-playing line.
struct IslandPreviewLine: View {
    let activity: IslandService.Activity
    let app: MiniAppDefinition?

    var body: some View {
        let content = activity.content
        let title = content.title.isEmpty ? app?.name ?? "" : content.title
        let text = [title, content.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        HStack(spacing: 7) {
            Image(systemName: content.style == .media ? "music.note" : (content.displayIcon ?? (app?.icon.isEmpty == false ? app!.icon : "app.dashed")))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.6))
            IslandMarquee(text: text)
        }
        .padding(.horizontal, 16)
        .frame(height: IslandGeometry.previewLine - 4, alignment: .center)
    }
}

/// What the card flying into the island turns into on the way (`IslandFlight`): the status it lands as, drawn once
/// into an image, laid out like `IslandBanner` or the closed island's row. `top` is the card's part above the island
/// (past the screen's top edge), plain black.
@MainActor
struct IslandFlightFace: View {
    let activity: IslandService.Activity
    let banner: Bool
    let size: CGSize
    let geometry: IslandGeometry
    let top: CGFloat

    var body: some View {
        let service = IslandService.shared
        let app = AppStore.shared.miniApp(with: activity.appID)
        VStack(spacing: 0) {
            Color.black.frame(height: top)
            if banner {
                Color.black.frame(height: geometry.stripHeight)
                IslandBanner(activity: activity, app: app, frozen: true)
            } else {
                IslandCompactFace(activity: activity, app: app, notch: geometry.notch,
                                  ears: service.ears(showing: activity.content, in: .shared),
                                  title: service.compactTitle(for: activity.content, in: .shared), floating: geometry.floating,
                                  strip: geometry.stripHeight, frozen: true,
                                  stop: service.recordingActivity(in: .shared) == nil ? nil : {})
            }
        }
        .frame(width: size.width, height: top + size.height, alignment: .top)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }
}
