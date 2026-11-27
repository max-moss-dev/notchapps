import AppKit
import Foundation

/// A song or video found in a browser tab.
struct BrowserMedia: Equatable, Sendable {
    var videoID: String
    var title: String
    var service: String
    var cover: String
    /// The channel, or the artist for a YouTube Music song (from oEmbed).
    var author = ""
}

/// What plays in a browser. macOS has no public API to read what another app plays (the system Now Playing source is
/// private and closed to other apps from macOS 15.4), so there are two ways in:
/// - The NotchApps browser extension (`browser-extension/chromium`, through `BrowserMediaBridge`): any site's Media
///   Session (title, artist, cover), real play/pause state, and Play/Pause/Next buttons in the island. Preferred.
/// - Without it, the browsers' own scripting: the address and title of YouTube tabs (one Automation prompt per
///   browser), with title and artist from YouTube's oEmbed. No pause state, no buttons.
/// A new song or video flies from its browser window into the notch.
@MainActor
final class BrowserMusicIntegration: StatusIntegration {
    let id = "browsermusic"
    let name = "Music and video in the browser"
    let icon = "play.rectangle"
    let summary = "YouTube Music, YouTube and other sites in Chrome, Dia, Arc, Brave or Edge, with play, pause and next."
    let category = IntegrationCategory.music
    let auth = IntegrationAuth.permission
    /// macOS asks the first time a browser is read; nothing to check up front.
    var isAuthorized: Bool { true }

    struct Browser: Sendable {
        var bundleID: String
        var appName: String
        var safari = false
    }

    static let browsers = [
        Browser(bundleID: "com.google.Chrome", appName: "Google Chrome"),
        Browser(bundleID: "com.apple.Safari", appName: "Safari", safari: true),
        Browser(bundleID: "company.thebrowser.Browser", appName: "Arc"),
        Browser(bundleID: "company.thebrowser.dia", appName: "Dia"),
        Browser(bundleID: "com.brave.Browser", appName: "Brave Browser"),
        Browser(bundleID: "com.microsoft.edgemac", appName: "Microsoft Edge"),
        Browser(bundleID: "com.vivaldi.Vivaldi", appName: "Vivaldi"),
    ]

    private var timer: Timer?
    /// Videos open in watch pages at the last poll, to tell a song that just started from one that was already there.
    private var openIDs: Set<String> = []
    private var learned = false
    /// The browser of the tab found by scripting, for "open".
    private var scriptBrowser: String?
    private var currentID: String?
    private var details: [String: (title: String, author: String)] = [:]
    /// Newest change wins: a slow lookup of an older song must not land after a newer one.
    private var generation = 0

    func start() {
        guard timer == nil else { return }
        let bridge = BrowserMediaBridge.shared
        bridge.start()
        bridge.observe(id) { [weak self] tab, media in self?.receive(tab, media) }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        openIDs = []
        learned = false
        currentID = nil
        generation += 1
        BrowserMediaBridge.shared.stopObserving(id)
        tabs = [:]
        flown = [:]
        played = []
    }

    /// Reads each running browser once, so macOS shows its permission prompt now instead of on the first song.
    func authorize() async throws {
        for browser in Self.browsers where Self.isRunning(browser) {
            let (_, error) = Self.run("tell application \"\(browser.appName)\" to return name")
            if error == -1743 { throw IntegrationError.server("Allow NotchApps to control \(browser.appName) in System Settings → Privacy & Security → Automation.") }
        }
    }

