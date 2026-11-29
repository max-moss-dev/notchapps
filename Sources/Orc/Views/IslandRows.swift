import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
            ScrollView(.vertical, showsIndicators: false) { activityList(rows) }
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
            if activity.content.alarm { alarmBody } else { rowBody }
        }
        .padding(.horizontal, 2)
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
            }
            HStack(spacing: 6) {
                ForEach(Array(content.actions.enumerated()), id: \.element.id) { index, action in
                    IslandAlarmButton(icon: action.icon, title: action.title, primary: index == 0, tint: tint) {
                        service.sendAction(action, to: activity.appID, key: activity.key, store: store)
                    }
                }
                Spacer(minLength: 0)
                IslandRowButton(icon: "xmark", title: "Dismiss", small: true) {
                    withAnimation(OrcMotion.snappy) { service.dismiss(activity) }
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
                    if activity.waits {
                        IslandRowButton(icon: "xmark", title: "Dismiss", small: true) {
                            withAnimation(OrcMotion.snappy) { service.dismiss(activity) }
                        }
                    }
                }
            }
            .frame(height: prominent ? IslandGeometry.leadRow : IslandGeometry.overviewRow)
            .contentShape(Rectangle())
            .onTapGesture { tapped(content) }
            if service.expandedID == activity.id, content.fullText != nil {
                IslandInlineReply(content: content, extra: IslandGeometry.replyExtra(options: !content.replyOptions.isEmpty)) {
                    withAnimation(IslandMotion.swipe) { service.expandedID = nil }
                }
                .transition(.opacity)
            }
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
        // A soft highlight under the pointer says the row can be clicked (it opens the app's page).
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.07 : 0)).padding(.horizontal, -8))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }

    /// A finished turn opens its reply; a session goes where it runs; anything else opens where it happens.
    private func tapped(_ content: IslandContent) {
        if content.fullText != nil {
            withAnimation(IslandMotion.swipe) { service.expandedID = service.expandedID == activity.id ? nil : activity.id }
            return
        }
        if let destination = content.sessionDestination, destination.mayOpenSession {
            service.openAgentSession(destination, store: store)
            return
        }
        // An agent's row with no session to reach is not an app: show the Claude app's sessions rather than nothing.
        if IslandIngress.shared.agentSourceIDs.contains(activity.appID) {
            if let claude = service.app(.claude, in: store) {
                withAnimation(IslandMotion.swipe) { service.launch(claude.id, store: store) }
            }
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
    var openSession: (() -> Void)? = nil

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
                    IslandAlarmButton(icon: action.icon, title: action.title, primary: index == 0, tint: tint) { answer(action) }
                }
            } else if content.style == .media {
                IslandEqualizer(playing: content.playing ?? true, tint: tint, frozen: frozen)
            } else if frozen {
                if let text = content.trailingText(at: Date()) { valueLabel(text, tint: tint) }
            } else {
                IslandLiveText(content: content) { valueLabel($0, tint: tint) }
            }
            if let openSession {
                IslandRowButton(icon: "arrow.up.right.square", title: "Open Session", perform: openSession)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 7)
        .frame(height: IslandGeometry.bannerHeight)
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


/// The open row of a finished agent turn: its whole reply, the answers it offered as buttons, and a field to answer
/// (text, pasted or dropped images).
struct IslandInlineReply: View {
    let content: IslandContent
    let extra: CGFloat
    let sent: () -> Void
    @State private var draft = ""
    @State private var images: [URL] = []
    @State private var failed = false
    @State private var note: String?

