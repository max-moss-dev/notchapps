import AppKit
import Foundation

/// Timers for Notion tasks, three ways in, all shown as one task timer in the notch (starting one stops the others,
/// `TaskTimerCoordinator`):
///
/// 1. **Status (no extension).** Setting a task of the connected database to "In progress" (or ticking its Timer checkbox)
///    starts it: this polls the database every 5 s (`NotionIntegration.runningTasks`), shows the task counting from the
///    status change and plays the wave (no click position is known, so no flight). Stop in the notch writes the status back.
/// 2. **Browser button.** The extension adds a play button on blocks; the card flies from the block. A tab state of kind
///    "notion" (title = the block's text, `startedAt` = the click).
/// 3. **Widget.** A task list in a Notion Embed block (`NotionWidgetServer`).
@MainActor
final class NotionTimerIntegration: StatusIntegration {
    let id = "notion-timer"
    let name = "Notion timer"
    let icon = "play.circle"
    let summary = "Set a Notion task to In progress and it runs as a timer in the notch, with a wave; Stop in the notch sets it back. Needs the Notion tasks integration."
    let category = IntegrationCategory.tasks
    let auth = IntegrationAuth.permission
    var isAuthorized: Bool { true }
    var tracksTime: Bool { true }
    var badgeBundleID: String? { "notion.id" }

    /// Tabs that have a timer, and the timer each one flew in with last (only a new timer flies).
    private var tabs: [Int: BrowserTabMedia] = [:]
    private var flown: [Int: String] = [:]

    /// The task that runs by its Notion status, the start each running task was first seen with (an edit of the page later must
    /// not restart the clock), and whether the first look is done (what already ran at launch is shown, without a wave).
    private var apiTask: NotionRunningTask?
    private var apiKnown: [String: Date] = [:]
    private var apiLooked = false
    private var poller: Timer?
    private var polling = false
    private var skipTicks = 0
    private var failures = 0
    nonisolated static let apiKey = "notion-api"

    /// A timer started from the widget without the extension: it has no tab, so it lives here.
    private var widgetTimer: (id: String, title: String, url: URL?, startedAt: Date)?
    nonisolated static let widgetKey = "notion-widget"