    private static func isRunning(_ browser: Browser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).isEmpty
    }

    private func poll() {
        // The extension knows better (and needs no Automation): scripting only while it is not connected.
        guard !BrowserMediaBridge.shared.isConnected else { return }
        var found: [(browser: Browser, media: BrowserMedia)] = []
        for browser in Self.browsers where Self.isRunning(browser) {
            let (output, error) = Self.run(Self.script(for: browser))
            if let error { AppLog.warn("\(browser.appName) tabs: AppleScript error \(error)", source: "integration") }
            for tab in Self.tabs(in: output ?? "") {
                if let media = Self.media(url: tab.url, title: tab.title) { found.append((browser, media)) }
            }
        }
        let ids = Set(found.map(\.media.videoID))
        defer { openIDs = ids; learned = true }
        // YouTube Music changes the address (`v=`) on every song; a video id we had not seen means it just started.
        let fresh = found.filter { !openIDs.contains($0.media.videoID) }
        if !learned {
            // Switched on with music already open: show it, without a flight.
            if let music = found.last(where: { $0.media.service == "YouTube Music" }) { show(music.media, from: music.browser, fly: false) }
        } else if let latest = fresh.last, latest.media.videoID != currentID {
            show(latest.media, from: latest.browser, fly: true)
        } else if let currentID, !ids.contains(currentID) {
            // The tab closed or went elsewhere.
            self.currentID = nil
            generation += 1
            IslandService.shared.end(appID: sourceID, key: "media")
        }
    }

    private func show(_ media: BrowserMedia, from browser: Browser, fly: Bool) {
        currentID = media.videoID
        scriptBrowser = browser.bundleID
        generation += 1
        let mine = generation
        let source = sourceID
        Task { @MainActor in
            var media = media
            if let found = await self.lookUp(media.videoID) {
                if !found.title.isEmpty { media.title = found.title }
                media.author = found.author
            }
            guard mine == self.generation, !media.title.isEmpty else { return }
            var content = Self.content(media)
            content.badge = AppIconService.dataURL(pid: nil, bundleIdentifier: browser.bundleID, path: nil, size: 32)
            if fly, FlightSource.isFrontmost([browser.bundleID]) {
                await IslandFlight.fly(from: FlightSource.rect(forBundleIDs: [browser.bundleID]), picture: nil, sourceID: source,
                                       landing: ("media", content))
            } else {
                IslandService.shared.update(appID: source, key: "media", content: content)
            }
        }
    }

    /// Title and channel from YouTube's public oEmbed endpoint (no key): the tab's title says only "YouTube Music".
    private func lookUp(_ videoID: String) async -> (title: String, author: String)? {
        if let cached = details[videoID] { return cached }
        guard let url = Self.oEmbedURL(for: videoID),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 4)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let found = Self.oEmbed(from: data) else { return nil }
        if details.count > 60 { details = [:] }
        details[videoID] = found
        return found
    }

    // MARK: Extension

    /// Every tab that has media; each one that has played gets its own row in the island (key `tab-<id>`).
    private var tabs: [Int: BrowserTabMedia] = [:]
    /// The song each tab flew in with last: only another song flies; pause and play again just update.
    private var flown: [Int: BrowserTabMedia] = [:]
    /// Tabs that have played since they were found: they keep their row while paused.
    private var played: Set<Int> = []

    var setup: IntegrationSetup? {
        if BrowserMediaBridge.shared.isConnected {
            return IntegrationSetup(note: "Browser extension connected.", button: nil, run: nil)
        }
        return IntegrationSetup(
            note: "For play, pause and next, add the NotchApps extension: open chrome://extensions (dia://extensions, arc://extensions), turn on Developer mode, Load unpacked, and pick the folder.",
            button: "Show extension folder",
            run: {
                let folder = Bundle.main.resourceURL?.appendingPathComponent("BrowserExtension")
                if let folder, FileManager.default.fileExists(atPath: folder.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
            })
    }

    private func receive(_ tab: Int, _ media: BrowserTabMedia?) {
        // A Productive or Notion timer belongs to its own integration.
        if let media, media.kind != "media" { return }
        let island = IslandService.shared
        // Script-found media gives way to the extension's.
        if currentID != nil { currentID = nil; island.end(appID: sourceID, key: "media") }
        generation += 1
        let key = Self.key(for: tab)
        guard let media else {
            tabs[tab] = nil
            flown[tab] = nil
            played.remove(tab)
            island.end(appID: sourceID, key: key)
            return
        }
        tabs[tab] = media
        if media.playing { played.insert(tab) }
        // A page that only loaded a video (never played) is not in the list; once it played, pausing keeps its row.
        guard Self.listed(playing: media.playing, hasPlayed: played.contains(tab)) else { island.end(appID: sourceID, key: key); return }
        let content = Self.content(media, browserIcon: media.browserPID.flatMap { AppIconService.dataURL(pid: Int($0), bundleIdentifier: nil, path: nil, size: 32) })
        // Only what the user started (a click or key in the focused window) flies, from what was clicked; a song that
        // follows on its own, or one started with the media keys elsewhere, only updates the row.
        if media.playing, let start = media.flight, !(flown[tab].map { $0.sameTrack(as: media) } ?? false) {
            flown[tab] = media
            let rect = Self.flightRect(for: media, start: start)
            let source = sourceID
            let picture = start.image
            Task { @MainActor in await IslandFlight.fly(from: rect, picture: picture, sourceID: source, landing: (key, content)) }
        } else {
            island.update(appID: sourceID, key: key, content: content)
        }
    }

    nonisolated static func key(for tab: Int) -> String { "tab-\(tab)" }
    /// Whether a tab has a row: it plays, or it played before and is paused now.
    nonisolated static func listed(playing: Bool, hasPlayed: Bool) -> Bool { playing || hasPlayed }
    nonisolated static func tab(fromKey key: String) -> Int? { key.hasPrefix("tab-") ? Int(key.dropFirst(4)) : nil }

    static func flightRect(for media: BrowserTabMedia, start: BrowserFlight) -> CGRect {
        if let window = media.window, let primary = NSScreen.screens.first {
            let cocoaWindow = FlightSource.cocoaRect(window, primaryHeight: primary.frame.height)
            let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: cocoaWindow.midX, y: cocoaWindow.midY)) } ?? primary
            let element = start.rect == .zero ? .zero : start.screenRect(window: window, backingScale: screen.backingScaleFactor)
            if element.width >= 16, element.height >= 12 {
                let rect = FlightSource.cocoaRect(element, primaryHeight: primary.frame.height)
                // Without a picture a card in the island's look flies; it starts at card size over the element.
                return start.picture == nil ? FlightSource.centred(FlightSource.cardSize, in: rect) : rect
            }
            return FlightSource.card(in: FlightSource.cocoaRect(window, primaryHeight: primary.frame.height))
        }
        if let pid = media.browserPID, let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier {
            return FlightSource.rect(forBundleIDs: [bundle])
        }
        return FlightSource.topCentre()
    }

    func perform(_ actionID: String, key: String) {
        guard let tab = Self.tab(fromKey: key) else {
            // A YouTube tab found by scripting: its browser comes forward.
            if key == "media", actionID == "open", let bundle = scriptBrowser,
               let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { app.activate() }
            return
        }
        switch actionID {
        case "open":
            BrowserMediaBridge.shared.send("open", tab: tab)
            // The extension focuses the tab and its window; the browser itself still has to come in front.
            if let pid = tabs[tab]?.browserPID { NSRunningApplication(processIdentifier: pid)?.activate() }
        case "toggle", "next", "previous":
            BrowserMediaBridge.shared.send(actionID, tab: tab)
        default:
            break
        }
    }

    nonisolated static func content(_ media: BrowserTabMedia, browserIcon: String? = nil) -> IslandContent {
        var content = IslandContent(icon: "play.rectangle", title: media.title,
                                    subtitle: media.artist.isEmpty ? media.site.replacingOccurrences(of: "www.", with: "") : media.artist,
                                    tint: "#FF3B30")
        content.style = .media
        content.image = media.artwork
        content.badge = browserIcon
        content.playing = media.playing
        if let duration = media.duration, duration > 0 {
            content.duration = duration
            if let position = media.position { content.progress = min(max(position / duration, 0), 1) }
        }
        var actions: [IslandContent.Action] = []
        if media.canPrevious { actions.append(.init(id: "previous", title: "Previous", icon: "backward.fill")) }
        actions.append(media.playing ? .init(id: "toggle", title: "Pause", icon: "pause.fill") : .init(id: "toggle", title: "Play", icon: "play.fill"))
        if media.canNext { actions.append(.init(id: "next", title: "Next", icon: "forward.fill")) }
        content.actions = actions
        return content
    }

    // MARK: Scripting

    private static func script(for browser: Browser) -> String {
        let title = browser.safari ? "name of t" : "title of t"
        return """
        with timeout of 2 seconds
        tell application "\(browser.appName)"
          set out to ""
          repeat with w in windows
            repeat with t in tabs of w
              set u to URL of t
              if u is not missing value and u contains "youtube.com" then set out to out & u & tab & (\(title)) & linefeed
            end repeat
          end repeat
          return out
        end tell
        end timeout
        """
    }

    /// The script's text, or its error number (-1743: not allowed to control the browser).
    private static func run(_ source: String) -> (String?, Int?) {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return (nil, nil) }
        let result = script.executeAndReturnError(&error)
        if let error { return (nil, error[NSAppleScript.errorNumber] as? Int) }
        return (result.stringValue, nil)
    }

    // MARK: Parsing (pure, tested)

    /// "URL<tab>title" per line.
    nonisolated static func tabs(in output: String) -> [(url: String, title: String)] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            return (String(parts[0]), String(parts[1]))
        }
    }

    /// A YouTube Music or YouTube watch page; nil for the home page, shorts and anything else. `title` is empty when
    /// the tab's title is only the service's name.
    nonisolated static func media(url: String, title: String) -> BrowserMedia? {
        guard let components = URLComponents(string: url), let host = components.host?.lowercased(),
              components.path == "/watch", let id = components.queryItems?.first(where: { $0.name == "v" })?.value,
              !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        let service: String, suffix: String
        if host == "music.youtube.com" { service = "YouTube Music"; suffix = " - YouTube Music" }
        else if host == "youtube.com" || host.hasSuffix(".youtube.com") { service = "YouTube"; suffix = " - YouTube" }
        else { return nil }
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // YouTube puts the notification count in front: "(3) Title".
        if text.hasPrefix("("), let close = text.firstIndex(of: ")"), text[text.index(after: text.startIndex)..<close].allSatisfy(\.isNumber) {
            text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        if text.hasSuffix(suffix) { text = String(text.dropLast(suffix.count)) }
        // YouTube Music's tab title never names the song: the title then comes from oEmbed.
        if text == "YouTube" || text == "YouTube Music" { text = "" }
        return BrowserMedia(videoID: id, title: text, service: service, cover: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }

    nonisolated static func oEmbedURL(for videoID: String) -> URL? {
        var components = URLComponents(string: "https://www.youtube.com/oembed")
        components?.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoID)"),
                                  URLQueryItem(name: "format", value: "json")]
        return components?.url
    }

    /// Title and author; YouTube Music's auto-made artist channels end in " - Topic", which is dropped.
    nonisolated static func oEmbed(from data: Data) -> (title: String, author: String)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String else { return nil }
        var author = (json["author_name"] as? String) ?? ""
        if author.hasSuffix(" - Topic") { author = String(author.dropLast(" - Topic".count)) }
        return (title, author)
    }

    nonisolated static func content(_ media: BrowserMedia) -> IslandContent {
        let subtitle = media.author.isEmpty ? media.service : media.author
        var content = IslandContent(icon: "play.rectangle", title: media.title, subtitle: subtitle, tint: "#FF3B30")
        content.style = .media
        content.image = media.cover
        content.playing = true
        return content
    }
}