    private var destination: AgentSessionDestination? { content.sessionDestination }
    private var canReply: Bool { destination?.resumeCommand != nil }
    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(Self.markdown(content.fullText ?? ""))
                    .font(.system(size: 12.5))
                    .foregroundStyle(IslandLamp.cream.opacity(0.9))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            if canReply {
                if !content.replyOptions.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(content.replyOptions.enumerated()), id: \.offset) { index, option in
                            Button { send(option, withImages: false) } label: {
                                Text(option).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    .padding(.horizontal, 12).frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(index == 0 ? IslandLamp.cream : IslandLamp.warm.opacity(0.14)))
                                    .foregroundStyle(index == 0 ? IslandLamp.ink : IslandLamp.cream)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if !images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(images, id: \.self) { url in
                                ZStack(alignment: .topTrailing) {
                                    if let image = NSImage(contentsOf: url) {
                                        Image(nsImage: image).resizable().scaledToFill().frame(width: 40, height: 40)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    Button { images.removeAll { $0 == url } } label: {
                                        Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(IslandLamp.cream, .black.opacity(0.7))
                                    }
                                    .buttonStyle(.plain).offset(x: 5, y: -5)
                                }
                                .padding(.top, 5).padding(.trailing, 5)
                            }
                        }
                    }
                    .frame(height: 50)
                }
                HStack(spacing: 8) {
                    ZStack(alignment: .leading) {
                        if draft.isEmpty {
                            Text("Reply or paste an image…").font(.system(size: 12.5)).foregroundStyle(IslandLamp.cream.opacity(0.4)).allowsHitTesting(false)
                        }
                        IslandReplyField(text: $draft, onSubmit: { send(draft, withImages: true) }, onPasteImage: pasteImage)
                    }
                    .frame(height: 22)
                    Button { send(draft, withImages: true) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(canSend ? IslandLamp.cream : IslandLamp.warm.opacity(0.25))
                    .disabled(!canSend)
                }
                .padding(.leading, 12).padding(.trailing, 5).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IslandLamp.warm.opacity(0.10)))
                .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in attach(providers); return true }
                if let note {
                    Text(note).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.6))
                }
                if failed {
                    Text("Could not find the agent command.").font(.system(size: 11)).foregroundStyle(.red.opacity(0.9))
                }
            }
        }
        .padding(.leading, 42)
        .padding(.trailing, 2)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .frame(height: extra, alignment: .top)
    }

    /// An image on the clipboard (and no text) is attached; false leaves the paste to the text field.
    private func pasteImage() -> Bool {
        let board = NSPasteboard.general
        var added = false
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls where UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                images.append(url); added = true
            }
        }
        if !added, board.string(forType: .string) == nil, let image = (board.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first,
           let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let url = Self.folder().appendingPathComponent("\(UUID().uuidString).png")
            if (try? png.write(to: url)) != nil { images.append(url); added = true }
        }
        return added
    }

    /// Bold, italics, code and links rendered; line breaks and list dashes kept as written.
    private static func markdown(_ text: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        guard var result = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        for run in result.runs where run.inlinePresentationIntent?.contains(.code) == true {
            result[run.range].font = .system(size: 11.5, design: .monospaced)
            result[run.range].backgroundColor = IslandLamp.warm.opacity(0.12)
        }
        return result
    }

    /// A copy in the island's own folder, so the agent can read it wherever the original sat.
    private static func copy(of url: URL) -> URL {
        let target = folder().appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        return (try? FileManager.default.copyItem(at: url, to: target)) != nil ? target : url
    }

    private static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("orc-island-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Pasted or dropped images (data or files) become files the agent can read.
    private func attach(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                    let url = Self.folder().appendingPathComponent("\(UUID().uuidString).png")
                    guard (try? png.write(to: url)) != nil else { return }
                    DispatchQueue.main.async { images.append(url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil),
                          UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return }
                    DispatchQueue.main.async { images.append(url) }
                }
            }
        }
    }

    @MainActor private func send(_ text: String, withImages: Bool) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attached = withImages ? images : []
        guard !typed.isEmpty || !attached.isEmpty, let destination else { return }
        var message = typed.isEmpty ? "See the attached image." : typed
        if !attached.isEmpty { message += "\n\n" + attached.map { "Image: \($0.path)" }.joined(separator: "\n") }
        switch destination.send(message) {
        case .started: sent()
        case .handedToApp:
            note = "Copied. Paste it into the session (⌘V)."
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { sent() }
        case .failed: failed = true
        }
    }
}


/// A one-line text field that sends on Return and lets the owner take an image off the clipboard when pasting.
private struct IslandReplyField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onPasteImage: () -> Bool

    final class Field: NSTextView {
        var onSubmit: () -> Void = {}
        var onPasteImage: () -> Bool = { false }

        override func paste(_ sender: Any?) {
            if onPasteImage() { return }
            pasteAsPlainText(sender)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "v" {
                paste(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76, !event.modifierFlags.contains(.shift) { onSubmit() } else { super.keyDown(with: event) }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IslandReplyField
        init(_ parent: IslandReplyField) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = Field(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 12.5)
        view.textColor = NSColor(IslandLamp.cream)
        view.insertionPointColor = NSColor(IslandLamp.glow)
        view.textContainerInset = NSSize(width: 0, height: 3)
        // One line that scrolls sideways; the view must have a real size or it cannot be clicked.
        view.minSize = NSSize(width: 0, height: 22)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 22)
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 22)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? Field else { return }
        view.onSubmit = onSubmit
        view.onPasteImage = onPasteImage
        if view.string != text { view.string = text }
    }
}
