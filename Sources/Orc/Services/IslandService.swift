import AppKit
import AVKit
import Combine
import SwiftUI
import WebKit

/// The pages of every app that are running now, per zone, so the host can send them surface events
/// (an island action was clicked, the island opened, another zone of the same app posted a message).
@MainActor
enum SurfacePages {
    private struct Entry { weak var webView: WKWebView?; let appID: UUID; let zone: SurfaceZone }
    private static var entries: [Entry] = []

    static func register(_ webView: WKWebView, appID: UUID, zone: SurfaceZone) {
        entries.removeAll { $0.webView == nil || $0.webView === webView }
        entries.append(Entry(webView: webView, appID: appID, zone: zone))
    }

    /// The app's loaded pages besides the main one, by zone (the island page, for one).
    static func pages(appID: UUID) -> [(zone: SurfaceZone, webView: WKWebView)] {
        entries.compactMap { entry in
            guard entry.appID == appID, entry.zone != .main, let webView = entry.webView else { return nil }
            return (entry.zone, webView)
        }
    }

    /// The app's backend restarted on `port`: its pages served by the backend from another port load the same page from
    /// the new one, so they reach the running backend again.
    static func backendMoved(appID: UUID, port: Int) {
        for entry in entries where entry.appID == appID {
            guard let webView = entry.webView, let url = webView.url, url.scheme == "http", url.host == "127.0.0.1",
                  let old = url.port, old != port,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { continue }
            components.port = port
            guard let moved = components.url else { continue }
            AppLog.info("Backend moved from port \(old) to \(port); reloading the \(entry.zone.rawValue) page", source: "web",
                        app: AppStore.shared.miniApp(with: appID)?.logKey)
            webView.load(URLRequest(url: moved))
        }
    }

    /// When the app's last page closes (its tab was closed and it has no island page), its island status goes too:
    /// nothing is left to keep it current.
    static func unregister(_ webView: WKWebView) {
        let appID = entries.first { $0.webView === webView }?.appID
        entries.removeAll { $0.webView == nil || $0.webView === webView }
        if let appID, !entries.contains(where: { $0.appID == appID }) { IslandService.shared.end(appID: appID) }
    }

    /// Island pages are glanceable status, not documents: text in them is not selectable (inputs and editable text still are).
    static let noSelectScript = """
    (function () {
      var css = '* { -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; } input, textarea, [contenteditable], [contenteditable] * { -webkit-user-select: text; user-select: text; } :focus, :focus-visible { outline: none !important; } ::selection { background: transparent; }';
      function add() { if (document.getElementById('orc-no-select')) return; var s = document.createElement('style'); s.id = 'orc-no-select'; s.textContent = css; (document.head || document.documentElement).appendChild(s); }
      add();
      document.addEventListener('DOMContentLoaded', add);
    })();
    """

    /// What the island does for every page shown in it:
    /// - a drag that starts on an empty spot of the page pulls the island larger, a double click there brings it back;
    /// - a page that never calls `island.resize` is measured, so the island gets the height its content needs. A page
    ///   that fills whatever height it gets (an editor) keeps the usual one.
    static let islandHostScript = """
    (function () {
      if (window.__chubiHost || !window.chubi) return;
      window.__chubiHost = true;
      var controls = 'button,a,input,textarea,select,option,label,summary,li,tr,video,audio,canvas,[contenteditable],[role],[onclick],[draggable="true"],[tabindex]';
      function busy(target) {
        var element = target && target.nodeType === 1 ? target : target && target.parentElement;
        if (!element) return false;
        return !!element.closest(controls) || getComputedStyle(element).cursor === 'pointer';
      }
      var start = null;
      addEventListener('mousedown', function (e) { start = e.button === 0 && !busy(e.target) ? { x: e.screenX, y: e.screenY } : null; }, true);
      addEventListener('mouseup', function () { start = null; }, true);
      addEventListener('mousemove', function (e) {
        if (!start) return;
        if (!(e.buttons & 1)) { start = null; return; }
        var dx = e.screenX - start.x, dy = e.screenY - start.y;
        if (Math.hypot(dx, dy) < 7) return;
        start = null;
        window.chubi.invoke('islandDrag', { dx: dx, dy: dy }).catch(function () {});
      }, true);
      addEventListener('dblclick', function (e) { if (!busy(e.target)) window.chubi.invoke('islandDoubleClick').catch(function () {}); }, true);

      var last = 0, queued = false;
      function measure() {
        queued = false;
        var body = document.body;
        if (!body || window.__chubiSizesItself) return;
        var top = Infinity, bottom = -Infinity;
        Array.prototype.forEach.call(body.children, function (child) {
          if (/^(SCRIPT|STYLE|TEMPLATE|LINK)$/.test(child.tagName)) return;
          var style = getComputedStyle(child);
          if (style.position === 'fixed' || style.position === 'absolute' || style.display === 'none') return;
          var box = child.getBoundingClientRect();
          if (!box.height) return;
          top = Math.min(top, box.top - (parseFloat(style.marginTop) || 0));
          bottom = Math.max(bottom, box.bottom + (parseFloat(style.marginBottom) || 0));
        });
        if (bottom <= top) return;
        var padding = getComputedStyle(body);
        var height = Math.ceil(bottom - top + (parseFloat(padding.paddingTop) || 0) + (parseFloat(padding.paddingBottom) || 0));
        if (Math.abs(height - innerHeight) <= 2 || Math.abs(height - last) <= 1) return;
        last = height;
        window.chubi.invoke('surfaceResize', { zone: 'island', height: height }).catch(function () {});
      }
      function later() { if (!queued) { queued = true; setTimeout(measure, 60); } }
      var sizes = new ResizeObserver(later);
      function watch() { Array.prototype.forEach.call(document.body.children, function (child) { sizes.observe(child); }); later(); }
      new MutationObserver(watch).observe(document.body, { childList: true });
      // Pages that size themselves have said so by now.
      setTimeout(watch, 350);
    })();
    """

    /// WebKit slows a hidden page's timers to about one tick in two seconds, whatever the host allows. This script
    /// remembers the page's `setInterval` callbacks so the host can run the due ones while the page is hidden
    /// (`tickHidden`); a callback never runs twice within its own interval.
    static let timerScript = """
    (function () {
      if (window.__orcTick) return;
      var real = window.setInterval.bind(window), realClear = window.clearInterval.bind(window), table = new Map();
      window.setInterval = function (fn, ms) {
        var args = Array.prototype.slice.call(arguments, 2);
        if (typeof fn !== 'function') return real.apply(window, arguments);
        var entry = { fn: fn, args: args, delay: Math.max(Number(ms) || 0, 4), last: performance.now() };
        var id = real(function () { entry.last = performance.now(); fn.apply(window, args); }, entry.delay);
        table.set(id, entry);
        return id;
      };
      window.clearInterval = function (id) { table.delete(id); realClear(id); };
      window.__orcTick = function () {
        var now = performance.now();
        table.forEach(function (e) {
          if (e.delay >= 500 && now - e.last >= e.delay - 30) {
            e.last = now;
            try { e.fn.apply(window, e.args); } catch (error) { console.error(error); }
          }
        });
      };
    })();
    """

    /// Runs the due interval callbacks of the given apps' pages that sit in a hidden or minimised window.
    static func tickHidden(appIDs: Set<UUID>) {
        for entry in entries where appIDs.contains(entry.appID) {
            guard let webView = entry.webView else { continue }
            let shown = webView.window.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false
            if !shown { webView.evaluateJavaScript("window.__orcTick && window.__orcTick()", completionHandler: nil) }
        }
    }

    /// Sends one event to every page of every app (the big view switching on or off).
    static func emitAll(type: String, data: [String: Any] = [:]) {
        for appID in Set(entries.map(\.appID)) { emit(appID: appID, type: type, data: data) }
    }

    /// Calls `window.chubi._surfaceEvent(event)` in the app's pages: all zones or one, skipping the pages of `exceptZone`.
    static func emit(appID: UUID, zone: SurfaceZone? = nil, exceptZone: SurfaceZone? = nil, type: String, data: [String: Any] = [:]) {
        let event: [String: Any] = ["type": type, "data": data]
        guard let json = try? JSONSerialization.data(withJSONObject: event), let text = String(data: json, encoding: .utf8) else { return }
        for entry in entries where entry.appID == appID && (zone == nil || entry.zone == zone) && entry.zone != exceptZone {
            guard let webView = entry.webView else { continue }
            webView.evaluateJavaScript("window.chubi && window.chubi._surfaceEvent && window.chubi._surfaceEvent(\(text))", completionHandler: nil)
        }
    }
}

/// Island motion, after the iPhone's Dynamic Island: the shape opens on a spring with a small overshoot (it stretches a
/// little past its size and settles), closes on a tighter spring that only just settles, and its content arrives a beat
/// after the shape, sharpening from a slight blur and scale.
enum IslandMotion {
    /// Opening grows on a spring with a small overshoot, like the iPhone's Dynamic Island; closing settles without one.
    /// Springs keep their speed when retargeted, so hovering back in while it closes turns it around smoothly.
    static let open = Animation.spring(response: 0.46, dampingFraction: 0.64)
    /// The hover preview grows one line with a softer, still visible bounce.
    static let preview = Animation.spring(response: 0.4, dampingFraction: 0.68)
    static let close = Animation.spring(response: 0.44, dampingFraction: 0.84)
    /// The bare notch swelling under the pointer: small, quick and springy.
    static let idleHover = Animation.spring(response: 0.34, dampingFraction: 0.78)
    /// Between the closed states (ears, preview, HUD): quick, with only a trace of bounce.
    static let state = Animation.spring(response: 0.34, dampingFraction: 0.8)
    static let swipe = Animation.spring(response: 0.34, dampingFraction: 0.88)
    /// The magnet of a resize taking hold: quick, with a small bounce past the normal size.
    static let snap = Animation.spring(response: 0.3, dampingFraction: 0.62)
    /// The landing pad reaching for a carried file.
    static let helipad = Animation.interactiveSpring(response: 0.32, dampingFraction: 0.7, blendDuration: 0.12)
    /// The content follows the shape: a beat later on open, and gone quickly on close so the shape shrinks clean.
    static let contentIn = Animation.spring(response: 0.4, dampingFraction: 0.86).delay(0.05)
    static let contentOut = Animation.easeInOut(duration: 0.2)
    /// In and out of the big view: one smooth curve, no bounce (the page reflows on every frame, an overshoot would show).
    static let zoom = Animation.timingCurve(0.22, 0.8, 0.24, 1, duration: 0.5)
    static func toggle(_ open: Bool) -> Animation { open ? self.open : close }
    /// How far content sits above its place while the island is closed, so it lowers into view on open.
    static let appearOffset: CGFloat = 12

    /// The closed island's ears grow sideways out of the camera, sharpening from a blur.
    static let ears: AnyTransition = .modifier(active: Ears(progress: 0), identity: Ears(progress: 1))

    struct Ears: ViewModifier {
        var progress: CGFloat
        func body(content: Content) -> some View {
            content
                .opacity(progress)
                .scaleEffect(x: 0.4 + 0.6 * progress, y: 0.8 + 0.2 * progress, anchor: .center)
                .blur(radius: (1 - progress) * 10)
        }
    }

    /// Rows of the open island arrive one after another, 40 ms apart, lowering from a blur.
    struct Stagger: ViewModifier {
        let index: Int
        let shown: Bool
        func body(content: Content) -> some View {
            content
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : -8)
                .blur(radius: shown ? 0 : 6)
                .animation(shown ? contentIn.delay(Double(min(index, 6)) * 0.04) : contentOut, value: shown)
        }
    }

    /// A light tap on the trackpad, as the island opens or switches app.
    @MainActor static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// Live state of the Mac island: what each app shows, which page is open, how large it is.
@MainActor
final class IslandService: ObservableObject {
    static let shared = IslandService()

    struct Activity: Identifiable, Equatable {
        let appID: UUID
        /// The app's own name for it (`id` in `orc.island.update`); "main" for an app with one activity.
        var key: String = "main"
        var content: IslandContent
        var updatedAt: Date
        var id: String { "\(appID.uuidString)/\(key)" }
        var waits: Bool { content.level == .attention }
        /// Whether its arrival and end may announce themselves (banner, wave).
        var announces: Bool { !content.quiet && content.level != .history }
    }

    /// `banner`: a process just started (or started waiting) and is announced in a larger island for a few seconds.
    /// `hud`: a system change in the notch row itself. `preview`: the pointer rests on the closed island; it keeps its
    /// row and adds one line of detail below. `helipad`: a file is carried towards the island and a pad slides out for it.
    enum Phase: Equatable { case idle, compact, hud, preview, banner, open, helipad }

    /// Every change of the activity list, for things that watch it (the task timer coordinator).
    var activitiesPublisher: Published<[Activity]>.Publisher { $activities }

    /// Newest first.
    @Published private(set) var activities: [Activity] = [] {
        didSet { keepAwake(activities.isEmpty == false) }
    }
    /// Held while an island status is live, so macOS does not nap the app and the status timers keep their beat.
    private var napBlocker: NSObjectProtocol?
    private var tickTimer: Timer?
    @Published private(set) var isOpen = false
    @Published var selectedAppID: UUID?
    /// A sideways swipe in progress: the open island's pages follow the fingers, with resistance.
    @Published var dragOffset: CGFloat = 0
    @Published private(set) var pageHeights: [UUID: CGFloat] = [:]
    @Published private(set) var geometry: IslandGeometry
    /// While set, the island draws nothing so the menu bar under it can be clicked.
    @Published private(set) var revealUntil: Date?
    /// The light that follows a nearby pointer along the closed island's edge.
    @Published private(set) var hoverLight = IslandHoverLight.zero
    private var lastLightUpdate = Date.distantPast
    /// The settings are shown in the open island. While they are, it stays when the pointer wanders off and closes on a
    /// click outside it, pinned or not.
    @Published var showingSettings = false {
        didSet {
            guard showingSettings != oldValue else { return }
            forgetPreview()
            setUserSize(nil)
            if !showingSettings { settingsExpanded = false }
        }
    }
    /// The settings' "More" page: the island grows wider and taller to hold every setting, instead of a separate window.
    @Published var settingsExpanded = false {
        didSet {
            guard settingsExpanded != oldValue else { return }
            setUserSize(nil)
        }
    }
    /// Why the last app could not be deleted, said under the launcher's tiles.
    @Published private(set) var deleteProblem: String?

