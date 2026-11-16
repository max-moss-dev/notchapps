import AppKit
import Foundation

/// Time limits per Productive task, kept by NotchApps (never written to Productive). Without one, the task's own
/// estimate in Productive is the limit.
enum ProductiveLimits {
    private static let key = "productive.limits"
    private static let warnKey = "productive.warnMinutes"

    static func minutes(for taskID: String) -> Double? {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return all[taskID].flatMap { $0 > 0 ? $0 : nil }
    }

    /// nil or 0 removes the limit.
    static func set(_ minutes: Double?, for taskID: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        if let minutes, minutes > 0 { all[taskID] = min(minutes, 24 * 60) } else { all[taskID] = nil }
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Minutes before the limit that the row turns orange.
    static var warnMinutes: Double {
        let value = UserDefaults.standard.object(forKey: warnKey) as? Double
        return value ?? 15
    }
}

/// The running Productive timer, from the browser extension (no API token): the extension reads what Productive's web
/// app itself loads (`browser-extension/chromium/page.js`), so a timer started in the web app lands in the notch,
/// counting up, flying in from the clicked button like music does. Stop and Resume go back through the page.
/// A timer started in the Productive desktop or phone app shows up within 5 seconds, while a Productive tab is open.
///
/// With a limit (set in the Tasks app, else the task's estimate in Productive) the row counts down, turns orange before
/// the limit and red after it, and a "Time is up" alert waits in the island with Stop and +15 min.
@MainActor
final class ProductiveTimerIntegration: StatusIntegration {
    let id = "productive-timer"
    let name = "Productive timer"
    let icon = "clock.badge.checkmark"
    let summary = "Your running Productive timer in the notch, with Stop and a time limit per task. Needs the browser extension and a Productive tab."
    let category = IntegrationCategory.tasks
    let auth = IntegrationAuth.permission
    var isAuthorized: Bool { true }
    var tracksTime: Bool { true }

    /// Tabs that have a timer, and the timer each one flew in with last (only a new timer flies).
    private var tabs: [Int: BrowserTabMedia] = [:]
    private var flown: [Int: String] = [:]
    /// Timers whose limit alert was already raised, so it comes once.
    private var alerted: Set<String> = []
    private var ticker: Timer?

    var setup: IntegrationSetup? {
        if BrowserMediaBridge.shared.isConnected {
            return IntegrationSetup(note: "Browser extension connected. Open Productive in the browser and start a timer.", button: nil, run: nil)
        }
        return IntegrationSetup(
            note: "Add the NotchApps browser extension (chrome://extensions → Developer mode → Load unpacked), then keep a Productive tab open.",
            button: "Show extension folder",
            run: {
                let folder = Bundle.main.resourceURL?.appendingPathComponent("BrowserExtension")
                if let folder, FileManager.default.fileExists(atPath: folder.path) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            })
    }

    func start() {
        let bridge = BrowserMediaBridge.shared
        bridge.start()
        bridge.observe(id) { [weak self] tab, media in self?.receive(tab, media) }
        guard ticker == nil else { return }
        // The countdown and the warning colours move with the clock; the clock itself is drawn by the island.
        ticker = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        BrowserMediaBridge.shared.stopObserving(id)
        ticker?.invalidate()
        ticker = nil
        tabs = [:]
        flown = [:]
        alerted = []
    }

    private func receive(_ tab: Int, _ media: BrowserTabMedia?) {
        let island = IslandService.shared
        let key = Self.key(for: tab)
        guard let media, media.kind == "timer" else {
            if tabs.removeValue(forKey: tab) != nil {
                flown[tab] = nil
                island.end(appID: sourceID, key: key)
                island.end(appID: sourceID, key: Self.alertKey(for: tab))
                notifyTasks()
            }
            return
        }
        tabs[tab] = media
        let content = content(for: media)
        // Only a timer the user started in the focused window flies, from the button clicked; one that was running
        // already, or started elsewhere, just appears.
        if media.playing, let start = media.flight, flown[tab] != media.trackID {
            flown[tab] = media.trackID
            let rect = BrowserMusicIntegration.flightRect(for: media, start: start)
            let source = sourceID
            let picture = start.image
            Task { @MainActor in await IslandFlight.fly(from: rect, picture: picture, sourceID: source, landing: (key, content)) }
        } else {
            island.update(appID: sourceID, key: key, content: content)
        }
        checkLimit(tab, media)
        notifyTasks()
    }

    private func tick() {
        for (tab, media) in tabs where media.playing {
            IslandService.shared.update(appID: sourceID, key: Self.key(for: tab), content: content(for: media))
            checkLimit(tab, media)
        }
        notifyTasks()
    }