    /// The widget's copy button puts its embed address on the clipboard.
    var setup: IntegrationSetup? {
        let note = "Connect Notion first (Notion integration: secret with \"Update content\" access, then the database). Setting a task's Status to In progress (or ticking a Timer checkbox) starts the timer; a Notion Button property can do it in one click. Optional: the browser extension adds a play button on blocks, and the widget link goes in a Notion Embed block."
        return IntegrationSetup(note: note, button: "Copy widget link", run: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(NotionWidgetServer.shared.widgetURL, forType: .string)
        })
    }

    func start() {
        let bridge = BrowserMediaBridge.shared
        bridge.start()
        bridge.observe(id) { [weak self] tab, media in self?.receive(tab, media) }
        NotionWidgetServer.shared.start()
        guard poller == nil else { return }
        poller = Timer.scheduledTimer(withTimeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollNotion() }
        }
        pollNotion()
    }

    func stop() {
        BrowserMediaBridge.shared.stopObserving(id)
        for tab in tabs.keys { IslandService.shared.end(appID: sourceID, key: Self.key(for: tab)) }
        tabs = [:]
        flown = [:]
        stopWidgetTimer()
        NotionWidgetServer.shared.stop()
        poller?.invalidate()
        poller = nil
        clearAPI()
    }

    // MARK: Status timer (Notion API)

    nonisolated static let pollSeconds: TimeInterval = 5

    private func clearAPI() {
        if apiTask != nil { IslandService.shared.end(appID: sourceID, key: Self.apiKey) }
        apiTask = nil
        apiKnown = [:]
        apiLooked = false
        failures = 0
        skipTicks = 0
    }

    private func pollNotion() {
        guard let notion = IntegrationRegistry.shared.integration("notion") as? NotionIntegration, notion.isAuthorized else {
            if apiTask != nil || apiLooked { clearAPI() }
            return
        }
        guard !polling else { return }
        // After an error (rate limit, offline) it looks again later, up to 30 s apart.
        if skipTicks > 0 { skipTicks -= 1; return }
        polling = true
        Task { @MainActor in
            defer { polling = false }
            do {
                let running = try await notion.runningTasks()
                failures = 0
                IntegrationRegistry.shared.setError(nil, for: id)
                apply(running)
            } catch {
                failures += 1
                skipTicks = min(5, failures)
                IntegrationRegistry.shared.setError(error.localizedDescription, for: id)
            }
        }
    }

    /// What a look at Notion changes: tasks that started (new ids) and tasks that ended.
    nonisolated static func diff(known: Set<String>, running: [NotionRunningTask]) -> (started: [NotionRunningTask], ended: Set<String>) {
        let ids = Set(running.map(\.id))
        return (running.filter { !known.contains($0.id) }, known.subtracting(ids))
    }

    private func apply(_ running: [NotionRunningTask]) {
        let island = IslandService.shared
        let (started, ended) = Self.diff(known: Set(apiKnown.keys), running: running)
        let announce = apiLooked
        apiLooked = true
        for task in started { apiKnown[task.id] = task.startedAt }
        for id in ended { apiKnown[id] = nil }
        // The newest of the running tasks shows, counting from when it was first seen running.
        let kept: [NotionRunningTask] = running.map { var t = $0; t.startedAt = apiKnown[$0.id] ?? $0.startedAt; return t }
        guard let shown = kept.max(by: { $0.startedAt < $1.startedAt }) else {
            if apiTask != nil { apiTask = nil; island.end(appID: sourceID, key: Self.apiKey) }
            return
        }
        let isNew = started.contains { $0.id == shown.id }
        apiTask = shown
        island.update(appID: sourceID, key: Self.apiKey, content: Self.content(title: shown.title, startedAt: shown.startedAt))
        // The wave says "a timer started" when no click position is known (no flight).
        if isNew, announce { IslandWave.shared.play(tint: "#7B6CF6", geometry: island.geometry, store: AppStore.shared) }
    }

    private func stopAPI() {
        guard let task = apiTask, let notion = IntegrationRegistry.shared.integration("notion") as? NotionIntegration else { return }
        apiTask = nil
        IslandService.shared.end(appID: sourceID, key: Self.apiKey)
        Task { @MainActor in
            do { try await notion.stop(task); IntegrationRegistry.shared.setError(nil, for: id) }
            catch { IntegrationRegistry.shared.setError(error.localizedDescription, for: id) }   // the next look brings the row back
        }
    }

    // MARK: Widget

    /// Timers that run now, for the widget: those from Notion tabs and the one started without the extension.
    func runningList() -> [[String: Any]] {
        var list = tabs.values.map { ["id": $0.taskID ?? "", "title": $0.title, "startedAt": $0.startedAt ?? 0] as [String: Any] }
        if let apiTask { list.append(["id": apiTask.id, "title": apiTask.title, "startedAt": apiTask.startedAt.timeIntervalSince1970 * 1000]) }
        if let widgetTimer { list.append(["id": widgetTimer.id, "title": widgetTimer.title, "startedAt": widgetTimer.startedAt.timeIntervalSince1970 * 1000]) }
        return list
    }

    /// A click on a task in the widget when the Notion tab has no extension: the card flies from the click (screen points,
    /// top left of the main display), else from the top centre.
    func startFromWidget(id: String, title: String, url: URL?, screenPoint: CGPoint?) {
        let started = Date()
        widgetTimer = (id, title, url, started)
        var media = BrowserTabMedia(tab: -1, title: title, artist: "", album: "", artwork: nil, playing: true, site: "Notion", canNext: false, canPrevious: false)
        media.startedAt = started.timeIntervalSince1970 * 1000
        let content = Self.content(media)
        let key = Self.widgetKey
        let source = sourceID
        var rect = FlightSource.topCentre()
        if let point = screenPoint, let primary = NSScreen.screens.first {
            let cocoa = FlightSource.cocoaRect(CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2), primaryHeight: primary.frame.height)
            rect = FlightSource.centred(FlightSource.cardSize, in: cocoa)
        }
        Task { @MainActor in await IslandFlight.fly(from: rect, picture: nil, sourceID: source, landing: (key, content)) }
    }

    func stopWidgetTimer() {
        guard widgetTimer != nil else { return }
        widgetTimer = nil
        IslandService.shared.end(appID: sourceID, key: Self.widgetKey)
    }

    private func receive(_ tab: Int, _ media: BrowserTabMedia?) {
        let island = IslandService.shared
        let key = Self.key(for: tab)
        guard let media, media.kind == "notion" else {
            if tabs.removeValue(forKey: tab) != nil {
                flown[tab] = nil
                island.end(appID: sourceID, key: key)
            }
            return
        }
        tabs[tab] = media
        let content = Self.content(media)
        // Only a timer the user started in the focused window flies, from the block clicked.
        if let start = media.flight, flown[tab] != media.trackID {
            flown[tab] = media.trackID
            let rect = BrowserMusicIntegration.flightRect(for: media, start: start)
            let source = sourceID
            let picture = start.image
            Task { @MainActor in await IslandFlight.fly(from: rect, picture: picture, sourceID: source, landing: (key, content)) }
        } else {
            island.update(appID: sourceID, key: key, content: content)
        }
    }

    func perform(_ actionID: String, key: String) {
        if key == Self.apiKey {
            switch actionID {
            case "stop": stopAPI()
            case "open": if let url = apiTask?.url { NSWorkspace.shared.open(url) }
            default: break
            }
            return
        }
        if key == Self.widgetKey {
            switch actionID {
            case "stop": stopWidgetTimer()
            case "open": if let url = widgetTimer?.url { NSWorkspace.shared.open(url) }
            default: break
            }
            return
        }
        guard let tab = Self.tab(fromKey: key) else { return }
        switch actionID {
        case "open":
            BrowserMediaBridge.shared.send("open", tab: tab)
            if let pid = tabs[tab]?.browserPID { NSRunningApplication(processIdentifier: pid)?.activate() }
        case "stop":
            BrowserMediaBridge.shared.send("stop", tab: tab)
        default:
            break
        }
    }

    nonisolated static func key(for tab: Int) -> String { "notion-\(tab)" }
    nonisolated static func tab(fromKey key: String) -> Int? { key.hasPrefix("notion-") ? Int(key.dropFirst(7)) : nil }

    /// The row of a running block timer: its text, counting up from the click, with Stop and Open.
    nonisolated static func content(_ media: BrowserTabMedia) -> IslandContent {
        content(title: media.title, startedAt: media.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    nonisolated static func content(title: String, startedAt: Date?) -> IslandContent {
        var content = IslandContent(icon: "play.circle.fill", title: title, subtitle: "Notion", tint: "#EDEDED")
        content.startedAt = startedAt
        content.actions = [.init(id: "stop", title: "Stop", icon: "stop.fill"), .init(id: "open", title: "Open", icon: "arrow.up.forward")]
        return content
    }
}