    /// Deletes a Claude-made app: its tile goes at once, the files follow in the background.
    func delete(_ app: MiniAppDefinition, store: AppStore) {
        deleteProblem = nil
        guard let removal = store.deleteClaudeApp(app) else { return }
        Task {
            do {
                try await removal.value
            } catch {
                AppLog.error("Could not delete \(app.name): \(error)", source: "island")
                deleteProblem = "Couldn’t delete \(app.name): \(error.localizedDescription)"
            }
        }
    }
    /// The session whose panel is open: an overview row (`Activity.id`) or a recent session (`recentID`).
    @Published var expandedID: String? {
        didSet { if expandedID != oldValue { panelHeight = 0 } }
    }
    /// How tall the open panel turned out, as it reports itself: the island grows by exactly that.
    @Published private(set) var panelHeight: CGFloat = 0
    /// A file carried towards the island, or one just kept from it (`IslandHelipad.swift`).
    @Published var helipad: IslandHelipad?

    init(geometry: IslandGeometry? = nil) {
        self.geometry = geometry ?? IslandGeometry.current(display: AppStore.shared.settings.islandDisplay,
                                                           offsetX: AppStore.shared.settings.islandOffsetX)
    }

    func updateHoverLight(at point: NSPoint, in store: AppStore, reduceMotion: Bool, now: Date = Date()) {
        let phase = phase(in: store)
        var next = IslandHoverLight.response(to: point, rect: islandRect(in: store),
            enabled: !isRevealing && (phase == .idle || phase == .compact) && geometry.screenFrame.contains(point),
            reduceMotion: reduceMotion)
        if !next.isVisible { next.anchor = hoverLight.anchor }
        guard next != hoverLight else { return }
        // Reuse pointer tracking; no new animation timer and no redraws when the pointer is far away or still.
        guard !next.isVisible || now.timeIntervalSince(lastLightUpdate) >= 1.0 / 45 else { return }
        lastLightUpdate = now
        hoverLight = next
    }

    func resetHoverLight() {
        guard hoverLight.isVisible else { return }
        hoverLight = IslandHoverLight(anchor: hoverLight.anchor, intensity: 0)
    }

    // MARK: Apps

    /// Apps that declare the island zone on the Mac, shown or not.
    func islandCapableApps(in store: AppStore) -> [MiniAppDefinition] { appLists(in: store).capable }

    private struct AppLists {
        var revision = 0
        var capable: [MiniAppDefinition] = []
        var shown: [MiniAppDefinition] = []
        var launcher: [MiniAppDefinition] = []
        var hidden: [MiniAppDefinition] = []
    }

    /// These lists are asked for many times with every move of the pointer, so they are built once for each change of
    /// the apps or the settings.
    private func appLists(in store: AppStore) -> AppLists {
        if let cached = cachedAppLists, cached.revision == store.appsRevision { return cached }
        let capable = store.allMiniApps.filter { $0.runtimeFolderPath != nil && $0.runtimeWebManifest?.surface(.island) != nil }
            .sorted { left, right in
                left.launcherRank != right.launcherRank ? left.launcherRank < right.launcherRank
                    : left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        let hidden = Set(store.settings.islandHiddenApps ?? [])
        let shown = capable.filter { !hidden.contains($0.id.uuidString) }
        let off = Set(store.settings.launcherHiddenApps ?? [])
        var lists = AppLists(revision: store.appsRevision, capable: capable, shown: shown)
        for app in shown {
            if app.runtimeID.map(off.contains) == true { lists.hidden.append(app) } else { lists.launcher.append(app) }
        }
        cachedAppLists = lists
        return lists
    }
    private var cachedAppLists: AppLists?

    /// The island apps the user keeps in the island (all of them unless some were switched off), Claude first.
    func islandApps(in store: AppStore) -> [MiniAppDefinition] { appLists(in: store).shown }

    func app(_ native: NativeApp, in store: AppStore) -> MiniAppDefinition? {
        islandApps(in: store).first { $0.nativeApp == native }
    }

    /// Whether something of the app that starts waiting may open the island for a moment.
    func mayAnnounce(_ appID: UUID, in store: AppStore) -> Bool {
        // The day tracker's Untitled row comes back every time a task stops: it never announces itself.
        appID != DayTracker.sourceID && !(store.settings.islandQuietApps ?? []).contains(appID.uuidString)
    }

    func isShown(_ appID: UUID, in store: AppStore) -> Bool {
        !(store.settings.islandHiddenApps ?? []).contains(appID.uuidString)
    }

    func launcherApps(in store: AppStore) -> [MiniAppDefinition] { appLists(in: store).launcher }

    func hiddenLauncherApps(in store: AppStore) -> [MiniAppDefinition] { appLists(in: store).hidden }

    /// The launcher shows the hidden apps too, to bring them back.
    @Published var showsHiddenApps = false

    /// How many tiles the launcher has: the apps, the "Hidden" tile when there are any, and those while they show.
    func launcherTiles(in store: AppStore) -> Int {
        let hidden = hiddenLauncherApps(in: store).count
        return launcherApps(in: store).count + ArtifactsStore.shared.pinned.count + (hidden > 0 ? 1 : 0) + (showsHiddenApps ? hidden : 0)
    }

    // MARK: Running apps

    /// Apps the user opened and has not closed, in the order they were opened. An app also runs without being opened
    /// while something happens in it (a timer, a song, a Claude session).
    @Published private(set) var launched: [UUID] = []
    /// Claude sessions that were on show when the user closed the Claude app: they no longer count as it running.
    @Published private var closedSessions: Set<String> = []

    /// Something happens in the app now, whether or not the user opened it.
    private func isBusy(_ app: MiniAppDefinition) -> Bool {
        if activity(for: app.id) != nil || waiting.contains(where: { $0.appID == app.id }) { return true }
        // Claude's sessions arrive from outside, under their own source, and belong to the Claude app.
        return app.nativeApp == .claude && sessionActivities.contains { $0.content.level != .history && !closedSessions.contains($0.id) }
    }

    /// The apps that run now: the opened ones first, then those something started from outside.
    func runningApps(in store: AppStore) -> [MiniAppDefinition] {
        let apps = islandApps(in: store)
        let opened = launched.compactMap { id in apps.first { $0.id == id } }
        return opened + apps.filter { app in !launched.contains(app.id) && isBusy(app) }
    }

    func isRunning(_ appID: UUID, in store: AppStore) -> Bool { runningApps(in: store).contains { $0.id == appID } }

    private func markLaunched(_ appID: UUID, in store: AppStore) {
        guard appID != DayTracker.sourceID else { return }
        unhide(appID)
        if app(.claude, in: store)?.id == appID, !closedSessions.isEmpty { closedSessions = [] }
        if !launched.contains(appID) { launched.append(appID) }
    }

    /// The cross on an app's page: the app stops being a running one and its rows leave the island. The island moves
    /// to the running page beside it, else to the launcher. Opening it again, or something new happening in it, brings
    /// it back.
    func closeApp(_ appID: UUID, store: AppStore) {
        let before = swipePages(in: store)
        let index = before.firstIndex(of: .app(appID)) ?? 0
        if app(.claude, in: store)?.id == appID { closedSessions.formUnion(sessionActivities.map(\.id)) }
        // Closing an app ends what it runs, not only what the notch shows of it.
        if app(.tasks, in: store)?.id == appID { TasksStore.shared.stop() }
        if app(.recorder, in: store)?.id == appID { ScreenRecorder.shared.stop() }
        for activity in activities where activity.appID == appID { dismiss(activity) }
        launched.removeAll { $0 == appID }
        if lastPage == .app(appID) { lastPage = nil }
        guard displayedPage(in: store) == .app(appID) else { return }
        let rest = swipePages(in: store)
        select(rest.isEmpty ? .launcher : rest[min(max(index - 1, 0), rest.count - 1)], store: store)
    }

    func isTracked(_ appID: UUID, in store: AppStore) -> Bool { (store.settings.islandTrackedApps ?? []).contains(appID.uuidString) }

    /// Whether anybody can see what the app shows now: it is the open island's page, or it is kept in the island and
    /// so reports to the closed one. Costly measurements are taken only then.
    func isWatched(_ appID: UUID, in store: AppStore) -> Bool {
        (isOpen && displayedPage(in: store) == .app(appID)) || isTracked(appID, in: store)
    }

    /// The app's own status for its page: its newest activity that is not waiting for the user.
    func activity(for appID: UUID) -> Activity? { live.first { $0.appID == appID } }

    /// Activities that wait for the user, newest first.
    var waiting: [Activity] { activities.filter { $0.waits && !isSuperseded($0) } }

    /// An agent session is one row: a "needs you" row gives way to the session's Done row.
    private func isSuperseded(_ activity: Activity) -> Bool {
        // The cheap test first: this runs for every activity, many times with every move of the pointer.
        guard activity.key.hasPrefix("wait-"), let dash = activity.key.firstIndex(of: "-"),
              IslandIngress.shared.agentSourceIDs.contains(activity.appID) else { return false }
        let done = "done-" + activity.key[activity.key.index(after: dash)...]
        return activities.contains { $0.appID == activity.appID && $0.key == done }
    }

    /// Rows of agent sessions (Claude Code and others), in the overview's order.
    var sessionActivities: [Activity] {
        let ids = IslandIngress.shared.agentSourceIDs
        return overviewActivities.filter { ids.contains($0.appID) }
    }

    /// Running processes on show: not closed by the user, and not paused (`playing: false`, playback or a timer) unless
    /// paused ones are kept. Finished agent turns (`history`) are not running.
    private var live: [Activity] {
        activities.filter { !$0.waits && $0.content.level != .history && isShown($0) && !isSuperseded($0) }
    }

    /// Finished agent turns still on the overview, newest first.
    private var history: [Activity] {
        Array(activities.filter { $0.content.level == .history && isShown($0) }.prefix(Self.historyLimit))
    }
    static let historyLimit = 6

    private func isShown(_ activity: Activity) -> Bool {
        if activity.waits { return true }
        if closedIDs.contains(activity.id) { return false }
        let keepPaused = AppStore.shared.settings.islandKeepPausedMedia ?? true
        return keepPaused || activity.content.playing != false
    }

    /// Running activities closed with the close button: they stay out of the island, however often the app updates them,
    /// until the app ends them or they turn into something that waits for the user (a warning).
    @Published private var closedIDs: Set<String> = []

    /// The app that was on screen when the island was closed last. While it runs something, that is what the closed
    /// island shows (`islandMiniFollowsOpened`).
    @Published private var leftAppID: UUID?

    /// Brings back the app's processes the user closed.
    func unhide(_ appID: UUID) {
        let prefix = appID.uuidString + "/"
        let gone = closedIDs.filter { $0.hasPrefix(prefix) }
        if !gone.isEmpty { closedIDs.subtract(gone) }
    }

    /// The running process in the closed island: of the app the island was closed on, else the one that started first
    /// and still runs (ambient ones only when nothing else does). No app has a place of its own ahead of the others.
    private var miniActivity: Activity? {
        let live = live
        // A screen recording holds the closed island while it runs, so its time stands beside its Stop.
        if let recording = recordingActivity(in: .shared), live.contains(where: { $0.id == recording.id }) { return recording }
        if AppStore.shared.settings.islandMiniFollowsOpened ?? true, let leftAppID, let own = process(of: leftAppID, in: live) {
            return own
        }
        // Newest first, so the last one has been running the longest.
        return Self.preferPlaying(live.last { $0.content.level != .ambient } ?? live.last, in: live)
    }

    /// The screen recording that runs, if one does. The closed island shows a Stop for it whatever else it shows,
    /// even after the recording's row was closed: closing a row does not stop the recording.
    func recordingActivity(in store: AppStore) -> Activity? {
        Self.recording(in: activities, recorder: app(.recorder, in: store)?.id)
    }

    nonisolated static func recording(in activities: [Activity], recorder: UUID?) -> Activity? {
        guard let recorder else { return nil }
        return activities.first {
            $0.appID == recorder && $0.key == ScreenRecorder.activityKey && $0.content.actions.contains { $0.id == "stop" }
        }
    }

    /// The closed island's Stop was pressed.
    func stopRecording(store: AppStore) {
        guard let recording = recordingActivity(in: store),
              let stop = recording.content.actions.first(where: { $0.id == "stop" }) else { return }
        sendAction(stop, to: recording.appID, key: recording.key, store: store)
    }

    /// The app's own running process; the Claude app's are the sessions of the coding agents.
    private func process(of appID: UUID, in live: [Activity]) -> Activity? {
        if let own = live.first(where: { $0.appID == appID }) { return own }
        guard app(.claude, in: AppStore.shared)?.id == appID else { return nil }
        let agents = IslandIngress.shared.agentSourceIDs
        return live.first { agents.contains($0.appID) }
    }

    /// Something paused (kept in the island) gives the closed island to something that plays: a song paused in one
    /// tab must not hide the one that started in another.
    static func preferPlaying(_ held: Activity?, in live: [Activity]) -> Activity? {
        guard let held, held.content.playing == false,
              let playing = live.first(where: { $0.content.playing == true && $0.content.level != .ambient }) else { return held }
        return playing
    }

    /// What the closed island shows: something waiting for the user first, then a running process.
    var compactActivity: Activity? { waiting.first { $0.content.alarm } ?? waiting.first ?? miniActivity }

    /// Every activity on the overview, in its order: what waits for the user, then Claude's sessions (running, then
    /// finished), then everything else that runs, ambient last.
    var overviewActivities: [Activity] {
        let live = live, agents = IslandIngress.shared.agentSourceIDs
        let running = live.filter { $0.content.level != .ambient }
        return waiting + running.filter { agents.contains($0.appID) } + history + running.filter { !agents.contains($0.appID) }
            + live.filter { $0.content.level == .ambient }
    }

    // MARK: Waves

    /// Something is going on: the light under the menu bar stays on.
    var hasLitActivity: Bool {
        hasAlarm || live.contains { $0.announces && isInProgress($0) }
    }

    private func isInProgress(_ activity: Activity) -> Bool {
        let content = activity.content
        guard !activity.waits, content.level != .ambient, content.playing != false else { return false }
        return content.playing == true || content.startedAt != nil || content.endsAt != nil
            || (content.progress.map { $0 < 1 } ?? false)
    }

    /// When the last wave left the island, while it travels.
    @Published private(set) var waveArrival: Date?
    private var waveTask: Task<Void, Never>?
    private var lastWaveAt = Date.distantPast
    private(set) var waveStatus: IslandContent.Status = .information
    /// The wave's own colour (an agent's, a song's) when the status has none.
    private(set) var waveTint: String?

    /// One wave across the screen from the island (Settings → Waves), with its chime.
    func sendWave(status: IslandContent.Status = .information, tint: String? = nil) {
        guard IslandController.shared.isShowing, AppStore.shared.settings.islandWaves ?? true else { return }
        lastWaveAt = Date()
        waveStatus = status
        waveTint = status.tint ?? tint
        waveArrival = lastWaveAt
        IslandController.shared.playWaveChime()
        waveTask?.cancel()
        waveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.waveArrival = nil
        }
    }

