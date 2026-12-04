import SwiftUI

/// The black island. Under a camera notch it grows out of it; without one it floats in the menu bar as a rounded pill.
/// Closed with an activity it shows its mark and value; open it is a header and the page below.
struct IslandView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    @ObservedObject private var recorder = ScreenRecorder.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var geometry: IslandGeometry { service.geometry }
    private var phase: IslandService.Phase { service.phase(in: store) }
    private var size: CGSize { service.size(in: store) }
    private var page: IslandService.Page { service.displayedPage(in: store) }
    /// The closed notch island's ears may differ in width, which moves its centre off the notch's.
    private var shift: CGFloat { service.centerShift(in: store) }
    private var radius: CGFloat { service.radius(for: phase) }
    /// The shoulders into the menu bar widen as the island grows, so the top morphs with the body.
    private var shoulder: CGFloat {
        if phase == .helipad { return 6 + (IslandGeometry.flare - 6) * padReach }
        return phase == .open || phase == .banner ? IslandGeometry.flare : phase == .preview ? 9
            : phase == .idle ? (service.idleHover ? 5 : 0) : 6
    }
    /// How far the landing pad is out (0 to 1), for its glow and shoulders.
    private var padReach: CGFloat {
        guard phase == .helipad, let pad = service.helipad else { return 0 }
        return pad.stage == .approaching ? pad.proximity : 1
    }
    /// Out of the way while a hidden menu bar item is being clicked.
    private var hidden: Bool { service.isRevealing && !geometry.hasNotch }
    private var lifted: Bool { phase == .open || phase == .banner || padReach > 0.5 || (geometry.floating && phase == .preview) }
    /// The first row's height: the header when open; the whole pill while the idle one has grown to say hello.
    private var headerHeight: CGFloat {
        if phase == .open { return geometry.headerHeight }
        return phase == .idle && geometry.floating ? size.height : geometry.stripHeight
    }
    private var contentHeight: CGFloat { max(0, size.height - headerHeight) }
    /// The animation for a change is the one for where it is going: open and the announcement spring out with a bounce,
    /// settling into the closed island is gentle, going away is fast.
    private var motion: Animation? {
        if service.resizing { return service.justSnapped ? IslandMotion.snap : nil }
        return switch phase {
        case .open, .banner: IslandMotion.open
        // Follows the pointer: soft enough to feel like it reaches for the file, quick enough not to lag behind.
        case .helipad: IslandMotion.helipad
        case .preview: IslandMotion.preview
        case .compact, .hud: IslandMotion.state
        case .idle: service.idleHover ? IslandMotion.idleHover : IslandMotion.close
        }
    }

    private var outline: IslandShape {
        IslandShape(radius: radius, flare: IslandGeometry.flare, shoulder: shoulder,
                    minimum: geometry.hasNotch ? geometry.notch : .zero, floating: geometry.floating)
    }

    var body: some View {
        ZStack(alignment: .top) {
            IslandHoverGlow(light: reduceMotion ? .zero : service.hoverLight, shape: outline, still: reduceMotion)
                .frame(width: size.width + IslandGeometry.flare * 2, height: size.height)
                .offset(x: shift)
                .opacity(hidden || (phase != .idle && phase != .compact) ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if geometry.hasNotch {
                IslandIdleGlow(active: service.idleHover && phase == .idle)
                    .frame(width: size.width + 6, height: size.height)
                    .offset(x: shift)
            }
            islandBody
            VStack(spacing: 0) {
                topStrip
                    // Idle, the hero's row is the whole pill, so it stays in its middle while the pill changes.
                    .frame(width: size.width, height: phase == .idle ? size.height : min(size.height, headerHeight))
                ZStack(alignment: .top) {
                    VStack(spacing: 0) {
                        if let session = service.openSessionBanner {
                            IslandBanner(activity: session, app: nil, disclosure: true)
                            .contentShape(Rectangle())
                            .onTapGesture { openTask(session) }
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandLamp.warm.opacity(0.10)))
                            .padding(.horizontal, 14)
                            .transition(OrcMotion.arrive)
                        }
                        carousel
                    }
                    if service.showingSettings && phase == .open {
                        Group {
                            if service.settingsExpanded {
                                IslandMoreSettings(store: store, service: service)
                            } else {
                                IslandQuickSettings(store: store, service: service)
                            }
                        }
                        .frame(width: size.width, height: max(0, contentHeight - IslandGeometry.grabberRoom), alignment: .top)
                        .transition(OrcMotion.arrive)
                    }
                    if phase == .helipad, let pad = service.helipad {
                        IslandHelipadView(helipad: pad)
                            .frame(height: contentHeight)
                            .transition(.opacity)
                    } else if phase == .preview, let shown = service.compactActivity {
                        IslandPreviewLine(activity: shown, app: store.miniApp(with: shown.appID))
                            .transition(OrcMotion.arrive)
                            .contentShape(Rectangle())
                            .onTapGesture { openTask(shown) }
                    } else if phase == .banner, let shown = service.announcedActivity {
                        let session = shown.content.sessionDestination.flatMap { $0.mayOpenSession ? $0 : nil }
                        let asks = shown.waits && !shown.content.actions.isEmpty
                        IslandBanner(activity: shown, app: store.miniApp(with: shown.appID), answer: { action in
                            service.sendAction(action, to: shown.appID, key: shown.key, store: store)
                        }, onOpen: session != nil && !asks ? {
                            if let session { service.openSession(session, from: shown, store: store) }
                        } : nil, onClose: shown.content.sessionDestination != nil ? {
                            withAnimation(IslandMotion.close) { service.dismissBanner(shown) }
                        } : nil)
                            .id(shown.id)
                            .transition(OrcMotion.arrive)
                            .contentShape(Rectangle())
                            .onTapGesture { openTask(shown) }
                            // Swiping it away (up or sideways) closes a session's banner.
                            .gesture(DragGesture(minimumDistance: 14).onEnded { value in
                                guard shown.content.sessionDestination != nil,
                                      value.translation.height < -18 || abs(value.translation.width) > 50 else { return }
                                withAnimation(IslandMotion.close) { service.dismissBanner(shown) }
                            })
                    }
                }
                .frame(width: size.width, height: contentHeight, alignment: .top)
                .clipped()
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(IslandShape(radius: radius, floating: geometry.floating))
            // Any empty spot of the open island pulls it larger; a double click there pins it or lets it go, and on a
            // larger island brings back the normal size.
            // Buttons, rows and sliders keep their own clicks: these gestures come after theirs.
            .contentShape(IslandShape(radius: radius, floating: geometry.floating))
            .gesture(bodyDrag, including: phase == .open ? .all : .subviews)
            .gesture(TapGesture(count: 2).onEnded { service.doubleClick(store: store) },
                     including: phase == .open ? .all : .subviews)
            .opacity(hidden ? 0 : 1)
            .offset(x: shift)
            // Always here, so that its bar grows out with the island instead of appearing where the island will end.
            IslandResizeHandles(store: store, service: service, open: phase == .open)
                .frame(width: size.width, height: size.height)
                .offset(x: shift)
                .opacity(hidden ? 0 : 1)
        }
        .frame(width: geometry.windowFrame.width, height: geometry.windowFrame.height - geometry.topInset, alignment: .top)
        .padding(.top, geometry.topInset)
        .frame(width: geometry.windowFrame.width, height: geometry.windowFrame.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(motion, value: phase)
        .animation(motion, value: size)
        .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
    }

    private var bodyDrag: some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .global)
            .onChanged { value in
                // Where the button went down, in screen coordinates: the pointer has moved by the translation since.
                let now = NSEvent.mouseLocation
                IslandController.shared.startResize(.body, from: NSPoint(x: now.x - value.translation.width,
                                                                         y: now.y + value.translation.height), store: store)
            }
            .onEnded { _ in IslandController.shared.endResize() }
    }

    /// The black shape with its shadows. Open, the black warms into a faint ember toward the bottom edge.
    private var islandBody: some View {
        // A few points above the screen's edge under a notch, so a fractional pixel row at the very top never shows
        // what is behind it as a thin line.
        let overshoot: CGFloat = geometry.floating ? 0 : 3
        return outline
            .fill(Color.black)
            .frame(width: size.width + IslandGeometry.flare * 2, height: size.height + overshoot)
            .overlay {
                outline
                    .fill(LinearGradient(stops: [.init(color: .clear, location: 0.45),
                                                 .init(color: IslandLamp.ember.opacity(0.55), location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .opacity(phase == .open ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .overlay {
                // A floating island has an edge of its own: a hairline keeps it apart from dark windows behind it.
                if geometry.floating {
                    outline.stroke(Color.white.opacity(phase == .idle || phase == .compact ? 0.10 : 0.12), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: lifted ? 14 : 0, y: lifted ? 6 : 0)
            .shadow(color: IslandLamp.glow.opacity(phase == .open ? 0.09 : 0), radius: 26, y: 10)
            // A carried file warms the pad: a soft glow that grows as it comes closer, brightest when armed.
            .shadow(color: IslandMediaStyle.accent.opacity(padGlow), radius: 10 + 14 * padReach, y: 4)
            .overlay { if service.hasAlarm { IslandAlarmGlow(shape: outline) } }
            // The magnet holding the island at its normal size shows as a warm rim.
            .overlay {
                outline.stroke(ClaudeLook.soft, lineWidth: 2)
                    .shadow(color: ClaudeLook.tint.opacity(0.9), radius: 10)
                    .opacity(service.magnetHeld ? 1 : 0)
                    .animation(IslandMotion.snap, value: service.magnetHeld)
                    .allowsHitTesting(false)
            }
            .offset(x: shift, y: -overshoot)
            .opacity(hidden ? 0 : 1)
    }

    private var padGlow: Double {
        guard phase == .helipad, let pad = service.helipad else { return 0 }
        if pad.stage != .approaching { return 0.5 }
        return pad.armed ? 0.6 : 0.35 * pad.proximity
    }

    private func openIsland() {
        withAnimation(IslandMotion.open) { service.setOpen(true, store: store) }
    }

    /// A click on a task's announcement or preview opens its panel; on anything else it opens the island.
    private func openTask(_ activity: IslandService.Activity) {
        guard service.opensPanel(activity) else { return openIsland() }
        withAnimation(IslandMotion.open) { service.showPanel(for: activity, store: store) }
    }

    // MARK: Top row

    /// The row level with the camera: closed, the activity or the hero; open, the page's name and the controls.
    @ViewBuilder private var topStrip: some View {
        Group {
            if phase == .open {
                navigation.transition(.opacity)
            } else if phase == .idle {
                idleStrip
            } else if phase == .hud, let hud = service.hud {
                hudRow(hud)
            } else if phase == .compact || phase == .preview, let first = service.compactActivity {
                compactRow(first)
            } else if phase == .banner, recordingStop != nil {
                // An announcement leaves the row empty: a running recording keeps its Stop there.
                IslandRecordingStop(strip: geometry.stripHeight) { stopRecording() }
                    .padding(.trailing, IslandGeometry.earPadding)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Color.clear
            }
        }
        // Closed, a click opens. Open, the row's empty spots belong to the island's drag and double click.
        .modifier(IslandStripTaps(enabled: phase != .open, single: openIsland))
    }

    /// Nothing runs. Without a notch the island is the hero's home; it looks at the pointer, and grows to say hello
    /// when the pointer rests on it.
    @ViewBuilder private var idleStrip: some View {
        if geometry.floating {
            let hover = service.idleHover
            let mascot = store.settings.islandMascot ?? true
            HStack(spacing: 10) {
                if mascot {
                    IslandMascot(mood: hover ? .happy : .calm)
                        .frame(width: hover ? 44 : geometry.stripHeight * 1.5, height: hover ? 36 : geometry.stripHeight - 2)
                        // A little quicker than the pill, and without a bounce: the shrinking pill never cuts its feet.
                        .animation(.spring(response: 0.26, dampingFraction: 1), value: hover)
                } else if !hover {
                    Capsule().fill(IslandLamp.warm.opacity(0.35)).frame(width: 22, height: 3)
                }
                if hover {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("All quiet").font(IslandLamp.title(12)).foregroundStyle(IslandLamp.cream)
                        Text("Click to open").font(.system(size: 10)).foregroundStyle(IslandLamp.cream.opacity(0.5))
                    }
                    .fixedSize()
                    .transition(OrcMotion.arrive)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Open the notch")
        } else {
            Color.clear
        }
    }

    private var navigation: some View {
        let settings = service.showingSettings
        let id = settings ? nil : page.appID
        let app = id.flatMap { store.miniApp(with: $0) }
        let rows = !service.overviewActivities.isEmpty
        let title = settings ? (service.settingsExpanded ? "All settings" : "Settings") : app?.name ?? (page == .launcher ? "Apps" : "Activity")
        let running = service.swipePages(in: store)
        // The way to all apps and the running pages share one place in the header. The launcher with nothing running
        // has nowhere else to go.
        let switcher = !settings && (page != .launcher || !running.isEmpty)
        let canGoBack = settings || id != nil || (page == .launcher && rows)
        return HStack(spacing: 0) {
            HStack(spacing: 2) {
                if canGoBack {
                    IslandHeaderButton(title: "Back", icon: "chevron.left") {
                        if settings {
                            // From the expanded page the way back is the quick switches; from those, out of the settings.
                            withAnimation(IslandMotion.open) {
                                if service.settingsExpanded { service.settingsExpanded = false } else { service.showingSettings = false }
                            }
                        } else {
                            go(page == .launcher || (service.appBackPage == .overview && rows) ? .overview : .launcher)
                        }
                    }
                }
                // Under a notch the middle is the camera: the switcher takes the title's place on the left.
                if switcher && geometry.hasNotch {
                    IslandRunningStrip(pages: [.launcher] + running, current: page, service: service, store: store,
                                       most: min(IslandRunningStrip.most, geometry.switcherCapacity(width: size.width)),
                                       narrow: true)
                        .padding(.leading, canGoBack ? 7 : 0)
                } else {
                Text(title)
                    .font(IslandLamp.title(12.5))
                    .foregroundStyle(IslandLamp.cream.opacity(0.85))
                    .lineLimit(1)
                    .padding(.leading, canGoBack ? 7 : 6)
                    .accessibilityAddTraits(.isHeader)
                }
                if page == .overview, !settings, !service.waiting.isEmpty {
                    Circle()
                        .fill(Color(islandHex: service.waiting.first?.content.displayTint) ?? IslandLamp.cream)
                        .frame(width: 5, height: 5)
                        .padding(.leading, 4)
                        .accessibilityLabel("\(service.waiting.count) need attention")
                }
            }
            .padding(.leading, 14)
            .frame(maxWidth: .infinity, alignment: .leading)

            if geometry.hasNotch {
                Color.clear.frame(width: geometry.notch.width).allowsHitTesting(false)
            } else if switcher {
                IslandRunningStrip(pages: [.launcher] + running, current: page, service: service, store: store)
                    .layoutPriority(1)
            }

            HStack(spacing: 3) {
                // One click each: the crosshair at once, or the choice of what to record.
                if !settings {
                    IslandHeaderButton(title: "Screenshot", icon: "camera.viewfinder") {
                        service.quickScreenshot(store: store)
                    }
                    IslandHeaderButton(title: recorder.recording ? "Stop recording" : "Record",
                                       icon: recorder.recording ? "stop.fill" : "record.circle",
                                       kind: recorder.recording ? .close : .plain) {
                        service.quickRecord(store: store)
                    }
                }
                // The settings hold the island by themselves, so they show no pin.
                if !settings {
                    IslandHeaderButton(title: service.pinned ? "Unpin" : "Pin open",
                                       icon: "pin.fill", selected: service.pinned, lean: 45) {
                        withAnimation(IslandMotion.swipe) { service.setPinned(!service.pinned, store: store) }
                    }
                }
                IslandHeaderButton(title: settings ? "Close settings" : "Settings",
                                   icon: settings ? "xmark" : "slider.horizontal.3",
                                   size: settings ? IslandHeaderButton.closeSize : IslandHeaderButton.size) {
                    withAnimation(IslandMotion.swipe) { service.showingSettings.toggle() }
                }
                // Closing the app is always the outermost control, a little apart and a little larger.
                if let id {
                    IslandHeaderButton(title: "Close \(app?.name ?? "the app")", icon: "xmark", kind: .close,
                                       size: IslandHeaderButton.closeSize) {
                        withAnimation(IslandMotion.swipe) { service.closeApp(id, store: store) }
                    }
                    .padding(.leading, 4)
                }
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func go(_ page: IslandService.Page) {
        withAnimation(IslandMotion.swipe) { service.select(page, store: store) }
    }

    /// Closed: one activity, its mark on the left and its value on the right.
    private func compactRow(_ shown: IslandService.Activity) -> some View {
        // The preview keeps the row, with both ears as wide as the wider one (the island stays centred on the notch).
        var ears = service.compactEars(in: store)
        if phase == .preview, geometry.hasNotch { let ear = service.previewEar(in: store); ears = (ear, ear) }
        return IslandCompactFace(activity: shown, app: store.miniApp(with: shown.appID), notch: geometry.notch, ears: ears,
                                 title: service.compactTitle(for: shown.content, in: store), floating: geometry.floating,
                                 strip: geometry.stripHeight, stop: recordingStop)
            .id(shown.id)
            .transition(IslandMotion.ears)
    }

    /// The closed island's Stop, while a screen recording runs.
    private var recordingStop: (() -> Void)? {
        service.recordingActivity(in: store) == nil ? nil : { stopRecording() }
    }

    private func stopRecording() {
        service.stopRecording(store: store)
        // The press made the island's panel take the keyboard; the island stays closed, so it goes straight back.
        IslandController.shared.returnFocusIfClosed()
    }

    /// A system change in the notch row itself, like the macOS overlay moved into the notch: symbol and name on the
    /// left, a slim level bar (or the value) on the right.
    private func hudRow(_ hud: IslandHUD) -> some View {
        let ear = service.hudEar
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: hud.icon).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(IslandLamp.cream)
                    .frame(width: 18).compatSymbolReplace()
                Text(hud.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(IslandLamp.cream).lineLimit(1).fixedSize()
            }
            .padding(.leading, IslandGeometry.earPadding)
            .frame(width: ear, alignment: .leading)
            Color.clear.frame(width: geometry.floating ? 14 : geometry.notch.width)
            Group {
                if let level = hud.level {
                    ZStack(alignment: .leading) {
                        Capsule().fill(IslandLamp.warm.opacity(0.2))
                        Capsule().fill(IslandLamp.cream).frame(width: max(5, IslandGeometry.hudBar * level))
                    }
                    .frame(width: IslandGeometry.hudBar, height: 5)
                    .animation(OrcMotion.snappy, value: level)
                } else {
                    Text(hud.text).font(.system(size: 12, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.8)).lineLimit(1).fixedSize()
                }
            }
            .padding(.trailing, IslandGeometry.earPadding)
            .frame(width: ear, alignment: .trailing)
        }
        .id(hud.kind)
        .transition(IslandMotion.ears)
    }

    // MARK: Pages

    /// Every island app's content sits in one row; a swipe slides the row so the shown page leaves one way while the
    /// next comes in from the other. The launcher comes down from above. Web pages stay loaded while the island is on,
    /// so they can keep the closed island up to date.
    private var carousel: some View {
        let apps = service.islandApps(in: store)
        let order = service.swipePages(in: store)
        let shownIndex = order.firstIndex(of: page) ?? 0
        let width = service.openWidth(in: store)
        let open = phase == .open
        let onLauncher = page == .launcher
        let height = max(0, contentHeight - (service.openSessionBanner == nil ? 0 : IslandGeometry.bannerHeight)
                         - (open ? IslandGeometry.grabberRoom : 0))
        // One slot per island app for as long as the app is in the island, whether it runs something or not: an island
        // page must not reload when its app starts or stops (a reload ends its status, which would hide it again).
        let slots: [IslandService.Page] = [.overview] + apps.map { .app($0.id) } + [.launcher]
        return ZStack(alignment: .top) {
            ForEach(slots, id: \.self) { item in
                let isLauncher = item == .launcher
                let index = order.firstIndex(of: item)
                let visible = open && !service.showingSettings && (isLauncher ? onLauncher : (!onLauncher && item == page))
                // A page that is not running waits well out of sight: a hidden web view left in the middle would take
                // the pointer from the page on screen.
                let offset: CGFloat = index.map { CGFloat(max(-1, min(1, $0 - shownIndex))) } ?? (item == page ? 0 : 2)
                // A web page is an AppKit view: SwiftUI cannot blur it, and draws a warning box instead.
                let web = item.appID.flatMap { store.miniApp(with: $0) }.map { $0.nativeApp == nil } ?? false
                slot(for: item, visible: visible, width: width, height: height)
                    .frame(width: width, alignment: .top)
                    .offset(x: isLauncher || onLauncher ? 0 : offset * width + service.dragOffset,
                            y: isLauncher ? (visible ? 0 : -18) : (onLauncher ? 14 : (open ? 0 : -IslandMotion.appearOffset)))
                    .scaleEffect(open ? 1 : 0.9, anchor: .top)
                    .blur(radius: web || !open || isLauncher ? 0 : min(abs(service.dragOffset) / 10, 4))
                    .opacity(visible ? 1 : 0)
                    .animation(open ? IslandMotion.contentIn : IslandMotion.contentOut, value: open)
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)
                    .zIndex(visible ? 1 : 0)
            }
        }
        .frame(width: width, alignment: .top)
        .animation(service.resizing ? nil : IslandMotion.swipe, value: shownIndex)
        .animation(service.resizing ? nil : IslandMotion.swipe, value: onLauncher)
        .frame(width: size.width, height: height, alignment: .top)
        .clipped()
    }

    @ViewBuilder private func slot(for item: IslandService.Page, visible: Bool, width: CGFloat, height: CGFloat) -> some View {
        switch item {
        case .overview:
            IslandOverview(service: service, store: store, shown: visible)
                .frame(height: visible ? height : nil, alignment: .top)
        case .launcher:
            IslandLauncher(service: service, store: store)
        case .app(let id):
            if let app = store.miniApp(with: id) {
                appSlot(for: app, visible: visible, width: width, height: height)
            }
        }
    }

    @ViewBuilder private func appSlot(for app: MiniAppDefinition, visible: Bool, width: CGFloat, height: CGFloat) -> some View {
        if let native = app.nativeApp {
            // Drawn only while it is the page: a hidden native page has nothing to keep alive.
            if visible {
                Group {
                    switch native {
                    case .claude: IslandClaudeApp(service: service, store: store)
                    case .media: IslandMediaApp(service: service, store: store)
                    case .files: IslandFilesShelf(app: app, service: service, store: store, visible: visible)
                    case .tasks: IslandTasksApp(service: service, store: store)
                    case .calendar: IslandCalendarApp(service: service, store: store)
                    case .clipboard: IslandClipboardApp(service: service, store: store)
                    case .recorder: IslandRecorderApp(service: service, store: store)
                    case .screenshot: IslandScreenshotApp(service: service, store: store)
                    case .mirror: IslandMirrorApp(service: service, store: store)
                    case .tryOn: IslandTryOnApp(service: service, store: store)
                    case .artifacts: IslandArtifactsApp(service: service, store: store)
                    }
                }
                .frame(width: width, height: height, alignment: .top)
            }
        } else if app.runtimeWebManifest?.entry(for: .island) != nil {
            RuntimeWebAppHostView(store: store, miniApp: app, isActive: visible, surface: .island)
                .frame(width: width - IslandGeometry.webPageInset * 2, height: service.webPageHeight(for: app.id, in: store))
                .padding(.horizontal, IslandGeometry.webPageInset)
                .padding(.vertical, IslandGeometry.webPageVerticalInset)
        } else if service.usesMainPage(app) {
            // No window exists for the main page, so it is the app's page in the island.
            RuntimeWebAppHostView(store: store, miniApp: app, isActive: visible, surface: .main)
                .frame(width: width, height: visible ? height : 440)
        } else {
            NativeIslandCard(app: app, content: service.activity(for: app.id)?.content, service: service, store: store)
        }
    }
}

/// A click on the closed notch row opens the island at once.
struct IslandStripTaps: ViewModifier {
    let enabled: Bool
    let single: () -> Void

    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).gesture(TapGesture().onEnded(single), including: enabled ? .all : .subviews)
    }
}

/// The header's switcher: all apps first, then the processes and the apps that run now, the one on screen lit. A click
/// goes to a page; a sideways swipe moves between the running ones.
struct IslandRunningStrip: View {
    let pages: [IslandService.Page]
    let current: IslandService.Page
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    /// Fewer than usual beside a camera notch; the rest are a swipe away.
    var most = IslandRunningStrip.most
    var narrow = false
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.shown(pages, current: current, most: most), id: \.self) { page in
                item(page)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6))
        .fixedSize()
        .animation(OrcMotion.snappy, value: pages)
        .accessibilityLabel("Running apps")
    }

    static let most = 7

    /// At most `most` of the pages: the way to all apps first, then a run of the others that holds the one on screen.
    static func shown(_ pages: [IslandService.Page], current: IslandService.Page,
                      most: Int = IslandRunningStrip.most) -> [IslandService.Page] {
        guard pages.count > most, let first = pages.first else { return pages }
        let rest = Array(pages.dropFirst())
        let room = most - 1
        let index = rest.firstIndex(of: current) ?? 0
        let start = min(max(0, index - room + 1), rest.count - room)
        return [first] + rest[start..<start + room]
    }

    private func item(_ page: IslandService.Page) -> some View {
        let app = page.appID.flatMap { store.miniApp(with: $0) }
        let glyph = app.map { IslandAppGlyph(app: $0) }
        let launcher = page == .launcher
        let tint = glyph?.colors.first ?? (launcher ? IslandLamp.cream : IslandLamp.glow)
        let selected = page == current
        let name = launcher ? "Browse apps" : app?.name ?? "Activity"
        return Button {
            withAnimation(IslandMotion.swipe) { service.select(page, store: store) }
        } label: {
            Group {
                if let app, let glyph {
                    IslandAnimatedIcon(glyph: glyph, symbol: app.icon.isEmpty ? "app.dashed" : app.icon, animating: false,
                                       since: Date(), colored: true, symbolSize: 12)
                        .frame(width: 15, height: 15)
                } else {
                    Image(systemName: launcher ? "square.grid.2x2.fill" : "waveform.path.ecg")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(launcher ? IslandLamp.cream : IslandLamp.glow)
                }
            }
            .opacity(selected ? 1 : 0.7)
            .frame(width: narrow || pages.count > 5 ? 24 : 30, height: 22)
            .background {
                if selected {
                    Capsule().fill(tint.opacity(launcher ? 0.13 : 0.2))
                        .matchedGeometryEffect(id: "page", in: selection)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