    // MARK: Limit

    /// The limit in minutes: the user's for this task, else the task's estimate in Productive.
    func limitMinutes(for media: BrowserTabMedia) -> Double? {
        if let task = media.taskID, let own = ProductiveLimits.minutes(for: task) { return own }
        return media.estimateMinutes.flatMap { $0 > 0 ? $0 : nil }
    }

    func hasOwnLimit(_ media: BrowserTabMedia) -> Bool { media.taskID.flatMap { ProductiveLimits.minutes(for: $0) } != nil }

    private func content(for media: BrowserTabMedia) -> IslandContent {
        Self.content(media, limit: limitMinutes(for: media), warn: ProductiveLimits.warnMinutes, now: Date(),
                     browserIcon: media.browserPID.flatMap { AppIconService.dataURL(pid: Int($0), bundleIdentifier: nil, path: nil, size: 32) })
    }

    /// The "Time is up" alert, once per timer, and gone when the timer stops or the limit is raised past what is used.
    private func checkLimit(_ tab: Int, _ media: BrowserTabMedia) {
        let island = IslandService.shared
        let alertKey = Self.alertKey(for: tab)
        guard media.playing, let limit = limitMinutes(for: media) else {
            island.end(appID: sourceID, key: alertKey)
            return
        }
        let left = Self.leftSeconds(media, limit: limit, now: Date())
        let token = (media.trackID ?? "") + "|" + String(Int(limit))
        if left > 0 { island.end(appID: sourceID, key: alertKey); alerted.remove(token); return }
        guard !alerted.contains(token) else { return }
        alerted.insert(token)
        var alert = IslandContent(icon: "exclamationmark.circle.fill", title: "Time is up: \(media.title)",
                                  subtitle: "Over the limit of \(Self.duration(minutes: limit))", tint: "#F0584D")
        alert.level = .attention
        // The overtime keeps counting on the alert, since it takes the notch while it waits.
        alert.startedAt = Date(timeIntervalSinceNow: left)
        alert.actions = [.init(id: "stop", title: "Stop timer", icon: "stop.fill"), .init(id: "extend", title: "+15 min", icon: "plus")]
        island.update(appID: sourceID, key: alertKey, content: alert)
    }

    // MARK: Actions

    func perform(_ actionID: String, key: String) {
        let tab = Self.tab(fromKey: key) ?? Self.tab(fromAlertKey: key)
        guard let tab else { return }
        switch actionID {
        case "open":
            BrowserMediaBridge.shared.send("open", tab: tab)
            if let pid = tabs[tab]?.browserPID { NSRunningApplication(processIdentifier: pid)?.activate() }
        case "stop", "resume":
            BrowserMediaBridge.shared.send(actionID, tab: tab)
        case "extend":
            if let media = tabs[tab] { extend(media, by: 15) }
        default:
            break
        }
    }

    /// Raises the limit by `minutes` (from what it is now, or from the time used when that is already over).
    private func extend(_ media: BrowserTabMedia, by minutes: Double) {
        guard let task = media.taskID else { return }
        let limit = limitMinutes(for: media) ?? 0
        let used = (Self.usedSeconds(media, now: Date()) / 60).rounded(.up)
        ProductiveLimits.set(max(limit, used) + minutes, for: task)
        tick()
    }

    // MARK: Tasks app

    /// What the Tasks app shows about the running timer (nil when no Productive timer is open).
    func snapshot() -> [String: Any]? {
        let media = tabs.values.sorted { ($0.playing ? 0 : 1, $0.tab) < ($1.playing ? 0 : 1, $1.tab) }.first
        guard let media else { return nil }
        let limit = limitMinutes(for: media)
        var out: [String: Any] = [
            "tab": media.tab, "title": media.title, "number": media.artist, "running": media.playing,
            "taskId": media.taskID ?? "", "ownLimit": hasOwnLimit(media),
            "iconURL": (media.artwork ?? (media.site.hasSuffix("productive.io") ? Self.productiveIcon : nil)) as Any? ?? NSNull(), "todayMinutes": media.todayMinutes ?? NSNull(),
            "estimateMinutes": media.estimateMinutes ?? NSNull(),
            "limitMinutes": limit ?? NSNull(),
            "usedSeconds": Self.usedSeconds(media, now: Date()),
        ]
        if let started = media.runStartedAt { out["runStartedAt"] = started }
        if let limit { out["leftSeconds"] = Self.leftSeconds(media, limit: limit, now: Date()) }
        return out
    }