    // MARK: Pages

    /// One page of the open island: everything active, the launcher, or one app.
    enum Page: Hashable {
        case overview
        case launcher
        case app(UUID)

        var appID: UUID? { if case .app(let id) = self { id } else { nil } }
    }

    @Published private(set) var route: Page = .launcher
    /// Where the back arrow of an app's page leads.
    private(set) var appBackPage: Page = .launcher
    /// The page the launcher was opened over, where a second swipe returns.
    private var launcherBackPage: Page?
    /// The page the island was closed on.
    private var lastPage: Page?
    /// The page the next open goes to instead of the usual one.
    var nextOpenPage: Page?

    /// What runs, when something does; else the launcher.
    func homePage(in store: AppStore) -> Page { overviewActivities.isEmpty ? .launcher : .overview }

    /// The page of the open island: the route, unless its app is gone.
    func displayedPage(in store: AppStore) -> Page {
        if let id = route.appID, !islandApps(in: store).contains(where: { $0.id == id }) { return homePage(in: store) }
        return route
    }

    /// The pages a sideways swipe moves between, and the header shows: the processes, when there are any, then the
    /// running apps. Apps that are not running are only in the launcher.
    func swipePages(in store: AppStore) -> [Page] {
        (overviewActivities.isEmpty ? [] : [.overview]) + runningApps(in: store).map { .app($0.id) }
    }

    /// Where the page reopens: where it was left, if that still makes sense.
    private func reopenPage(in store: AppStore) -> Page {
        if !waiting.isEmpty { return .overview }
        switch lastPage {
        case .app(let id) where isRunning(id, in: store): return .app(id)
        case .overview where !overviewActivities.isEmpty: return .overview
        default: return homePage(in: store)
        }
    }

    /// Opens an app in the island (a row, a launcher tile).
    func launch(_ appID: UUID, store: AppStore) {
        // The day tracker has no page: its row opens the Time log.
        if appID == DayTracker.sourceID { DayTracker.shared.showLog(); return }
        // Try-on is on the launcher always, but only opens once Codex is installed.
        if store.miniApp(with: appID)?.nativeApp == .tryOn, !CodexService.shared.isInstalled { return }
        unhide(appID)
        select(.app(appID), store: store)
    }

    func select(_ appID: UUID, store: AppStore) { select(.app(appID), store: store) }

    /// Changes the page once, and tells the old and new web pages.
    func select(_ page: Page, store: AppStore) {
        if let id = page.appID, !islandApps(in: store).contains(where: { $0.id == id }) { return }
        let current = displayedPage(in: store)
        showingSettings = false
        guard current != page else { return }
        // Every page opens at the size it needs, not at the size the last one was dragged to.
        forgetPreview()
        setUserSize(nil)
        editing = false
        showsHiddenApps = false
        // An app that is opened runs until it is closed.
        if let id = page.appID { markLaunched(id, in: store) }
        if isOpen, let id = current.appID { SurfacePages.emit(appID: id, type: "close", data: ["zone": SurfaceZone.island.rawValue]) }
        if page.appID != nil, current.appID == nil { appBackPage = current }
        if page == .launcher { launcherBackPage = current }
        route = page
        expandedID = nil
        if isOpen { IslandMotion.tap() }
        if let id = page.appID {
            selectedAppID = id
            unhide(id)
            if isOpen { SurfacePages.emit(appID: id, type: "open", data: ["zone": SurfaceZone.island.rawValue]) }
        }
    }

    /// The next (+1) or previous (-1) page, in the header's order: the launcher, then `swipePages`.
    func step(_ delta: Int, store: AppStore) {
        let list = swipePages(in: store)
        let current = displayedPage(in: store)
        // The launcher is the leftmost: there is nothing before it.
        if current == .launcher, delta < 0 { return }
        guard let index = list.firstIndex(of: current) else {
            // From the launcher (or the empty processes page) a swipe goes to what runs.
            if let page = delta > 0 ? list.first : list.last { select(page, store: store) }
            return
        }
        if index + delta < 0 { select(.launcher, store: store); return }
        guard list.indices.contains(index + delta) else { return }
        select(list[index + delta], store: store)
    }

    /// Back from the launcher to the page it was opened over, if that still runs, else to the first running page.
    func leaveLauncher(store: AppStore) {
        let list = swipePages(in: store)
        guard displayedPage(in: store) == .launcher,
              let page = launcherBackPage.flatMap({ list.contains($0) ? $0 : nil }) ?? list.first else { return }
        select(page, store: store)
    }

    // MARK: Task panels

    nonisolated static let recentPrefix = "recent/"
    nonisolated static func recentID(_ session: String) -> String { recentPrefix + session }

    func reportPanelHeight(_ height: CGFloat, for id: String) {
        let height = height.rounded(.up)
        if id == expandedID, height != panelHeight { panelHeight = height }
    }

    /// Every row of an agent session opens a panel, whether it runs, waits or is over.
    func opensPanel(_ activity: Activity) -> Bool {
        activity.content.sessionDestination != nil || activity.content.fullText != nil
            || IslandIngress.shared.agentSourceIDs.contains(activity.appID)
    }

    func togglePanel(_ id: String) { expandedID = expandedID == id ? nil : id }

    /// Opens the island on the list of sessions with this one's panel open.
    func showPanel(for activity: Activity, store: AppStore) {
        stopAnnouncing()
        if isOpen {
            showingSettings = false
            select(.overview, store: store)
        } else {
            setOpen(true, store: store, at: .overview)
        }
        expandedID = activity.id
    }

    /// Where the row's session runs. A permission question does not say, so it is asked of the session's other rows.
    func sessionDestination(for activity: Activity) -> AgentSessionDestination? {
        if let own = activity.content.sessionDestination { return own }
        guard activity.key.hasPrefix("ask-") else { return nil }
        let session = activity.key.dropFirst(4)
        return activities.first {
            $0.appID == activity.appID && $0.content.sessionDestination.map { $0.session == session } == true
        }?.content.sessionDestination
    }

    func panelTask(for activity: Activity) -> SessionTask {
        SessionTask(id: activity.id, content: activity.content, state: .of(activity),
                   destination: sessionDestination(for: activity),
                   dismiss: activity.waits ? { [weak self] in self?.dismiss(activity) } : nil)
    }

    /// A reply can be typed in the open panel: it keeps the keyboard and the sideways swipes.
    var replyOpen: Bool {
        guard let expandedID else { return false }
        if expandedID.hasPrefix(Self.recentPrefix) { return true }
        return activities.first { $0.id == expandedID }.map { panelTask(for: $0).canReply } ?? false
    }

    /// A panel's "Open in Claude". Gone to the session: its finished or waiting notice has done its job.
    func openSession(_ destination: AgentSessionDestination, from activity: Activity?, store: AppStore) {
        openAgentSession(destination, store: store)
        if let activity, activity.waits || activity.content.level == .history {
            end(appID: activity.appID, key: activity.key, announceStop: false)
        }
    }

    /// Goes to an agent session where it runs (the Claude app or a terminal); the island steps out of the way.
    func openAgentSession(_ destination: AgentSessionDestination, store: AppStore) {
        stopAnnouncing()
        close(store: store)
        openDestination(destination)
    }

    /// How a session is opened; a test puts its own here.
    var openDestination: @MainActor (AgentSessionDestination) -> Void = { $0.open() }

    // MARK: Bridge

    func update(_ app: MiniAppDefinition, key: String = "main", content: IslandContent) {
        update(appID: app.id, key: key, content: content)
    }

    /// `appID` is a mini app's id, or an outside source's (`IslandIngress`).
    func update(appID: UUID, key: String = "main", content: IslandContent) {
        var content = content
        // A row from an outside app carries that app's icon on its corner.
        if content.badge == nil, let bundle = IntegrationRegistry.shared.integration(source: appID)?.badgeBundleID {
            content.badge = AppIconService.dataURL(pid: nil, bundleIdentifier: bundle, path: nil, size: 32)
        }
        // An app switched off for the island keeps running, but its status stays out.
        guard isShown(appID, in: AppStore.shared) else { return }
        // Something of the source is flying into the notch: its status arrives when the flight lands.
        if flightHolds[appID] != nil { heldUpdates[appID, default: []].append((key, content)); return }
        // An agent (Claude Code, Codex) shows the real icon of its app.
        if content.image == nil, content.style == .status, let source = IslandIngress.shared.source(appID),
           IslandIngress.agentKeys.contains(source.key) {
            content.image = AgentIcons.dataURL(key: source.key, name: source.name)
        }
        var activity = Activity(appID: appID, key: key, content: content, updatedAt: Date())
        let index = activities.firstIndex { $0.appID == appID && $0.key == key }
        if activity.waits { closedIDs.remove(activity.id) }
        let previous = index.map { activities[$0] }
        // A process starts when it comes into view: it is new, it starts waiting, or paused playback plays again.
        let wasShown = previous.map { isShown($0) && $0.waits == activity.waits } ?? false
        let becomesAlarm = content.alarm && !(previous?.content.alarm ?? false)
        let starts = isShown(activity) && (!wasShown || becomesAlarm)
        let wasRunning = previous.map { isShown($0) && isInProgress($0) } ?? false
        let isRunning = isShown(activity) && isInProgress(activity)
        // A wave for what deserves a look: something starts, finishes or waits for the user.
        let finishes = content.level == .history && previous == nil
        if (activity.announces && !content.alarm && content.level != .ambient && (starts || wasRunning != isRunning)
            || finishes), mayAnnounce(appID, in: AppStore.shared), content.style != .media {
            sendWave(status: finishes || activity.waits ? content.displayStatus : .information, tint: content.tint)
        }
        if let index, !starts {
            // A changed value does not move the process to the front; only starting does.
            activity.updatedAt = activities[index].updatedAt
            activities[index] = activity
            settleAlarm()
            return
        }
        if let index { activities.remove(at: index) }
        activities.insert(activity, at: 0)
        if starts, activity.content.alarm { raiseAlarm() }
        else if starts, !content.quiet, mayAnnounce(appID, in: AppStore.shared) { announce(activity) }
        settleAlarm()
    }

    // MARK: Alarms

    /// An alarm is live: the island glows while one is.
    var hasAlarm: Bool { activities.contains { $0.content.alarm && isShown($0) } }
    /// The island was opened and pinned by an alarm, so it lets go once no alarm is left.
    private var alarmPinned = false

