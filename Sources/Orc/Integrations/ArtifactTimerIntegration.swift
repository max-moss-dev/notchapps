import AppKit
import Foundation

/// Timers started from a Claude artifact (a task list page on claude.ai): the page posts a message, the extension's
/// `artifact.js` turns it into a tab state of kind "artifact" (title = the task, `startedAt` = the click), and the card
/// flies from the button that was clicked into the notch, like a Notion block timer does. Stop in the notch (or the
/// page's own Stop) ends it. One timer per tab; it is a task timer, so starting another one stops it
/// (`TaskTimerCoordinator`).
///
/// Without a browser extension (the artifact open in the Claude app), the page's timer button is a link,
/// `notchapps://timer/start?title=…` and `notchapps://timer/stop`: the card then flies from the mouse position at the
/// click (the button), and Stop in the notch ends it. The page cannot hear that Stop (no channel back).
@MainActor
final class ArtifactTimerIntegration: StatusIntegration {
    nonisolated static let id = "artifact-timer"
    var id: String { Self.id }
    let name = "Claude artifact timer"
    let icon = "sparkles.rectangle.stack"
    let summary = "A timer button on a Claude artifact (a task list, say) starts a timer in the notch, and the card flies in from the button. Needs the NotchApps browser extension."
    let category = IntegrationCategory.tasks
    let auth = IntegrationAuth.permission
    var isAuthorized: Bool { true }
    var tracksTime: Bool { true }

    /// Tabs that have a timer, and the timer each one flew in with last (only a new timer flies).
    private var tabs: [Int: BrowserTabMedia] = [:]
    private var flown: [Int: String] = [:]

    nonisolated static let kind = "artifact"
    nonisolated static let linkKey = "artifact-link"

    /// The timer started by a `notchapps://timer/start` link (no tab).
    private var linkTimer: (title: String, startedAt: Date)?

    enum LinkCommand: Equatable {
        case start(title: String)
        case stop
    }

    /// `notchapps://timer/start?title=Fix%20nav` or `notchapps://timer/stop`; anything else is nil.
    nonisolated static func parse(link url: URL) -> LinkCommand? {
        guard url.scheme == "notchapps", url.host == "timer" else { return nil }
        switch url.lastPathComponent {
        case "stop": return .stop
        case "start":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let title = (items.first { $0.name == "title" }?.value ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return title.isEmpty ? nil : .start(title: String(title.prefix(200)))
        default: return nil
        }
    }

    /// A link was clicked: runs the command when this integration is on. The card flies from `mouse` (Cocoa screen point).
    func handle(link command: LinkCommand, mouse: CGPoint) {
        switch command {
        case .stop:
            stopLink()
        case let .start(title):
            let started = Date()
            linkTimer = (title, started)
            var media = BrowserTabMedia(tab: -1, title: title, artist: "", album: "", artwork: nil, playing: true, site: "Claude artifact", canNext: false, canPrevious: false)
            media.startedAt = started.timeIntervalSince1970 * 1000
            let content = Self.content(media)
            let rect = FlightSource.centred(FlightSource.cardSize, in: CGRect(x: mouse.x - 1, y: mouse.y - 1, width: 2, height: 2))
            let source = sourceID
            Task { @MainActor in await IslandFlight.fly(from: rect, picture: nil, sourceID: source, landing: (Self.linkKey, content)) }
        }
    }

    private func stopLink() {
        guard linkTimer != nil else { return }
        linkTimer = nil
        IslandService.shared.end(appID: sourceID, key: Self.linkKey)
    }

    var setup: IntegrationSetup? {
        IntegrationSetup(note: "Needs the NotchApps browser extension (version 0.11 or later, reload it in chrome://extensions). An artifact starts a timer by posting a message to claude.ai; see docs/integrations.md, Claude artifacts.", button: nil, run: nil)
    }

    func start() {
        let bridge = BrowserMediaBridge.shared
        bridge.start()
        bridge.observe(id) { [weak self] tab, media in self?.receive(tab, media) }
    }

    func stop() {
        BrowserMediaBridge.shared.stopObserving(id)
        for tab in tabs.keys { IslandService.shared.end(appID: sourceID, key: Self.key(for: tab)) }
        tabs = [:]
        flown = [:]
        stopLink()
    }

    private func receive(_ tab: Int, _ media: BrowserTabMedia?) {
        let island = IslandService.shared
        let key = Self.key(for: tab)
        guard let media, media.kind == Self.kind else {
            if tabs.removeValue(forKey: tab) != nil {
                flown[tab] = nil
                island.end(appID: sourceID, key: key)
            }
            return
        }
        tabs[tab] = media
        let content = Self.content(media)
        // Only a timer the user started in the focused window flies, from the button clicked.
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
        if key == Self.linkKey {
            if actionID == "stop" { stopLink() }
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

    nonisolated static func key(for tab: Int) -> String { "artifact-\(tab)" }
    nonisolated static func tab(fromKey key: String) -> Int? { key.hasPrefix("artifact-") ? Int(key.dropFirst(9)) : nil }

    /// The row of a running artifact timer: the task, counting up from the click, with Stop and Open.
    nonisolated static func content(_ media: BrowserTabMedia) -> IslandContent {
        var content = IslandContent(icon: "play.circle.fill", title: media.title, subtitle: media.site.isEmpty ? "Claude artifact" : media.site, tint: "#D97757")
        content.startedAt = media.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        content.actions = [.init(id: "stop", title: "Stop", icon: "stop.fill"), .init(id: "open", title: "Open", icon: "arrow.up.forward")]
        return content
    }
}