    func setLimit(taskID: String, minutes: Double?) {
        ProductiveLimits.set(minutes, for: taskID)
        tick()
    }

    func command(_ action: String) {
        guard let media = tabs.values.first(where: { $0.playing }) ?? tabs.values.first else { return }
        // Open brings the Productive tab and its browser forward.
        if action == "open" { perform("open", key: Self.key(for: media.tab)); return }
        BrowserMediaBridge.shared.send(action, tab: media.tab)
    }

    private func notifyTasks() {
        guard let app = AppStore.shared.allMiniApps.first(where: { $0.runtimeID == "notes" }) else { return }
        SurfacePages.emit(appID: app.id, type: "productive", data: snapshot() ?? ["none": true])
    }

    // MARK: Pure

    nonisolated static let productiveIcon = "https://assets.productive.io/assets/images/apple-touch-icon.png"

    nonisolated static func key(for tab: Int) -> String { "timer-\(tab)" }
    nonisolated static func alertKey(for tab: Int) -> String { "limit-\(tab)" }
    nonisolated static func tab(fromKey key: String) -> Int? { key.hasPrefix("timer-") ? Int(key.dropFirst(6)) : nil }
    nonisolated static func tab(fromAlertKey key: String) -> Int? { key.hasPrefix("limit-") ? Int(key.dropFirst(6)) : nil }

    /// "5h 20m", "45m", "<1m".
    nonisolated static func duration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        if total < 1 { return minutes > 0 ? "<1m" : "0m" }
        return total >= 60 ? "\(total / 60)h" + (total % 60 > 0 ? " \(total % 60)m" : "") : "\(total)m"
    }

    /// Time on the task: what Productive had worked on it, plus this run.
    nonisolated static func usedSeconds(_ media: BrowserTabMedia, now: Date) -> Double {
        let before = (media.workedMinutes ?? 0) * 60
        guard media.playing, let started = media.runStartedAt else { return before }
        return before + max(0, now.timeIntervalSince1970 - started / 1000)
    }

    nonisolated static func leftSeconds(_ media: BrowserTabMedia, limit: Double, now: Date) -> Double {
        limit * 60 - usedSeconds(media, now: now)
    }

    nonisolated static func content(_ media: BrowserTabMedia, limit: Double? = nil, warn: Double = 15, now: Date = Date(),
                                    browserIcon: String? = nil) -> IslandContent {
        var parts = [media.artist.isEmpty ? "Productive" : "Productive \(media.artist)"]
        if let today = media.todayMinutes, today > 0 { parts.append("\(duration(minutes: today)) logged today") }
        var content = IslandContent(icon: "clock.fill", title: media.title, subtitle: parts.joined(separator: " · "), tint: "#7B6CF6")
        // Productive's own icon, and the browser it runs in on the corner.
        // The page's own icon, else Productive's published touch icon (the extension may be an older version).
        content.image = media.artwork ?? (media.site.hasSuffix("productive.io") ? productiveIcon : nil)
        content.badge = browserIcon
        if media.playing, let started = media.startedAt {
            content.startedAt = Date(timeIntervalSince1970: started / 1000)
            content.actions = [.init(id: "stop", title: "Stop", icon: "stop.fill"), .init(id: "open", title: "Open", icon: "arrow.up.forward")]
            if let limit, limit > 0 {
                let used = usedSeconds(media, now: now)
                let left = limit * 60 - used
                content.progress = min(1, max(0, used / (limit * 60)))
                if left > 0 {
                    // The ear counts down to the limit; the day tracker still sees a running timer.
                    content.startedAt = nil
                    content.endsAt = now.addingTimeInterval(left)
                    content.playing = true
                    content.subtitle = "Time left \(UIClock.short(left)) · limit \(duration(minutes: limit))"
                    content.tint = left <= warn * 60 ? "#F5B63D" : "#7B6CF6"
                } else {
                    content.startedAt = now.addingTimeInterval(left)
                    content.subtitle = "Over by \(UIClock.short(-left)) · limit \(duration(minutes: limit))"
                    content.tint = "#F0584D"
                }
            }
        } else {
            content.playing = false
            content.subtitle = (["Stopped"] + parts.dropFirst()).joined(separator: " · ")
            content.actions = [.init(id: "resume", title: "Resume", icon: "play.fill"), .init(id: "open", title: "Open", icon: "arrow.up.forward")]
        }
        return content
    }
}

/// "12:30" or "1:05:00" for a span in seconds.
private enum UIClock {
    static func short(_ seconds: Double) -> String { IslandContent.clock(seconds, roundingUp: false) }
}