    private func raiseAlarm() {
        let store = AppStore.shared
        AppLog.info("Island alarm raised", source: "island")
        // Right after launch the island may not be on screen yet: try again shortly while the alarm is still up.
        guard IslandController.shared.isShowing else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let self, self.hasAlarm, !self.isOpen { self.raiseAlarm() }
            }
            return
        }
        stopAnnouncing()
        showingSettings = false
        alarmPinned = !pinned || alarmPinned
        withAnimation(IslandMotion.open) {
            if isOpen { select(.overview, store: store) }
            setPinned(true, store: store)
            if !isOpen { setOpen(true, store: store, at: .overview) }
        }
        IslandController.shared.acceptPointer()
        sendWave(status: activities.first { $0.content.alarm && isShown($0) }?.content.displayStatus ?? .warning)
        IslandMotion.tap()
    }

    private func settleAlarm() {
        guard alarmPinned, !hasAlarm else { return }
        alarmPinned = false
        withAnimation(IslandMotion.close) { setPinned(false, store: AppStore.shared) }
    }

    private func keepAwake(_ needed: Bool) {
        if needed, napBlocker == nil {
            napBlocker = ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: "Live island status")
            tickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    SurfacePages.tickHidden(appIDs: Set(self.activities.map(\.appID)))
                }
            }
        } else if !needed, let blocker = napBlocker {
            ProcessInfo.processInfo.endActivity(blocker)
            napBlocker = nil
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    func end(_ app: MiniAppDefinition) { end(appID: app.id) }

    /// Ends one activity of the app, or all of them when `key` is nil.
    func end(appID: UUID, key: String? = nil, announceStop: Bool = true) {
        if flightHolds[appID] != nil {
            heldUpdates[appID, default: []].removeAll { key == nil || $0.key == key }
            heldEnds[appID, default: []].append(key)
            return
        }
        let matches: (Activity) -> Bool = { $0.appID == appID && (key == nil || $0.key == key) }
        let changesStatus = activities.contains {
            matches($0) && isShown($0) && $0.announces && !$0.waits && $0.content.level != .ambient && $0.content.style != .media
        }
        // Something that just announced its own end (a Done row) has had its wave already.
        if announceStop, changesStatus, mayAnnounce(appID, in: .shared), Date().timeIntervalSince(lastWaveAt) > 0.6 {
            sendWave()
        }
        if activities.contains(where: { $0.id == expandedID && matches($0) }) { expandedID = nil }
        if activities.contains(where: matches) { activities.removeAll(where: matches) }
        settleAlarm()
        // A question taken away without an answer does not leave its caller waiting: it falls back to an alert.
        if appID == Self.noticesID {
            for gone in questions.keys where key == nil || gone == key { questions.removeValue(forKey: gone)?.resume(returning: nil) }
        }
        let gone = closedIDs.filter { id in id.hasPrefix(appID.uuidString + "/") && (key == nil || id == "\(appID.uuidString)/\(key!)") }
        if !gone.isEmpty { closedIDs.subtract(gone) }
    }

    /// The close button on an overview row. Something waiting or finished goes away; something running is hidden until
    /// it ends or warns (see `closedIDs`). Either way the app hears it as the action "dismiss".
    func dismiss(_ activity: Activity) {
        if activity.waits || activity.content.level == .history {
            end(appID: activity.appID, key: activity.key, announceStop: false)
        } else {
            closedIDs.insert(activity.id)
            settleAlarm()
        }
        // Closing what was added with + takes it off the list too, so it does not come straight back.
        if isTracked(activity.appID, in: AppStore.shared) { AppStore.shared.setIslandTracked(activity.appID, tracked: false) }
        if IslandIngress.shared.handles(activity.appID) {
            IslandIngress.shared.action(nil, source: activity.appID, key: activity.key)
            return
        }
        if activity.appID == DayTracker.sourceID { return }
        if activity.appID == Self.noticesID { noticeTargets[activity.key] = nil; noticeOpeners[activity.key] = nil; inIslandNotices.remove(activity.key); _ = answer(activity.key, with: "dismiss"); return }
        SurfacePages.emit(appID: activity.appID, type: "action",
                          data: ["zone": SurfaceZone.island.rawValue, "id": "dismiss", "activity": activity.key])
    }

    // MARK: Announce

    static let defaultAnnounceSeconds: Double = 3

    /// How long the island stays after the pointer leaves it (and its margin), so slipping out and back keeps it open.
    static let defaultCloseDelay: Double = 0.4
    static func closeDelay(in store: AppStore) -> Double { store.settings.islandCloseDelay ?? defaultCloseDelay }

    func announceSeconds(in store: AppStore) -> Double { store.settings.islandAnnounceSeconds ?? Self.defaultAnnounceSeconds }

    /// The process being announced: the island grows a little to show it, then settles into the closed island.
    @Published private(set) var announcing: String?
    private var announceTask: Task<Void, Never>?

    // MARK: System HUD and notifications

    /// A system change on show (`SystemHUD`), for about a second and a half. It goes before an announcement.
    @Published private(set) var hud: IslandHUD?
    private var hudTask: Task<Void, Never>?

    func showHUD(_ hud: IslandHUD) {
        guard IslandController.shared.isShowing, !isOpen, !isRevealing else { return }
        withAnimation(self.hud == nil ? IslandMotion.open : OrcMotion.snappy) { self.hud = hud }
        hudTask?.cancel()
        hudTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard let self, !Task.isCancelled else { return }
            withAnimation(IslandMotion.close) { self.hud = nil }
        }
    }

    /// Orc's own notifications (a chat reply finished, an app's notice) as things that wait in the island.
    static let noticesID = UUID(uuidString: "0BC0B1A5-0000-4000-8000-000000000001")!
    private var noticeTargets: [String: UUID] = [:]

    /// Shows a notification in the island; false when the island is off, so the caller uses a macOS banner instead.
    func notify(title: String, body: String, appID: UUID?) -> Bool {
        let store = AppStore.shared
        guard store.settings.islandEnabled ?? true, IslandController.shared.isShowing else { return false }
        let key = "notice-\(UUID().uuidString)"
        let app = appID.flatMap { id in store.allMiniApps.first { $0.id == id } }
        var content = IslandContent(icon: app.map { $0.icon.isEmpty ? "app.dashed" : $0.icon } ?? "bell.fill", title: title, subtitle: body,
                                    actions: [.init(id: "open", title: "Open", icon: "arrow.up.forward.app")])
        content.level = .attention
        noticeTargets[key] = appID
        // Older notices go once there are more than a handful.
        let old = activities.filter { $0.appID == Self.noticesID && questions[$0.key] == nil }.dropFirst(5)
        for notice in old { end(appID: Self.noticesID, key: notice.key) }
        update(appID: Self.noticesID, key: key, content: content)
        return true
    }

    /// What "Open" does on a notice from another app (`SystemNotifications`), by notice key.
    private var noticeOpeners: [String: (String) -> Void] = [:]

    /// Shows another app's notification (read from its macOS banner) in the island; false when the island is off.
    func notifyExternal(title: String, body: String, appName: String?, image: String?, actions: [IslandContent.Action],
                        perform: @escaping (String) -> Void) -> Bool {
        let store = AppStore.shared
        guard store.settings.islandEnabled ?? true, IslandController.shared.isShowing else { return false }
        let key = "system-\(UUID().uuidString)"
        var content = IslandContent(icon: "app.badge.fill", title: title,
                                    subtitle: [appName, body.isEmpty ? nil : body].compactMap { $0 }.joined(separator: " — "),
                                    actions: [.init(id: "open", title: "Open", icon: "arrow.up.forward.app")] + actions)
        content.image = image
        content.level = .attention
        noticeOpeners[key] = perform
        let old = activities.filter { $0.appID == Self.noticesID && questions[$0.key] == nil }.dropFirst(5)
        for notice in old { end(appID: Self.noticesID, key: notice.key) }
        update(appID: Self.noticesID, key: key, content: content)
        return true
    }

    /// Questions waiting in the island for the user's answer (see `ask`), by notice key.
    private var questions: [String: CheckedContinuation<String?, Never>] = [:]

    /// Asks in the island and waits until the user picks an action: its id, "dismiss" for the close button, or nil
    /// when the island is off (the caller then asks with a macOS alert). It peeks open and stays on the Waiting page.
    func ask(title: String, body: String, icon: String, appID: UUID?, actions: [IslandContent.Action]) async -> String? {
        let store = AppStore.shared
        guard store.settings.islandEnabled ?? true, IslandController.shared.isShowing else { return nil }
        let key = "question-\(UUID().uuidString)"
        var content = IslandContent(icon: icon, title: title, subtitle: body, actions: Array(actions.prefix(3)))
        content.level = .attention
        content.tint = "#E8952F"
        // A question must be read whole: it opens the island and stays until answered.
        content.alarm = true
        return await withCheckedContinuation { continuation in
            questions[key] = continuation
            update(appID: Self.noticesID, key: key, content: content)
        }
    }

    private func answer(_ key: String, with id: String?) -> Bool {
        guard let continuation = questions.removeValue(forKey: key) else { return false }
        end(appID: Self.noticesID, key: key)
        continuation.resume(returning: id)
        return true
    }

    /// Notices whose Open takes the user to a page inside the island: it stays open (see `notifyInIsland`).
    private var inIslandNotices: Set<String> = []

    /// A finished job (a picture Codex made): a notice with a success or error mark; Open runs `perform`, which moves
    /// within the island, so the island does not close first. False when the island is off.
    func notifyInIsland(title: String, body: String, icon: String, ok: Bool, perform: @escaping () -> Void) -> Bool {
        let store = AppStore.shared
        guard store.settings.islandEnabled ?? true, IslandController.shared.isShowing else { return false }
        let key = "inisland-\(UUID().uuidString)"
        var content = IslandContent(icon: icon, title: title, subtitle: body,
                                    actions: [.init(id: "open", title: "Open", icon: "arrow.up.forward.app")])
        content.level = .attention
        content.status = ok ? .success : .error
        noticeOpeners[key] = { _ in perform() }
        inIslandNotices.insert(key)
        let old = activities.filter { $0.appID == Self.noticesID && questions[$0.key] == nil }.dropFirst(5)
        for notice in old { end(appID: Self.noticesID, key: notice.key) }
        update(appID: Self.noticesID, key: key, content: content)
        return true
    }

    /// A click on a notice's row does what its Open button does; false for a notice with nothing to open.
    func tapNotice(_ key: String, store: AppStore) -> Bool {
        guard questions[key] == nil, noticeOpeners[key] != nil || noticeTargets[key] != nil else { return false }
        openNotice(key, store: store)
        return true
    }

    private func openNotice(_ key: String, action: String = "open", store: AppStore) {
        let target = noticeTargets.removeValue(forKey: key)
        let staysOpen = inIslandNotices.remove(key) != nil
        end(appID: Self.noticesID, key: key)
        if !staysOpen { withAnimation(IslandMotion.close) { setOpen(false, store: store) } }
        if let perform = noticeOpeners.removeValue(forKey: key) { perform(action); return }
        if let target { openApp(target, store: store) }
    }

    /// The pointer rests on the closed island (preview mode): it shows a small preview until a click opens it.
    @Published private(set) var previewing = false

    func setPreviewing(_ value: Bool) {
        guard value != previewing else { return }
        withAnimation(value ? IslandMotion.preview : IslandMotion.close) { previewing = value }
    }

    /// The pointer is on the bare notch while nothing runs: the notch swells a little and glows, to say it is alive
    /// and can be opened.
    @Published private(set) var idleHover = false

    func setIdleHover(_ value: Bool) {
        if value {
            idleLeave?.cancel()
            idleLeave = nil
            guard !idleHover else { return }
            withAnimation(IslandMotion.idleHover) { idleHover = true }
        } else if idleHover, idleLeave == nil {
            // Leaving waits a moment: a pointer trembling on the edge must not make the island and its hero jump
            // back and forth.
            idleLeave = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.idleLeaveGrace * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.idleLeave = nil
                withAnimation(IslandMotion.close) { self.idleHover = false }
            }
        }
    }

    static let idleLeaveGrace: TimeInterval = 0.25
    private var idleLeave: Task<Void, Never>?


    /// Each side of a system change in the notch row: its symbol and name left of the camera, its bar or value right.
    var hudEar: CGFloat {
        guard let hud else { return IslandGeometry.earWidth }
        let pad = IslandGeometry.earPadding, gap = IslandGeometry.notchGap
        let left = pad + 18 + 6 + Self.textWidth(hud.label, .systemFont(ofSize: 12, weight: .semibold)) + gap
        let right = gap + (hud.level != nil ? IslandGeometry.hudBar : Self.textWidth(hud.text, .systemFont(ofSize: 12, weight: .semibold))) + pad
        return ceil(max(left, right, IslandGeometry.earWidth))
    }

    var announcedActivity: Activity? {
        guard let announcing else { return nil }
        return activities.first { $0.id == announcing && isShown($0) }
    }

    private func announce(_ activity: Activity) {
        let store = AppStore.shared
        let seconds = announceSeconds(in: store)
        // Over the open island only a Claude session's news is worth a banner.
        guard seconds > 0, !isOpen || activity.content.sessionDestination != nil, IslandController.shared.isShowing, !isRevealing else { return }
        // Something waiting stays up a little longer than a process that only started.
        // A question with buttons stays until it is answered (or its caller stops waiting).
        let question = activity.waits && !activity.content.actions.isEmpty
        let duration = question ? ClaudeCodeHooks.answerSeconds : seconds + (activity.waits ? 2 : 0)
        withAnimation(IslandMotion.open) { announcing = activity.id }
        announceTask?.cancel()
        announceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            withAnimation(IslandMotion.close) { self.announcing = nil }
        }
    }

    /// The banner's close button: the banner goes, and a finished or waiting session's notice with it. A running one
    /// only loses its banner.
    func dismissBanner(_ activity: Activity) {
        stopAnnouncing()
        if activity.waits || activity.content.level == .history { dismiss(activity) }
    }

    /// The island opened, or the pointer came: the announcement gives way.
    func stopAnnouncing() {
        guard announcing != nil else { return }
        announceTask?.cancel()
        announcing = nil
    }

    // MARK: Flights

    /// While a card flies into the notch (`IslandFlight`), the source's updates wait here, so its status appears exactly
    /// as the flight lands.
    private var flightHolds: [UUID: UUID] = [:]
    private var heldUpdates: [UUID: [(key: String, content: IslandContent)]] = [:]
    private var heldEnds: [UUID: [String?]] = [:]

    func isHoldingFlight(for appID: UUID) -> Bool { flightHolds[appID] != nil }

    /// Whether the source has published news that waits for its card to land: a status it does not show yet, or one with
    /// another name, play state or time. A value that merely ticks on is not news.
    func hasHeldNews(_ appID: UUID) -> Bool {
        heldUpdates[appID]?.contains { held in
            guard let shown = activities.first(where: { $0.appID == appID && $0.key == held.key })?.content else { return true }
            let new = held.content
            return shown.title != new.title || shown.playing != new.playing || shown.endsAt != new.endsAt
                || shown.startedAt != new.startedAt
        } ?? false
    }

    /// Holds the source's updates until `releaseFlight`, or two seconds at most. Returns the hold's token.
    @discardableResult
    func holdForFlight(_ appID: UUID, landing: (key: String, content: IslandContent)? = nil) -> UUID {
        let token = UUID()
        // A second flight before the first landed keeps what the first one holds.
        if flightHolds[appID] == nil { heldUpdates[appID] = []; heldEnds[appID] = [] }
        flightHolds[appID] = token
        if let landing { heldUpdates[appID, default: []].append(landing) }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.releaseFlight(appID, token: token)
        }
        return token
    }

    /// Applies what the source sent during the flight. A later hold of the same source is left alone.
    func releaseFlight(_ appID: UUID, token: UUID? = nil) {
        guard let current = flightHolds[appID], token == nil || token == current else { return }
        flightHolds[appID] = nil
        let ends = heldEnds.removeValue(forKey: appID) ?? []
        let updates = heldUpdates.removeValue(forKey: appID) ?? []
        for key in ends { end(appID: appID, key: key) }
        for (key, content) in updates { update(appID: appID, key: key, content: content) }
        // What flew in is announced even when it only changed (the next song): the card lands as the announcement,
        // which then settles into the closed island.
        if let last = updates.last, mayAnnounce(appID, in: AppStore.shared),
           let shown = activities.first(where: { $0.appID == appID && $0.key == last.key }), isShown(shown), !shown.content.alarm {
            announce(shown)
        }
    }

    /// Where the island will be, and its corner radius, once the held status is applied.
    struct FlightLanding {
        var rect: NSRect
        var radius: CGFloat
        /// The status the card turns into on the way; nil when the island stays as it is.
        var activity: Activity?
        var banner = false
    }

    func flightLanding(for appID: UUID, in store: AppStore) -> FlightLanding {
        let current = phase(in: store)
        let now = FlightLanding(rect: islandRect(in: store), radius: radius(for: current))
        guard current == .idle || current == .compact || current == .banner,
              let held = heldUpdates[appID]?.last else { return now }
        let activity = Activity(appID: appID, key: held.key, content: held.content, updatedAt: Date())
        // A flight always lands as the announcement (see `releaseFlight`), whether the process starts or only changes.
        if isShown(activity), !activity.content.alarm, mayAnnounce(appID, in: store), announceSeconds(in: store) > 0, !isRevealing {
            return FlightLanding(rect: geometry.screenRect(for: bannerSize), radius: radius(for: .banner), activity: activity, banner: true)
        }
        // The closed island shows it when nothing else holds it, or it already did.
        let holder = compactActivity
        guard current != .banner, isShown(activity), holder == nil || holder?.appID == appID else { return now }
        let size = compactSize(for: held.content, in: store)
        let ears = ears(showing: held.content, in: store)
        let shift = geometry.hasNotch ? (ears.right - ears.left) / 2 : 0
        return FlightLanding(rect: geometry.screenRect(for: size).offsetBy(dx: shift, dy: 0),
                             radius: radius(for: .compact), activity: activity)
    }

    /// The island's corner radius in each phase (`IslandView` draws with it). A floating island is a pill while it is
    /// one row tall.
    func radius(for phase: Phase) -> CGFloat {
        if geometry.floating {
            switch phase {
            case .open: return 28
            case .banner: return 26
            case .preview, .helipad: return 22
            case .idle: return idleHover ? 22 : geometry.stripHeight / 2
            case .compact, .hud: return geometry.stripHeight / 2
            }
        }
        switch phase {
        case .open: return 24
        case .banner: return 20
        case .helipad: return 22
        case .preview: return 15
        case .idle: return 12
        case .compact, .hud: return 10
        }
    }

    var bannerSize: CGSize {
        let asks = announcedActivity.map { $0.waits && !$0.content.actions.isEmpty } ?? false
        return CGSize(width: max(IslandGeometry.bannerWidth + (asks ? 60 : 0), geometry.notch.width + IslandGeometry.earWidth * 2),
               height: geometry.stripHeight + IslandGeometry.bannerHeight)
    }

    func resize(_ app: MiniAppDefinition, height: CGFloat) {
        let value = min(max(height.rounded(), 60), geometry.tallestHeight)
        if pageHeights[app.id] != value { pageHeights[app.id] = value }
    }

    /// Drops activities of apps that were deleted or no longer declare the island.
    func prune(in store: AppStore) {
        // Outside sources (`IslandIngress`) are not apps; their processes stay.
        let ids = Set(islandApps(in: store).map(\.id)).union(IslandIngress.shared.sourceIDs).union([Self.noticesID, DayTracker.sourceID, ClaudeArtifactFlight.noticeSource, GenerationStatus.sourceID])
            .union(IntegrationRegistry.shared.activeSourceIDs(in: store))
        if activities.contains(where: { !ids.contains($0.appID) }) { activities.removeAll { !ids.contains($0.appID) } }
        if let id = selectedAppID, !ids.contains(id) { selectedAppID = nil }
        if launched.contains(where: { !ids.contains($0) }) { launched.removeAll { !ids.contains($0) } }
    }

    /// `key` names which of the app's activities the button was on; the page gets it as `activity`.
    func sendAction(_ action: IslandContent.Action, to appID: UUID, key: String = "main", store: AppStore) {
        unhide(appID)
        switch store.miniApp(with: appID)?.nativeApp {
        case .media:
            if let command = NowPlayingService.Command(rawValue: action.id) { NowPlayingService.shared.perform(command) }
            return
        case .tasks: return TasksStore.shared.perform(action.id)
        case .recorder: return ScreenRecorder.shared.perform(action.id)
        case .screenshot: return ScreenshotTaker.shared.perform(action.id)
        case .calendar: return CalendarFeed.shared.perform(action.id)
        case .claude, .files, .clipboard, .mirror, .tryOn, .artifacts, nil: break
        }
        if appID == DayTracker.sourceID { DayTracker.shared.perform(action.id); return }
        if IntegrationRegistry.shared.integration(source: appID) != nil {
            IntegrationRunner.shared.perform(action.id, source: appID, key: key)
            return
        }
        if appID == Self.noticesID {
            if answer(key, with: action.id) { return }
            openNotice(key, action: action.id, store: store)
            return
        }
        if IslandIngress.shared.handles(appID) {
            IslandIngress.shared.action(action.id, source: appID, key: key)
            return
        }
        let data: [String: Any] = ["zone": SurfaceZone.island.rawValue, "id": action.id, "activity": key]
        guard action.opens else {
            SurfacePages.emit(appID: appID, type: "action", data: data)
            return
        }
        openApp(appID, store: store)
        // The app's page is in front by now, so it can move focus to the item the action is about.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            SurfacePages.emit(appID: appID, type: "action", data: data)
        }
    }

    /// Opens the island on the app's page and keeps it open (`orc.app.open()`, actions with `open: true`, a notice).
    /// There is no main window: the island is where an app is used.
    /// `temporarily`: for an app opened from outside the island (a button in Settings): the island stays open while the
    /// pointer is elsewhere, and lets go once the pointer has been on it and left again.
    func openApp(_ appID: UUID, store: AppStore, temporarily: Bool = false) {
        if isOpen { launch(appID, store: store) } else { unhide(appID) }
        setOpen(true, store: store, at: .app(appID))
        setPinned(true, store: store)
        if temporarily { pinReleasesOnLeave = true; pinPointerSeen = false }
    }

    /// The pin from `openApp(temporarily:)`: set until the pointer has visited the island and left.
    var pinReleasesOnLeave = false
    var pinPointerSeen = false

    /// Opens the island on its settings (the menu bar's Settings…).
    func openSettings(store: AppStore) {
        setOpen(true, store: store)
        showingSettings = true
    }

    /// One click (or the hotkey): the crosshair at once, the island out of the picture.
    func quickScreenshot(store: AppStore) {
        ScreenshotTaker.shared.captureArea { [weak self] in
            if self?.isOpen == true { self?.close(store: store) }
        }
    }

    /// One click (or the hotkey) on Recorder: a recording that runs is stopped; otherwise the island shows the choice of
    /// what to record, each choice starting at once.
    func quickRecord(store: AppStore, pinned: Bool = false) {
        if ScreenRecorder.shared.recording { ScreenRecorder.shared.stop(); return }
        guard let recorder = app(.recorder, in: store) else { return }
        if !isOpen {
            setOpen(true, store: store)
            if pinned { setPinned(true, store: store) }
        }
        showingSettings = false
        withAnimation(IslandMotion.swipe) { launch(recorder.id, store: store) }
    }

    /// Hot key and the menu bar: open the island pinned (the pointer is elsewhere), or close it.
    func toggleOpen(store: AppStore) {
        if isOpen { close(store: store); return }
        setOpen(true, store: store)
        setPinned(true, store: store)
    }

    func close(store: AppStore) {
        if pinned { pinned = false }
        withAnimation(IslandMotion.close) { setOpen(false, store: store) }
    }

    // MARK: Layout

    func phase(in store: AppStore) -> Phase {
        if isRevealing { return .idle }
        if helipad?.isShown == true { return .helipad }
        if isOpen { return .open }
        if hud != nil { return .hud }
        if announcedActivity != nil { return .banner }
        if previewing, compactActivity != nil { return .preview }
        return compactActivity == nil ? .idle : .compact
    }

    func bodyHeight(for page: Page, in store: AppStore) -> CGFloat {
        switch page {
        case .overview:
            return min(geometry.availablePageHeight, IslandGeometry.overviewHeight(rowContents(overviewActivities)))
        case .launcher:
            let problem = deleteProblem == nil ? 0 : IslandGeometry.launcherProblem
            return min(geometry.availablePageHeight, IslandGeometry.launcherHeight(launcherTiles(in: store)) + problem)
        case .app(let id): return bodyHeight(for: store.allMiniApps.first { $0.id == id })
        }
    }

    /// The rows' contents for sizing, with the open row marked.
    func rowContents(_ rows: [Activity]) -> [IslandContent] {
        rows.map { row in
            var content = row.content
            content.panelHeight = row.id == expandedID ? panelHeight : 0
            return content
        }
    }

    /// An island app with no island page of its own: its main page is its page in the island.
    func usesMainPage(_ app: MiniAppDefinition) -> Bool {
        app.nativeApp == nil && app.runtimeWebManifest?.entry(for: .island) == nil && app.runtimeFolderPath != nil
    }

    func bodyHeight(for app: MiniAppDefinition?) -> CGFloat {
        guard let app else { return 0 }
        if let native = app.nativeApp {
            let limits = IslandGeometry.nativeHeight(native)
            let wanted = pageHeights[app.id] ?? limits.usual
            return min(geometry.availablePageHeight, limits.most, max(limits.least, wanted))
        }
        if usesMainPage(app) { return min(geometry.availablePageHeight, 440) }
        if app.runtimeWebManifest?.entry(for: .island) != nil {
            return min(geometry.availablePageHeight,
                       (pageHeights[app.id] ?? IslandGeometry.defaultPageHeight) + IslandGeometry.webPageVerticalInset * 2)
        }
        let content = activity(for: app.id)?.content
        if content?.style == .media { return IslandGeometry.mediaCardHeight - (content?.progress == nil ? 26 : 0) }
        return 64 + (content?.progress != nil ? 12 : 0) + (content?.actions.isEmpty == false ? 36 : 0)
    }

    func openMode(in store: AppStore) -> IslandOpenMode {
        IslandOpenMode(rawValue: store.settings.islandOpenMode ?? "") ?? .preview
    }

    func titleMode(in store: AppStore) -> IslandTitleMode {
        IslandTitleMode(rawValue: store.settings.islandTitleMode ?? "") ?? .short
    }

    static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    // MARK: Closed island

    /// The width of an activity's mark: its cover, else its icon.
    static func glyphWidth(_ content: IslandContent) -> CGFloat {
        content.image != nil ? compactArtworkSize(content) : 15
    }

    /// A cover (a song's) fills the ear; the icon of an app (Claude's) is only a little larger than a symbol.
    static func compactArtworkSize(_ content: IslandContent, strip: CGFloat = 40) -> CGFloat {
        min(content.style == .media ? IslandGeometry.compactArtwork : 18, strip - 5)
    }

    /// The width of an activity's value: the equalizer for media, else the ring and the text (live time or `trailing`).
    static func valueWidth(_ content: IslandContent, at now: Date = Date()) -> CGFloat {
        if content.style == .media { return IslandGeometry.equalizerWidth }
        let text = content.trailingText(at: now).map { textWidth($0, .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)) } ?? 0
        let ring: CGFloat = content.hasProgress ? 14 : 0
        return text + ring + (text > 0 && ring > 0 ? 5 : 0)
    }

    /// Each ear sized to what it holds, so the closed island is only as wide as its content and the two sides may differ:
    /// the activity's mark left of the camera, its value right of it.
    func compactEars(in store: AppStore) -> (left: CGFloat, right: CGFloat) {
        guard let content = compactActivity?.content else { return (IslandGeometry.earWidth, IslandGeometry.earWidth) }
        return ears(showing: content, in: store)
    }

    /// The ears for `content` as the closed island draws it now: with the Stop while a recording runs.
    func ears(showing content: IslandContent, in store: AppStore) -> (left: CGFloat, right: CGFloat) {
        Self.ears(for: content, stop: recordingActivity(in: store) != nil)
    }

    /// `stop`: the right ear also holds a recording's Stop, after the value.
    static func ears(for content: IslandContent, stop: Bool = false) -> (left: CGFloat, right: CGFloat) {
        let pad = IslandGeometry.earPadding, gap = IslandGeometry.notchGap
        let left = pad + Self.glyphWidth(content) + gap
        let value = Self.valueWidth(content)
        let button = stop ? IslandGeometry.recordingStop + (value > 0 ? IslandGeometry.chipSpacing : 0) : 0
        let right = gap + value + button + pad
        return (max(IslandGeometry.earWidth, ceil(left)), max(IslandGeometry.earWidth, ceil(right)))
    }

    /// Without a camera between the ears, the pill has room for the activity's name there.
    func compactTitle(for content: IslandContent, in store: AppStore) -> (text: String, width: CGFloat)? {
        guard geometry.floating, let most = titleMode(in: store).maxWidth else { return nil }
        let text = content.title.split(separator: "·").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? content.title
        guard !text.isEmpty else { return nil }
        let width = Self.textWidth(text, .systemFont(ofSize: 11.5, weight: .semibold)) + 2
        return (text, min(width, max(most, 130)))
    }

    /// The closed island showing `content`.
    func compactSize(for content: IslandContent, in store: AppStore) -> CGSize {
        let ears = ears(showing: content, in: store)
        guard geometry.floating else { return CGSize(width: geometry.notch.width + ears.left + ears.right, height: geometry.stripHeight) }
        let middle = compactTitle(for: content, in: store)?.width ?? 14
        return CGSize(width: ears.left + middle + ears.right, height: geometry.stripHeight)
    }

    /// Each ear of the preview: the closed island's wider ear, a little wider, so the island grows mostly downwards.
    func previewEar(in store: AppStore) -> CGFloat {
        let ears = compactEars(in: store)
        return max(ears.left, ears.right) + IslandGeometry.previewGrow
    }

    /// How far the island's centre sits right of the notch's centre: the notch island's ears may differ in width.
    func centerShift(in store: AppStore) -> CGFloat {
        guard geometry.hasNotch, phase(in: store) == .compact else { return 0 }
        let ears = compactEars(in: store)
        return (ears.right - ears.left) / 2
    }

    /// The island on screen, for the pointer.
    func islandRect(in store: AppStore) -> NSRect {
        geometry.screenRect(for: size(in: store)).offsetBy(dx: centerShift(in: store), dy: 0)
    }

    /// The open island's width: the size the user dragged it to, else the normal one.
    func openWidth(in store: AppStore) -> CGFloat {
        userSize.map { max($0.width, geometry.expandedWidth) } ?? geometry.expandedWidth
    }

    /// The open island's size when nobody dragged it.
    func normalOpenSize(in store: AppStore) -> CGSize {
        if showingSettings && settingsExpanded {
            let width = min(geometry.widestWidth, max(geometry.expandedWidth, IslandGeometry.moreSettingsWidth))
            let body = min(geometry.availablePageHeight, IslandGeometry.moreSettingsHeight)
            return CGSize(width: width, height: geometry.headerHeight + body + IslandGeometry.grabberRoom)
        }
        let requested = showingSettings ? IslandGeometry.settingsHeight : bodyHeight(for: displayedPage(in: store), in: store)
        let banner = openSessionBanner == nil ? 0 : IslandGeometry.bannerHeight
        let body = min(geometry.availablePageHeight, requested + banner)
        return CGSize(width: geometry.expandedWidth, height: geometry.headerHeight + body + IslandGeometry.grabberRoom)
    }

    /// A finished or waiting session announced while the island is open: shown above the page.
    var openSessionBanner: Activity? {
        guard isOpen, !showingSettings, route != .overview, let announcedActivity,
              announcedActivity.content.sessionDestination != nil else { return nil }
        return announcedActivity
    }

    /// The height of a web page in the open island.
    func webPageHeight(for appID: UUID, in store: AppStore) -> CGFloat {
        if let userSize {
            let banner = openSessionBanner == nil ? 0 : IslandGeometry.bannerHeight
            return max(60, userSize.height - geometry.headerHeight - banner - IslandGeometry.webPageVerticalInset * 2 - IslandGeometry.grabberRoom)
        }
        return min(geometry.availablePageHeight - IslandGeometry.webPageVerticalInset * 2,
                   pageHeights[appID] ?? IslandGeometry.defaultPageHeight)
    }

    func size(in store: AppStore) -> CGSize {
        let notch = geometry.notch, strip = geometry.stripHeight
        switch phase(in: store) {
        case .idle:
            let idle = geometry.idleSize
            guard idleHover, !isRevealing else { return idle }
            if geometry.floating { return IslandGeometry.floatingIdleHover }
            return CGSize(width: idle.width + IslandGeometry.idleHoverGrow.width, height: idle.height + IslandGeometry.idleHoverGrow.height)
        case .compact:
            guard let content = compactActivity?.content else { return geometry.idleSize }
            return compactSize(for: content, in: store)
        case .hud:
            return CGSize(width: notch.width + hudEar * 2 + (geometry.floating ? 14 : 0), height: strip)
        case .preview:
            if geometry.floating {
                let base = compactActivity.map { compactSize(for: $0.content, in: store).width } ?? 0
                return CGSize(width: max(base + 20, IslandGeometry.floatingPreviewWidth), height: strip + IslandGeometry.previewLine + 4)
            }
            let ear = previewEar(in: store)
            return CGSize(width: notch.width + ear * 2, height: strip + IslandGeometry.previewLine)
        case .banner:
            return bannerSize
        case .helipad:
            return helipadSize
        case .open:
            let normal = normalOpenSize(in: store)
            guard let userSize else { return normal }
            return CGSize(width: max(userSize.width, normal.width), height: min(userSize.height, geometry.tallestHeight))
        }
    }

    var isRevealing: Bool { revealUntil.map { $0 > Date() } ?? false }

    /// The menu bar strip the island hides right now: the notch (or the floating pill), plus the ears while they show.
    func coveredStrip(in store: AppStore) -> (notch: NSRect?, ears: NSRect?) {
        let showing = IslandController.shared.isShowing && !isRevealing
        let notch = geometry.hasNotch ? geometry.screenRect(for: geometry.notch)
            : showing ? geometry.screenRect(for: geometry.idleSize) : nil
        guard showing, phase(in: store) != .idle else { return (notch, nil) }
        let rect = islandRect(in: store)
        return (notch, NSRect(x: rect.minX, y: geometry.screenFrame.maxY - geometry.notch.height, width: rect.width, height: geometry.notch.height))
    }

    /// Hides the island for a few seconds so `item` can be clicked, and clicks it when the app has Accessibility access.
    func reveal(_ item: CoveredMenuBarItem, store: AppStore) {
        let until = Date().addingTimeInterval(6)
        withAnimation(IslandMotion.close) {
            pinned = false
            setOpen(false, store: store)
            revealUntil = until
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            _ = CoveredMenuBarItems.press(item)
            try? await Task.sleep(nanoseconds: 5_750_000_000)
            if revealUntil == until { withAnimation(IslandMotion.close) { revealUntil = nil } }
        }
    }

    /// Opens the Media app on something just saved, its preview up; without that app in the island, in Finder.
    func showOnShelf(_ id: String, store: AppStore, shelf: ShelfStore = .shared) {
        guard let kept = shelf.items.first(where: { $0.id == id }), let item = shelf.entry(for: kept) else { return }
        let actions = IslandKeptActions(service: self, store: store, shelf: shelf)
        guard let app = app(.files, in: store) else { return actions.reveal(item) }
        openApp(app.id, store: store, temporarily: true)
        actions.show(item)
    }

    // MARK: Preview

    /// The kept picture or video open over the page it was clicked on; nil shows the page.
    @Published private(set) var preview: IslandPreview?
    private var sizeBeforePreview: CGSize?

    /// Shows a preview inside the open island, which grows to hold it.
    func showPreview(_ shown: IslandPreview, store: AppStore) {
        guard isOpen else { return }
        if preview == nil { sizeBeforePreview = userSize }
        preview = shown
        // The island changes size under the pointer: it stays until the pointer has been on it again.
        waitsForPointer = true
        let wanted = geometry.previewSize(for: shown.pixels)
        let least = sizeBeforePreview ?? normalOpenSize(in: store)
        setUserSize(CGSize(width: max(wanted.width, least.width), height: max(wanted.height, least.height)))
    }

    /// Back to the page, at the size it had.
    func closePreview() {
        guard preview != nil else { return }
        waitsForPointer = isOpen
        setUserSize(sizeBeforePreview)
        forgetPreview()
    }

    /// The page or the island is gone: nothing to go back to.
    private func forgetPreview() {
        if preview != nil { preview = nil }
        sizeBeforePreview = nil
    }

    // MARK: Pin and size

    /// The open island is kept open, whatever the pointer does, until the pin is taken off.
    @Published private(set) var pinned = false

    /// `closing`: an island whose pin comes off while the pointer is elsewhere closes at once.
    func setPinned(_ value: Bool, store: AppStore, closing: Bool = true) {
        guard value != pinned else { return }
        if value { stopAnnouncing() }
        pinned = value
        if !value {
            pinReleasesOnLeave = false
            pinPointerSeen = false
        }
        if value { setOpen(true, store: store) } else if closing { IslandController.shared.closeIfOutside(store: store) }
    }

    /// The size the user dragged the open island to; nil is the normal size.
    @Published private(set) var userSize: CGSize?
    /// An edge or an empty spot of the island is being dragged: it follows the pointer without springs.
    @Published private(set) var resizing = false
    /// The magnet holds the dragged island at its normal size.
    @Published private(set) var magnetHeld = false
    /// This change of size is the magnet taking hold: it clicks into place with a spring.
    private(set) var justSnapped = false
    private var resizeStart = CGSize.zero

    private func setUserSize(_ size: CGSize?) {
        guard size != userSize else { return }
        let wasBig = userSize != nil
        userSize = size
        if wasBig != (size != nil) { SurfacePages.emitAll(type: "view", data: ["zone": "island", "big": size != nil]) }
    }

    /// A drag of the open island starts. Dragging only changes the size: the pin is the button's and the double
    /// click's.
    func beginResize(store: AppStore) {
        guard isOpen else { return }
        resizeStart = size(in: store)
        resizing = true
        magnetHeld = userSize == nil
        justSnapped = false
    }

    /// `change` is how much larger than at the start of the drag the pointer asks for (`IslandResizeEdge.change`).
    func drag(change: CGSize, store: AppStore) {
        guard resizing else { return }
        let normal = normalOpenSize(in: store)
        let wanted = CGSize(width: resizeStart.width + change.width, height: resizeStart.height + change.height)
        let next = geometry.resized(wanted, normal: normal)
        let held = next == nil
        // Taking hold and letting go are felt on the trackpad.
        if held != magnetHeld {
            NSHapticFeedbackManager.defaultPerformer.perform(held ? .levelChange : .alignment, performanceTime: .now)
        }
        justSnapped = held && !magnetHeld
        magnetHeld = held
        if justSnapped { withAnimation(IslandMotion.snap) { setUserSize(next) } } else { setUserSize(next) }
    }

    func endResize(store: AppStore) {
        guard resizing else { return }
        resizing = false
        magnetHeld = false
        justSnapped = false
        // The drag may end just off the island: it does not close under the hand that sized it.
        waitsForPointer = true
        // Let go close to normal, and the magnet takes it the rest of the way.
        if let userSize, IslandGeometry.stretch(userSize, from: normalOpenSize(in: store)) < IslandGeometry.release {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            withAnimation(IslandMotion.snap) { setUserSize(nil) }
        }
    }

    /// Whether the open island waits for a click outside instead of closing as the pointer leaves it: it is pinned, shows
    /// the settings, holds a reply being written, or is opened by a click.
    func staysWhenPointerLeaves(in store: AppStore) -> Bool {
        pinned || showingSettings || expandedID != nil || editing || waitsForPointer || !openMode(in: store).closesOnLeave
    }

    /// The island was just resized while the pointer may be off it: it stays until the pointer has come back, or a
    /// click outside.
    var waitsForPointer = false

    /// A text field of a page has the keyboard: the island waits while it is typed in.
    @Published var editing = false

    /// A pin holds the island against clicks elsewhere too; the settings never do.
    var closesOnOutsideClick: Bool { showingSettings || !pinned }

    /// Back to the normal size (a pinch inwards).
    func resetSize() { setUserSize(nil) }

    /// A double click on an empty spot or an edge of the open island. On an island dragged larger it brings back the
    /// normal open size and takes the pin off; otherwise it pins the island or lets it go. The island stays open either
    /// way. The settings keep their own pin, so there it only restores the size.
    func doubleClick(store: AppStore) {
        guard isOpen else { return }
        IslandMotion.tap()
        waitsForPointer = true
        withAnimation(IslandMotion.snap) {
            let big = bigView
            setUserSize(nil)
            guard !showingSettings else { return }
            setPinned(big ? false : !pinned, store: store, closing: false)
        }
    }

    /// Whether the island is larger than normal.
    var bigView: Bool { userSize != nil }

    /// A large size at once (a pinch outwards), or back to normal.
    func setBig(_ value: Bool, store: AppStore) {
        guard value != bigView else { return }
        if value {
            guard isOpen else { return }
            waitsForPointer = true
            setUserSize(geometry.resized(CGSize(width: 780, height: 640), normal: normalOpenSize(in: store)))
        } else {
            setUserSize(nil)
        }
    }

    func setOpen(_ open: Bool, store: AppStore, at page: Page? = nil) {
        guard open != isOpen else {
            if open, let page { select(page, store: store) }
            return
        }
        if open {
            guard !isRevealing else { return }
            resetHoverLight()
            route = page ?? nextOpenPage ?? reopenPage(in: store)
            nextOpenPage = nil
            launcherBackPage = nil
            if let id = route.appID { markLaunched(id, in: store) }
            appBackPage = route == .launcher || overviewActivities.isEmpty ? .launcher : .overview
        }
        isOpen = open
        if open {
            IslandMotion.tap()
            stopAnnouncing()
            hudTask?.cancel()
            hud = nil
        } else {
            showingSettings = false
            expandedID = nil
            deleteProblem = nil
            showsHiddenApps = false
            editing = false
            waitsForPointer = false
            resizing = false
            magnetHeld = false
            pinned = false
            forgetPreview()
            setUserSize(nil)
        }
        previewing = false
        idleHover = false
        // The closed island shows the app it was closed on, while that runs something.
        if !open { leftAppID = route.appID }
        if !open, let id = route.appID { unhide(id) }
        if let id = route.appID {
            if !open { selectedAppID = id }
            SurfacePages.emit(appID: id, type: open ? "open" : "close", data: ["zone": SurfaceZone.island.rawValue])
        }
        if !open { lastPage = route }
    }

    func refreshGeometry() {
        let settings = AppStore.shared.settings
        let current = IslandGeometry.current(display: settings.islandDisplay, offsetX: settings.islandOffsetX)
        if current != geometry { geometry = current }
    }
}

extension IslandService {
    /// The area that counts as "on the island" for opening and staying open. It reaches the screen's top edge: a fast
    /// move up stops at the very last row of pixels, above a floating pill.
    func hoverRect(in store: AppStore) -> NSRect {
        let rect = islandRect(in: store)
        let top = geometry.screenFrame.maxY
        guard isOpen || previewing else {
            return NSRect(x: rect.minX - 4, y: rect.minY - 4, width: rect.width + 8, height: top - rect.minY + 6)
        }
        let side = IslandGeometry.keepOpenMargin, below = IslandGeometry.keepOpenMarginBelow
        return NSRect(x: rect.minX - side, y: rect.minY - below, width: rect.width + side * 2, height: top - rect.minY + below + 2)
    }

    /// The visible shape plus a small margin: where the panel takes clicks.
    func pointerHitRect(in store: AppStore) -> NSRect {
        let rect = islandRect(in: store)
        return NSRect(x: rect.minX - 6, y: rect.minY - 6, width: rect.width + 12, height: geometry.screenFrame.maxY - rect.minY + 8)
    }

    func capturesPointer(at point: NSPoint, in store: AppStore) -> Bool {
        !isRevealing && pointerHitRect(in: store).contains(point)
    }

    /// A pin on an island that is no longer open means nothing.
    func dropPinIfEmpty() {
        if pinned && !isOpen { pinned = false }
    }
}

/// The borderless panel that holds the island. It covers the area the island can grow into and lets clicks through
/// everywhere except the island itself, which it finds by watching the pointer.
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Becomes the key window as a click arrives, then handles that same click: no click is spent on focusing.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
        super.sendEvent(event)
    }
}

/// The island's content. The first click lands on the control under the pointer: the island opens on hover, so a click
/// that only focused it would feel broken. It is also where files dropped on the landing pad arrive.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var dropService: IslandService?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let window, let service = dropService, !IslandController.shared.isDraggingFromShelf,
              service.acceptsShelfDrop(at: window.convertPoint(toScreen: sender.draggingLocation)),
              !IslandDropPasteboard.items(from: sender.draggingPasteboard).isEmpty else { return [] }
        if sender.draggingSourceOperationMask.contains(.copy) { return .copy }
        if sender.draggingSourceOperationMask.contains(.link) { return .link }
        if sender.draggingSourceOperationMask.contains(.generic) { return .generic }
        return []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !dropOperation(sender).isEmpty }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !dropOperation(sender).isEmpty else { return false }
        let items = IslandDropPasteboard.items(from: sender.draggingPasteboard, includeBytes: true)
        guard !items.isEmpty else { return false }
        let target = window.map { dropService?.dropTargetID(at: $0.convertPoint(toScreen: sender.draggingLocation)) } ?? nil
        dropService?.land(items, on: target)
        return true
    }
}

@MainActor
final class IslandController {
    static let shared = IslandController()

    private var panel: IslandPanel?
    private let alarmCue = IslandAlarmCue()

    func playWaveChime() { alarmCue.playChime() }

    /// Something opened the island by itself (an alarm): its buttons take clicks before the pointer arrives.
    func acceptPointer() { panel?.ignoresMouseEvents = false }
    /// The island is on screen (it may still be only the notch).
    var isShowing: Bool { panel != nil }
    var panelWindow: NSWindow? { panel }
    private var monitors: [Any] = []
    private var observers: [AnyCancellable] = []
    private var pendingToggle: Task<Void, Never>?
    private var storeObserver: AnyCancellable?
    /// A menu opened from the island (covered menu bar items) is showing; the pointer is on it, outside the island.
    private var menuOpen = false
    private let service = IslandService.shared

    private init() {}

    /// Starts the island and keeps it in step with the setting and the installed apps.
    func install(store: AppStore) {
        sync(store: store)
        storeObserver = store.$settings.combineLatest(store.$runtimeWebApps, RivalNotchPanels.shared.$running)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.sync(store: store) } }
    }

    /// Shows or hides the island to match the setting. Safe to call again whenever settings or apps change.
    func sync(store: AppStore) {
        service.prune(in: store)
        // Off in Settings, or giving way to another notch app that runs: the apps keep running, only the drawing stops.
        let enabled = (store.settings.islandEnabled ?? true) && !RivalNotchPanels.shared.isYielding(in: store)
        if enabled, panel == nil { start(store: store) }
        if !enabled, panel != nil { stop() }
        if enabled, let panel {
            service.refreshGeometry()
            if panel.frame != service.geometry.windowFrame { panel.setFrame(service.geometry.windowFrame, display: true) }
            alarmCue.refresh(service: service)
        }
        NowPlayingService.shared.sync(store: store)
    }

    private func start(store: AppStore) {
        service.refreshGeometry()
        let panel = IslandPanel(contentRect: service.geometry.windowFrame,
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        // Above the menu bar, which the island overlaps.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let hosting = IslandHostingView(rootView: IslandView(store: store, service: service))
        hosting.sizingOptions = []
        hosting.dropService = service
        hosting.registerForDraggedTypes(IslandDropPasteboard.types)
        panel.contentView = hosting
        panel.setFrame(service.geometry.windowFrame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        alarmCue.install(service: service)

        let handler: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved(store: store) } }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: handler) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { event in handler(event); return event }) {
            monitors.append(local)
        }
        // A transparent panel can miss global move events, or start under a stationary pointer: the pointer is checked
        // on a slow beat too, without swallowing clicks outside the island.
        var lastPointer = NSEvent.mouseLocation
        observers.append(Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                let point = NSEvent.mouseLocation
                IslandPointer.shared.track(point)
                let moved = point != lastPointer
                let staleCapture = panel.ignoresMouseEvents == self.service.capturesPointer(at: point, in: store)
                guard moved || staleCapture else { return }
                lastPointer = point
                self.pointerMoved(store: store, allowHover: moved)
            } })
        // Pinch on the open island makes it larger; a pinch inwards, or a two-finger double tap, brings it back.
        if let pinch = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.magnified(event, store: store) == true } ? nil : event
        }) { monitors.append(pinch) }
        // A pinch the system sends to another app's window (the island is not the key window, the pointer is on it): the
        // global monitor sees it, so the gesture works there too. It cannot consume the event.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.magnify, .smartMagnify], handler: { [weak self] event in
            MainActor.assumeIsolated { _ = self?.magnified(event, store: store) }
        }) { monitors.append(global) }
        let outside: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.outsideClick(store: store) } }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: outside) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { event in outside(event); return event }) {
            monitors.append(local)
        }
        // A press starts no drag yet: remember the drag pasteboard, so a drag that begins after it can be told apart.
        // A release ends whatever was carried.
        let press: (NSEvent) -> Void = { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type == .leftMouseDown { self.dragBaseline = NSPasteboard(name: .drag).changeCount }
                else { self.endResize(); self.releaseCarry() }
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: press) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { event in press(event); return event }) {
            monitors.append(local)
        }
        // Another app coming forward, or a file picker or alert opening, means the user is going elsewhere: the island
        // tucks away at once, so it never covers what they opened (Finder, Claude, the browser, a dialog).
        observers.append(NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in MainActor.assumeIsolated {
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                self?.tuckAway(store: store)
            } })
        observers.append(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] note in MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, window is NSSavePanel || window == NSApp.modalWindow else { return }
                self?.tuckAway(store: store)
            } })
        if let swipes = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event, store: store) == true ? nil : event }
        }) {
            monitors.append(swipes)
        }
        if let keyboard = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.keyCode == 53, event.window === self.panel, self.service.isOpen, !self.menuOpen else { return event }
                if self.service.showingSettings { withAnimation(IslandMotion.swipe) { self.service.showingSettings = false } }
                else if self.service.preview != nil { withAnimation(IslandMotion.zoom) { self.service.closePreview() } }
                else { self.close(store: store) }
                return nil
            }
        }) {
            monitors.append(keyboard)
        }
        observers.append(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return }
                self.alarmCue.refresh(service: self.service)
            } })
        // While a wave travels or the edge light is on, they step aside for a full screen window that appears.
        observers.append(Timer.publish(every: 0.75, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self, self.service.hasLitActivity || self.service.waveArrival != nil else { return }
                self.alarmCue.refresh(service: self.service)
            } })
        observers.append(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.menuOpen = true } })
        observers.append(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.menuOpen = false; self?.pointerMoved(store: store) } })
        observers.append(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.service.refreshGeometry()
                    self.panel?.setFrame(self.service.geometry.windowFrame, display: true)
                    self.alarmCue.refresh(service: self.service)
                }
            })
        pointerMoved(store: store)
    }

    private func stop() {
        service.resetHoverLight()
        alarmCue.hide()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers = []
        pendingToggle?.cancel()
        pendingToggle = nil
        endResize()
        releaseCarry()
        service.endCarry()
        service.close(store: .shared)
        returnFocus()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private var swipeTravel: CGFloat = 0
    private var swipeFired = false
    private enum SwipeAxis { case horizontal, vertical }
    private var swipeAxis: SwipeAxis?
    private var lastWheelSwitch = Date.distantPast

    private var swipeDownTravel: CGFloat = 0
    /// Something under the pointer scrolls the way this gesture goes (a list that is not at its end), so the gesture is
    /// its own and does not open the apps. Nil until known: a web page answers a moment after it is asked.
    private var swipeContentScrolls: Bool?
    /// Counts vertical gestures, so a page's late answer is not taken for the next one.
    private var swipeGesture = 0
    private var lastWheelScroll = Date.distantPast

    /// A sideways two-finger swipe over the open island moves between the apps list and what runs, one page per gesture.
    /// A downward swipe anywhere on the island opens the apps list, and a swipe down (or up) there goes back. Content
    /// that can scroll that way keeps the swipe, unless it starts in the header. Over the settings a swipe sideways or
    /// up closes them. Returns true when the event was used.
    private func handleScroll(_ event: NSEvent, store: AppStore) -> Bool {
        guard let panel, event.window === panel, service.isOpen, !service.resizing else { return false }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let fromTop = panel.frame.height - event.locationInWindow.y - service.geometry.topInset
        let inHeader = fromTop <= service.geometry.headerHeight
        let page = service.displayedPage(in: store)
        // Pinned on an app: the swipe belongs to that app (Try-on flips its pictures), it never changes the page.
        if service.pinned, !service.showingSettings, page != .launcher { return false }
        guard event.hasPreciseScrollingDeltas else {
            if abs(dy) > abs(dx) { return handleWheel(event, inHeader: inHeader, store: store) }
            // A mouse wheel turned sideways (or with Shift): one page per notch, with a short pause between switches.
            guard abs(dx) > 0, Date().timeIntervalSince(lastWheelSwitch) > 0.35 else { return false }
            lastWheelSwitch = Date()
            if service.showingSettings { closeSettings() } else { switchPage(dx < 0 ? 1 : -1, store: store) }
            return true
        }
        if event.phase == .began || event.phase == .mayBegin {
            swipeTravel = 0
            swipeDownTravel = 0
            swipeFired = false
            swipeAxis = nil
            swipeContentScrolls = nil
            swipeGesture += 1
        }
        // The momentum after a swipe belongs to that swipe: used if it was ours, left to the page if not.
        if !event.momentumPhase.isEmpty { return swipeAxis == .horizontal ? true : swipeFired }
        if event.phase == .ended || event.phase == .cancelled { settleDrag() }
        guard event.phase == .began || event.phase == .changed else { return swipeAxis == .horizontal }
        // The first clear movement decides: a mostly vertical gesture scrolls the page.
        if swipeAxis == nil, max(abs(dx), abs(dy)) > 2 {
            // An open reply takes sideways swipes itself.
            let ownsSideways = !inHeader && service.replyOpen && !service.showingSettings
            swipeAxis = abs(dx) > abs(dy) * 1.2 && !ownsSideways ? .horizontal : .vertical
            // Asked once, as the gesture starts: a list scrolled to its end does not hand the same swipe on.
            if swipeAxis == .vertical, page != .launcher || service.showingSettings, !inHeader {
                let gesture = swipeGesture
                contentCanScroll(event) { [weak self] scrolls in
                    guard let self, self.swipeGesture == gesture else { return }
                    self.swipeContentScrolls = scrolls
                }
            }
        }
        if swipeAxis == .vertical {
            // Finger direction, whatever the natural scrolling setting is: positive is down.
            swipeDownTravel += event.isDirectionInvertedFromDevice ? dy : -dy
            if service.showingSettings {
                if !swipeFired, swipeDownTravel < -36, inHeader || swipeContentScrolls == false {
                    swipeFired = true
                    closeSettings()
                }
                return swipeFired
            }
            if page == .launcher {
                // Down (as it came) or up on the apps list: back to where it was opened from, wherever the pointer is.
                if !swipeFired, swipeDownTravel > 48 || swipeDownTravel < -36, !service.swipePages(in: store).isEmpty {
                    swipeFired = true
                    withAnimation(IslandMotion.swipe) { service.leaveLauncher(store: store) }
                }
                return swipeFired
            }
            if !swipeFired, swipeDownTravel > 48, inHeader || swipeContentScrolls == false {
                swipeFired = true
                withAnimation(IslandMotion.swipe) { service.select(.launcher, store: store) }
            }
            return swipeFired
        }
        if swipeAxis == .horizontal, service.showingSettings {
            swipeTravel += event.isDirectionInvertedFromDevice ? dx : -dx
            if !swipeFired, abs(swipeTravel) > 30 {
                swipeFired = true
                closeSettings()
            }
            return true
        }
        guard swipeAxis == .horizontal, !service.swipePages(in: store).isEmpty else { return false }
        // Finger direction, whatever the natural scrolling setting is.
        swipeTravel += event.isDirectionInvertedFromDevice ? dx : -dx
        // The pages follow the fingers with resistance until the switch fires.
        if !swipeFired { service.dragOffset = max(-48, min(48, swipeTravel * 0.45)) }
        if !swipeFired, abs(swipeTravel) > 30 {
            swipeFired = true
            settleDrag()
            // Fingers moving left bring the next page in from the right.
            switchPage(swipeTravel < 0 ? 1 : -1, store: store)
        }
        return true
    }

    /// A mouse wheel turned up or down. Down opens the apps list and down or up leaves it, as a swipe does; only the
    /// first notch of a turn counts, so scrolling a list to its end does not carry on into the apps.
    private func handleWheel(_ event: NSEvent, inHeader: Bool, store: AppStore) -> Bool {
        let now = Date()
        let fresh = now.timeIntervalSince(lastWheelScroll) > 0.35
        lastWheelScroll = now
        guard fresh, event.scrollingDeltaY != 0, now.timeIntervalSince(lastWheelSwitch) > 0.35 else { return false }
        let down = (event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY) > 0
        let page = service.displayedPage(in: store)
        if service.showingSettings {
            guard !down else { return false }
            var used = false
            let close = { [weak self] in
                guard let self, self.service.showingSettings else { return }
                self.lastWheelSwitch = Date()
                self.closeSettings()
                used = true
            }
            if inHeader { close() } else { contentCanScroll(event) { if !$0 { close() } } }
            return used
        }
        if page == .launcher {
            guard !service.swipePages(in: store).isEmpty else { return false }
            lastWheelSwitch = now
            withAnimation(IslandMotion.swipe) { service.leaveLauncher(store: store) }
            return true
        }
        guard down else { return false }
        var used = false
        let open = { [weak self] in
            guard let self, self.service.isOpen, self.service.displayedPage(in: store) == page else { return }
            self.lastWheelSwitch = Date()
            withAnimation(IslandMotion.swipe) { self.service.select(.launcher, store: store) }
            used = true
        }
        if inHeader { open() } else { contentCanScroll(event) { if !$0 { open() } } }
        // A web page answers later; it keeps this notch, which it cannot scroll with anyway.
        return used
    }

    /// Whether the content under the pointer can scroll the way this event moves it: a native scroll view answers at
    /// once, a web page a moment later.
    private func contentCanScroll(_ event: NSEvent, answer: @escaping @MainActor (Bool) -> Void) {
        guard let root = panel?.contentView else { return answer(false) }
        let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        // A positive delta moves the content down, towards its top.
        IslandScrollProbe.canScroll(from: hit, at: event.locationInWindow, towardTop: event.scrollingDeltaY > 0, answer: answer)
    }

    /// Back from the settings to the page under them. The island shrinks with it, maybe from under the pointer: it
    /// stays open.
    private func closeSettings() {
        service.waitsForPointer = true
        withAnimation(IslandMotion.swipe) { service.showingSettings = false }
    }

    private func settleDrag() {
        guard service.dragOffset != 0 else { return }
        withAnimation(IslandMotion.swipe) { service.dragOffset = 0 }
    }

    private func switchPage(_ delta: Int, store: AppStore) {
        withAnimation(IslandMotion.swipe) { service.step(delta, store: store) }
    }

    /// After the pin comes off: the island closes at once when the pointer is not on it.
    func closeIfOutside(store: AppStore) {
        guard let panel, service.isOpen, !menuOpen, service.expandedID == nil, !service.showingSettings, !service.editing,
              !service.resizing else { return }
        guard !contains(NSEvent.mouseLocation, store: store) else { return }
        withAnimation(IslandMotion.close) { service.setOpen(false, store: store) }
        panel.ignoresMouseEvents = true
        returnFocus()
    }

    /// Closes the open island because something else is in front now; a pinned island stays as the user left it.
    func tuckAway(store: AppStore) {
        guard service.isOpen, !service.pinned else { return }
        close(store: store)
    }

    func close(store: AppStore) {
        guard service.isOpen else { return }
        pendingToggle?.cancel()
        pendingToggle = nil
        service.close(store: store)
        panel?.ignoresMouseEvents = true
        returnFocus()
    }

    /// Over the island's shape. Once it is open or previewing, a margin around it (more below) still counts, so the
    /// pointer can drift off the edge a little without closing it.
    private func contains(_ point: NSPoint, store: AppStore) -> Bool {
        service.hoverRect(in: store).contains(point)
    }

    // MARK: Resizing by dragging

    private var resizeSession: (edge: IslandResizeEdge, start: NSPoint)?

    /// A drag that began at `start` (screen coordinates) resizes the island until the button is released. Edges, empty
    /// spots of the island and empty spots of web pages all come here.
    func startResize(_ edge: IslandResizeEdge, from start: NSPoint, store: AppStore = .shared, fromPage: Bool = false) {
        guard resizeSession == nil, service.isOpen, !isDraggingFromShelf, service.helipad == nil else { return }
        // A drag on a file tile or a text field is theirs, not the island's.
        if edge == .body, !fromPage, let panel, let view = panel.contentView?.hitTest(panel.convertPoint(fromScreen: start)),
           Self.keepsDrags(view) { return }
        service.beginResize(store: store)
        guard service.resizing else { return }
        resizeSession = (edge, start)
        updateResize(store: store)
    }

    private static func keepsDrags(_ view: NSView) -> Bool {
        sequence(first: view, next: \.superview).contains { $0 is IslandMediaDragView || $0 is AVPlayerView || $0 is NSTextView || $0 is NSTextField || $0 is WKWebView }
    }

    private func updateResize(store: AppStore) {
        guard let session = resizeSession else { return }
        let center = service.geometry.screenFrame.midX + service.geometry.offsetX
        let growth = session.edge.growth(from: session.start, to: NSEvent.mouseLocation, center: center)
        service.drag(change: session.edge.change(growth), store: store)
    }

    func endResize() {
        guard resizeSession != nil else { return }
        resizeSession = nil
        service.endResize(store: .shared)
    }

    // MARK: A file carried towards the island

    /// The drag pasteboard's count when the button went down; a higher count means a drag began after the press.
    private var dragBaseline = NSPasteboard(name: .drag).changeCount
    /// Nil when no drag was read yet, empty when it carries nothing to keep.
    private var carriedItems: [IslandDropItem]?
    private var carryWatch: Task<Void, Never>?
    /// The island's own shelf is dragging a file out: it must not land back on the pad.
    var isDraggingFromShelf = false

    /// Called on every pointer move. True while a pad is out: the rest of the hover logic stays quiet meanwhile.
    private func trackCarry(at point: NSPoint) -> Bool {
        guard let panel, !service.resizing else { return false }
        if case .some(let stage) = service.helipad?.stage, stage != .approaching {
            // Landing or showing the result: keep the pointer over the pad.
            panel.ignoresMouseEvents = !service.fullPadRect.contains(point)
            return true
        }
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            let awaitingDrop = service.helipad?.armed == true
            releaseCarry()
            return awaitingDrop
        }
        let board = NSPasteboard(name: .drag)
        if board.changeCount != dragBaseline {
            dragBaseline = board.changeCount
            carriedItems = isDraggingFromShelf || !service.shelfEnabled(in: .shared) ? [] : IslandDropPasteboard.items(from: board)
        }
        guard let items = carriedItems, !items.isEmpty, !service.isRevealing else { return false }
        watchCarry()
        service.carry(items, to: point)
        guard service.helipad?.isShown == true else { return false }
        pendingToggle?.cancel()
        pendingToggle = nil
        // The panel takes the pointer only over the pad, so a drop elsewhere still reaches the app below.
        panel.ignoresMouseEvents = !service.acceptsShelfDrop(at: point)
        return true
    }

    /// Some drags end without a release reaching the monitor (a drop that the source app swallows): check the button.
    private func watchCarry() {
        guard carryWatch == nil else { return }
        carryWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, !Task.isCancelled else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    self.releaseCarry()
                    return
                }
            }
        }
    }

    private func releaseCarry() {
        carryWatch?.cancel()
        carryWatch = nil
        carriedItems = nil
        dragBaseline = NSPasteboard(name: .drag).changeCount
        // A drop on the pad moves it on to landing; anything else folds the pad away. The release can reach the monitor
        // before the drop reaches the pad, so an armed pad waits a moment for it instead of folding and coming back.
        guard let helipad = service.helipad, helipad.stage == .approaching else { return }
        let wait: UInt64 = helipad.armed ? 400_000_000 : 0
        Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            guard let self, self.carriedItems == nil, self.service.helipad?.stage == .approaching else { return }
            self.service.endCarry()
            if let panel = self.panel {
                panel.ignoresMouseEvents = !self.service.capturesPointer(at: NSEvent.mouseLocation, in: .shared)
            }
        }
    }

    // MARK: Pointer

    private func pointerMoved(store: AppStore, allowHover: Bool = true) {
        guard let panel else { return }
        service.dropPinIfEmpty()
        let point = NSEvent.mouseLocation
        IslandPointer.shared.track(point)
        // While the island is dragged it follows the pointer; nothing else reacts.
        if resizeSession != nil {
            panel.ignoresMouseEvents = false
            if NSEvent.pressedMouseButtons & 1 == 0 { endResize() } else { updateResize(store: store) }
            return
        }
        if trackCarry(at: point) { return }
        service.updateHoverLight(at: point, in: store, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let inside = contains(point, store: store)
        if inside { service.waitsForPointer = false }
        // A pin that was only meant to show something: it ends when the pointer has been on the island and left it.
        if service.pinReleasesOnLeave, service.pinned {
            if inside { service.pinPointerSeen = true }
            else if service.pinPointerSeen, NSEvent.pressedMouseButtons & 1 == 0 { service.setPinned(false, store: store) }
        }
        let hasContent = !service.isRevealing
        panel.ignoresMouseEvents = !service.capturesPointer(at: point, in: store)
        guard allowHover else { return }
        // Preview mode: resting on the closed island shows the preview; leaving the island ends it.
        if service.openMode(in: store) == .preview, !service.isOpen {
            // The preview goes the moment the pointer leaves; only the full island waits a moment (Closes).
            service.setPreviewing(inside && hasContent)
        }
        service.setIdleHover(inside && hasContent && !service.isOpen && service.phase(in: store) == .idle)

        // Hovering, hover effects and the pointer only work in the key window, so the open island takes key status (the
        // app in front stays in front). Moving away gives the keyboard back.
        // Not while its menu is open over it: a menu that lost the keyboard would spend the press on getting it back.
        if service.pointerHitRect(in: store).contains(point) && hasContent && service.isOpen && !IslandMenuPanel.shared.isShown {
            takeFocus()
        }
        if inside && hasContent && !service.isOpen {
            // Click mode opens from the island's own tap; hover modes wait the mode's delay. A held button is a drag.
            if NSEvent.pressedMouseButtons == 0, let delay = service.openMode(in: store).delay(pause: store.settings.islandOpenDelay) {
                schedule(open: true, after: delay, store: store)
            }
        } else if !inside && service.isOpen && !menuOpen && service.staysWhenPointerLeaves(in: store) {
            // Opened by a click, pinned, on the settings, or a reply being written: it stays. The keyboard goes back,
            // except from a reply that is being typed.
            pendingToggle?.cancel()
            pendingToggle = nil
            if !service.replyOpen { returnFocus() }
        } else if !inside && service.isOpen && !menuOpen && !IslandMenuPanel.shared.isShown {
            // Closes a moment after the pointer leaves (unless it comes back).
            schedule(open: false, after: IslandService.closeDelay(in: store), store: store)
        } else {
            pendingToggle?.cancel()
            pendingToggle = nil
        }
    }

    /// Handles a pinch over the open island. Returns whether it was used.
    private func magnified(_ event: NSEvent, store: AppStore) -> Bool {
        let inside = service.isOpen && service.phase(in: store) == .open && service.islandRect(in: store).contains(NSEvent.mouseLocation)
        // A new pinch starts after a pause (the phase is not always reported).
        let at = event.timestamp
        if event.phase == .began || event.phase == .mayBegin || at - lastPinchAt > 0.35 {
            pinchTotal = 0; pinchDone = false
        }
        lastPinchAt = at
        guard inside else { return false }
        defer { if event.phase == .ended || event.phase == .cancelled { pinchTotal = 0; pinchDone = false } }
        if event.type == .smartMagnify {
            withAnimation(IslandMotion.zoom) { service.setBig(!service.bigView, store: store) }
            return true
        }
        guard !pinchDone else { return true }
        pinchTotal += event.magnification
        if !service.bigView, pinchTotal > 0.12 {
            pinchDone = true
            withAnimation(IslandMotion.zoom) { service.setBig(true, store: store) }
        } else if service.bigView, pinchTotal < -0.12 {
            pinchDone = true
            withAnimation(IslandMotion.zoom) { service.setBig(false, store: store) }
        }
        return true
    }

    private var pinchTotal: CGFloat = 0
    private var pinchDone = false
    private var lastPinchAt: TimeInterval = 0

    /// A click anywhere outside the open island closes it at once, in every mode (not the keep-open margin: that is
    /// only for a drifting pointer). The pin keeps it open.
    private func outsideClick(store: AppStore) {
        guard let panel, service.isOpen, !menuOpen, service.closesOnOutsideClick, !service.resizing else { return }
        guard !IslandMenuPanel.shared.contains(NSEvent.mouseLocation) else { return }
        guard !service.islandRect(in: store).insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else { return }
        pendingToggle?.cancel()
        pendingToggle = nil
        withAnimation(IslandMotion.close) { service.setOpen(false, store: store) }
        panel.ignoresMouseEvents = true
        returnFocus()
    }

    /// The app that was in front when the island took the keyboard, to hand it back.
    private var appBeforeFocus: NSRunningApplication?
    /// The app's own window that had the keyboard, when the app was in front.
    private weak var windowBeforeFocus: NSWindow?

    private func takeFocus() {
        guard let panel, !panel.isKeyWindow else { return }
        if !NSApp.isActive { appBeforeFocus = NSWorkspace.shared.frontmostApplication }
        else if let key = NSApp.keyWindow, key !== panel { windowBeforeFocus = key }
        panel.makeKey()
    }

    /// A control of the closed island took a press: the keyboard goes back to where it was.
    func returnFocusIfClosed() {
        guard !service.isOpen, let panel, panel.isKeyWindow else { return }
        // The panel never activates the app, so the app in front is still the one that had the keyboard.
        if !NSApp.isActive { appBeforeFocus = NSWorkspace.shared.frontmostApplication }
        returnFocus()
    }

    /// Hands the keyboard back when the island closes. Without this an island opened over another window kept it.
    private func returnFocus() {
        defer { appBeforeFocus = nil; windowBeforeFocus = nil }
        guard let panel, panel.isKeyWindow else { return }
        if let app = appBeforeFocus, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { app.activate(options: []) }
        else if let window = windowBeforeFocus, window.isVisible { window.makeKey() }
        else { panel.resignKey() }
    }

    private func schedule(open: Bool, after delay: Double, store: AppStore) {
        guard pendingToggle == nil else { return }
        pendingToggle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.pendingToggle = nil
            // Still where it was when the timer started?
            guard self.contains(NSEvent.mouseLocation, store: store) == open, !self.service.resizing else { return }
            if !open, self.service.staysWhenPointerLeaves(in: store) { return }
            withAnimation(IslandMotion.toggle(open)) { self.service.setOpen(open, store: store) }
            self.panel?.ignoresMouseEvents = !open
            if open { self.takeFocus() } else { self.returnFocus() }
        }
    }
}

/// What opens the island's full view, and with it what closes it: opened by hovering, it closes as the pointer leaves;
/// opened by a click, it stays until a click outside.
enum IslandOpenMode: String, CaseIterable, Identifiable {
    /// Hovering shows a small preview of what the closed island holds; a click opens it fully.
    case preview, hover, delayed, click

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preview: "Preview, click"
        case .hover: "Hover"
        case .delayed: "Hover, after a pause"
        case .click: "Click"
        }
    }

    var help: String {
        switch self {
        case .preview: "Hovering shows a small preview with its controls; a click opens the island fully"
        case .hover: "Opens as soon as the pointer rests on the island"
        case .delayed: "Opens when the pointer stays on the island for a moment, so passing over it does nothing"
        case .click: "Opens only when you click the island"
        }
    }

    static let defaultPause = 0.25

    var closesOnLeave: Bool { delay(pause: nil) != nil }

    /// Seconds the pointer must rest before the island opens; nil never opens on hover. `pause` is the user's setting.
    func delay(pause: Double?) -> Double? {
        switch self {
        case .hover: 0.08
        case .delayed: pause ?? Self.defaultPause
        case .click, .preview: nil
        }
    }
}

/// What the closed island shows of an app's title, beside its icon. The user picks one in Settings → Apps.
enum IslandTitleMode: String, CaseIterable, Identifiable {
    case off, short, long, scroll, flash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Icon only"
        case .short: "Short"
        case .long: "Long"
        case .scroll: "Scrolling"
        case .flash: "Briefly"
        }
    }

    var help: String {
        switch self {
        case .off: "No title: just the icon and the value"
        case .short: "A short title beside the icon"
        case .long: "As much of the title as fits"
        case .scroll: "A narrow title that scrolls when it is long"
        case .flash: "The title for a moment when something starts or changes, then back to the icon"
        }
    }

    /// The widest the title gets in the closed island; nil shows none.
    var maxWidth: CGFloat? {
        switch self {
        case .off: nil
        case .short: 64
        case .long: 150
        case .scroll: 96
        case .flash: 150
        }
    }
}
