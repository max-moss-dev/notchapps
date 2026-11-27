import AppKit
import Darwin
import Foundation

/// What a browser tab plays, as the NotchApps browser extension reports it (from the site's Media Session and its
/// <video>/<audio>).
struct BrowserTabMedia: Equatable, Sendable {
    var tab: Int
    var title: String
    var artist: String
    var album: String
    var artwork: String?
    var playing: Bool
    var duration: Double?
    var position: Double?
    var site: String
    var canNext: Bool
    var canPrevious: Bool
    /// "media" (music, video) or "timer" (a Productive timer): which integration shows the tab.
    var kind = "media"
    /// For a running timer: when it counts from, in ms since 1970 (already minus the time logged on its entry).
    var startedAt: Double?
    /// A timer's id, so a new timer on the same task counts as new.
    var trackID: String?
    /// Minutes logged today, when the page told.
    var todayMinutes: Double?
    /// A Productive timer's task, its estimate and the time worked on it so far (minutes), and when this run began (ms).
    var taskID: String?
    /// The budget line (Productive service) a timer without a task logs to.
    var serviceID: String?
    /// What a NotchApps limit hangs on: the Productive task; for a timer without one (a budget line and a note) the line
    /// plus the note with spacing and case ignored. Limits are a NotchApps feature, so every timer can have one.
    var limitKey: String {
        if let taskID { return taskID }
        let words = title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "s:\(serviceID ?? "")|\(words)"
    }
    var estimateMinutes: Double?
    var workedMinutes: Double?
    var runStartedAt: Double?
    /// Minutes already logged on the timer's time entry (what a timer without a task counts from).
    var entryMinutes: Double?
    /// The tab's window, in Core Graphics screen points (origin top left of the main display).
    var window: CGRect?
    var browserPID: pid_t?
    /// Set only on the message where the user started this song or video in the focused window: where it was clicked.
    var flight: BrowserFlight?

    /// Same song or video (position and play state aside).
    func sameTrack(as other: BrowserTabMedia) -> Bool {
        tab == other.tab && title == other.title && artist == other.artist && site == other.site
    }
}

/// Where a song or video the user started was clicked: the element's box in CSS pixels of the tab's viewport, the
/// viewport's size, the page's device pixel ratio, and a picture of the element taken at the click (a JPEG data URL).
struct BrowserFlight: Equatable, Sendable {
    var rect: CGRect
    var viewport: CGSize
    var devicePixelRatio: Double
    var picture: String?
    /// Why there is no picture, as the extension saw it (for the log).
    var error: String?

    /// The element on screen (Core Graphics points, origin top left of the main display), from the tab's window
    /// bounds. Page zoom is the pixel ratio over the screen's backing scale. The browser's own bars are taken to sit
    /// above the page and, when the window is wider than the page, on its left (a sidebar).
    func screenRect(window: CGRect, backingScale: CGFloat) -> CGRect {
        let zoom = backingScale > 0 && devicePixelRatio > 0 ? devicePixelRatio / Double(backingScale) : 1
        let width = viewport.width * zoom, height = viewport.height * zoom
        let left = window.minX + max(0, window.width - width)
        let top = window.minY + max(0, window.height - height)
        let rect = CGRect(x: left + rect.minX * zoom, y: top + rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
        return rect.intersection(window).isNull ? rect : rect.intersection(window)
    }

    /// The picture, decoded.
    var image: NSImage? {
        guard let picture, picture.hasPrefix("data:image/"), let comma = picture.firstIndex(of: ","),
              let data = Data(base64Encoded: String(picture[picture.index(after: comma)...])) else { return nil }
        return NSImage(data: data)
    }
}

/// The app's end of the browser extension: a Unix socket (`media.sock`, 0600) that the extension's native messaging
/// host (`NotchAppsMediaHost`, inside the app bundle) keeps open, one JSON object per line both ways. Also writes the
/// host's manifest into each Chromium browser's NativeMessagingHosts folder, so the extension can reach it.
@MainActor
final class BrowserMediaBridge {
    static let shared = BrowserMediaBridge()
    nonisolated static let hostName = "app.notchapps.media"
    /// Fixed by the `key` in browser-extension/chromium/manifest.json.
    nonisolated static let extensionID = "ojpimpmdakbmpmigoffeppldcmnmoadi"

    static var socketURL: URL { IslandIngress.folder.appendingPathComponent("media.sock") }

    /// Called on the main actor for each tab change; nil media means the tab stopped having any.
    private var observers: [String: (Int, BrowserTabMedia?) -> Void] = [:]

    /// Several integrations listen (music and video, Productive timer); each ignores the kinds that are not its own.
    func observe(_ owner: String, _ handler: @escaping (Int, BrowserTabMedia?) -> Void) { observers[owner] = handler }
    func stopObserving(_ owner: String) { observers[owner] = nil }
    private func notify(_ tab: Int, _ media: BrowserTabMedia?) { for handler in observers.values { handler(tab, media) } }
    /// Whether a browser's host is connected now.
    private(set) var connections: [Int32: pid_t?] = [:]
    var isConnected: Bool { !connections.isEmpty }
    private var tabClient: [Int: Int32] = [:]
    private var lastLogged: [Int: String] = [:]
    private var server: MediaSocketServer?

    private init() {}

    func start() {
        guard server == nil else { return }
        installHostManifests()
        let server = MediaSocketServer(path: Self.socketURL.path) { client, line in
            Task { @MainActor in BrowserMediaBridge.shared.receive(line, from: client) }
        } closed: { client in
            Task { @MainActor in BrowserMediaBridge.shared.disconnected(client) }
        }
        do {
            try server.start()
            self.server = server
        } catch {
            AppLog.error("Browser media socket did not start: \(error.localizedDescription)", source: "integration")
        }
    }

    /// Asks the tab to play/pause (`toggle`), skip (`next`, `previous`) or come forward (`open`).
    func send(_ action: String, tab: Int) {
        guard let client = tabClient[tab] else { return }
        // Every command the app sends a tab is logged, so a timer that stops by itself can be traced to its cause.
        AppLog.info("Browser command \"\(action)\" sent to tab \(tab)", source: "integration")
        server?.send(["type": "command", "tab": tab, "action": action], to: client)
    }

    private func receive(_ line: Data, from client: Int32) {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        switch message["type"] as? String {
        case "hello":
            connections[client] = (message["browserPID"] as? Int).map { pid_t($0) }
        case "state", "gone":
            if connections[client] == nil { connections[client] = .some(nil) }
            guard let tab = message["tab"] as? Int else { return }
            let media = Self.media(from: message, browserPID: connections[client] ?? nil)
            if let media, media.title != lastLogged[tab] || media.flight != nil {
                lastLogged[tab] = media.title
                let how = media.flight == nil ? "" : media.flight?.picture == nil
                    ? ", started by the user (no picture: \(media.flight?.error ?? "no element"))" : ", started by the user (with picture)"
                AppLog.info("Browser \(media.kind): \(media.site) \(media.playing ? "playing" : "paused") \"\(media.title)\"\(how)", source: "integration")
            } else if media == nil, lastLogged.removeValue(forKey: tab) != nil {
                AppLog.info("Browser media: tab \(tab) has none", source: "integration")
            }
            if media == nil { tabClient[tab] = nil } else { tabClient[tab] = client }
            notify(tab, media)
        case "meeting":
            if connections[client] == nil { connections[client] = .some(nil) }
            guard let tab = message["tab"] as? Int else { return }
            meetingTabs[tab] = message["meeting"] is NSNull || message["meeting"] == nil ? nil : client
            MeetingTracker.shared.receive(tab: tab, meeting: message["meeting"] as? [String: Any])
        case "diag":
            // What a Productive page's traffic looks like, from the extension. Logged when what matters changes (the timer, an
            // error, the extension's version), not for every request count, and the list of paths only the first time.
            guard var diag = message["diag"] as? [String: Any] else { return }
            diag["requests"] = nil
            diag["api"] = nil
            diag["timerAnswers"] = nil
            let paths = diag.removeValue(forKey: "paths")
            guard let data = try? JSONSerialization.data(withJSONObject: diag, options: [.sortedKeys]),
                  let text = String(data: data, encoding: .utf8), lastDiag != text else { return }
            lastDiag = text
            var line = "Browser page diagnostics: \(String(text.prefix(700)))"
            if !loggedPaths, let paths, let pathData = try? JSONSerialization.data(withJSONObject: paths), let list = String(data: pathData, encoding: .utf8) {
                loggedPaths = true
                line += " paths=\(String(list.prefix(1500)))"
            }
            AppLog.info(line, source: "integration")
        default:
            break
        }
    }

    private var lastDiag = ""
    private var loggedPaths = false

    /// Tabs in a call, by the connection that reported them.
    private var meetingTabs: [Int: Int32] = [:]

    private func disconnected(_ client: Int32) {
        connections[client] = nil
        let gone = meetingTabs.filter { $0.value == client }.map(\.key)
        for tab in gone { meetingTabs[tab] = nil }
        if !gone.isEmpty { MeetingTracker.shared.disconnected(tabs: gone) }
        for (tab, owner) in tabClient where owner == client {
            tabClient[tab] = nil
            notify(tab, nil)
        }
    }

    // MARK: Host manifests

    /// NativeMessagingHosts folders of the Chromium browsers, under ~/Library/Application Support. A browser that was
    /// never run has no folder and is skipped.
    static let browserFolders = [
        "Google/Chrome", "Google/Chrome Beta", "Chromium", "BraveSoftware/Brave-Browser", "Microsoft Edge", "Vivaldi",
        "Arc/User Data", "Dia/User Data",
    ]

    private func installHostManifests() {
        let host = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/NotchAppsMediaHost")
        guard FileManager.default.isExecutableFile(atPath: host.path) else {
            AppLog.warn("Browser extension host missing (not running from the app bundle)", source: "integration")
            return
        }
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        guard let data = Self.hostManifest(hostPath: host.path) else { return }
        for folder in Self.browserFolders {
            let base = support.appendingPathComponent(folder, isDirectory: true)
            guard FileManager.default.fileExists(atPath: base.path) else { continue }
            let dir = base.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            let file = dir.appendingPathComponent("\(Self.hostName).json")
            if (try? Data(contentsOf: file)) == data { continue }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } catch {
                AppLog.warn("Could not register the browser extension host for \(folder): \(error.localizedDescription)", source: "integration")
            }
        }
    }

    // MARK: Parsing (pure, tested)

    nonisolated static func hostManifest(hostPath: String) -> Data? {
        try? JSONSerialization.data(withJSONObject: [
            "name": hostName,
            "description": "NotchApps browser media",
            "path": hostPath,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    nonisolated static func media(from message: [String: Any], browserPID: pid_t?) -> BrowserTabMedia? {
        guard message["type"] as? String == "state", let tab = message["tab"] as? Int,
              let state = message["state"] as? [String: Any] else { return nil }
        func text(_ key: String, _ limit: Int) -> String {
            String(((state[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        }
        let title = text("title", 200)
        guard !title.isEmpty else { return nil }
        // Only covers the island can load (https or an image data URL), and not huge ones.
        var artwork = (state["artwork"] as? String).flatMap { $0.count <= 400_000 ? $0 : nil }
        if let art = artwork, !(art.hasPrefix("https://") || art.hasPrefix("data:image/")) { artwork = nil }
        var window: CGRect?
        if let w = message["window"] as? [String: Any], let left = (w["left"] as? NSNumber)?.doubleValue,
           let top = (w["top"] as? NSNumber)?.doubleValue, let width = (w["width"] as? NSNumber)?.doubleValue,
           let height = (w["height"] as? NSNumber)?.doubleValue, width > 0, height > 0, w["state"] as? String != "minimized" {
            window = CGRect(x: left, y: top, width: width, height: height)
        }
        var flight: BrowserFlight?
        if let f = message["flight"] as? [String: Any] {
            // The clicked element's box; a key press may come without one (the card then flies from the window).
            var rect = CGRect.zero, viewport = CGSize.zero
            if let r = f["rect"] as? [String: Any], let v = f["inner"] as? [String: Any],
               let x = (r["x"] as? NSNumber)?.doubleValue, let y = (r["y"] as? NSNumber)?.doubleValue,
               let w = (r["w"] as? NSNumber)?.doubleValue, let h = (r["h"] as? NSNumber)?.doubleValue,
               let vw = (v["w"] as? NSNumber)?.doubleValue, let vh = (v["h"] as? NSNumber)?.doubleValue,
               w > 0, h > 0, vw > 0, vh > 0 {
                rect = CGRect(x: x, y: y, width: w, height: h)
                viewport = CGSize(width: vw, height: vh)
            }
            let picture = (f["picture"] as? String).flatMap { $0.hasPrefix("data:image/") && $0.count <= 1_500_000 ? $0 : nil }
            flight = BrowserFlight(rect: rect, viewport: viewport, devicePixelRatio: (f["dpr"] as? NSNumber)?.doubleValue ?? 2,
                                   picture: rect == .zero ? nil : picture, error: (f["error"] as? String).map { String($0.prefix(200)) })
        }
        func number(_ key: String) -> Double? {
            guard let value = (state[key] as? NSNumber)?.doubleValue, value.isFinite, value >= 0 else { return nil }
            return value
        }
        return BrowserTabMedia(tab: tab, title: title, artist: text("artist", 120), album: text("album", 120), artwork: artwork,
                               playing: state["playing"] as? Bool ?? false, duration: number("duration"), position: number("position"),
                               site: text("site", 100), canNext: state["canNext"] as? Bool ?? false,
                               canPrevious: state["canPrevious"] as? Bool ?? false,
                               kind: ["timer", "notion", "artifact"].contains(state["kind"] as? String ?? "") ? state["kind"] as! String : "media",
                               startedAt: (state["startedAt"] as? NSNumber)?.doubleValue.nilIfNotFinite,
                               trackID: (state["timerId"] as? String).map { String($0.prefix(40)) },
                               todayMinutes: number("todayMinutes"), taskID: (state["taskId"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(40)) },
                               serviceID: (state["serviceId"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(40)) },
                               estimateMinutes: number("estimateMinutes"), workedMinutes: number("workedMinutes"),
                               runStartedAt: (state["runStartedAt"] as? NSNumber)?.doubleValue.nilIfNotFinite,
                               entryMinutes: number("entryMinutes"),
                               window: window, browserPID: browserPID, flight: flight)
    }
}

/// A Unix socket whose clients stay connected: lines in, lines out.
final class MediaSocketServer: @unchecked Sendable {
    private let path: String
    private let onLine: @Sendable (Int32, Data) -> Void
    private let onClose: @Sendable (Int32) -> Void
    private let queue = DispatchQueue(label: "notchapps.media.socket", attributes: .concurrent)
    private let writeQueue = DispatchQueue(label: "notchapps.media.socket.write")
    private var listener: Int32 = -1
    private var source: DispatchSourceRead?

    init(path: String, onLine: @escaping @Sendable (Int32, Data) -> Void, closed: @escaping @Sendable (Int32) -> Void) {
        self.path = path
        self.onLine = onLine
        self.onClose = closed
    }

    func start() throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            path.withCString { name in _ = strncpy(buffer.baseAddress!.assumingMemoryBound(to: CChar.self), name, capacity - 1) }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { close(listener); throw POSIXError(.init(rawValue: errno) ?? .EADDRINUSE) }
        chmod(path, 0o600)
        guard listen(listener, 8) == 0 else { close(listener); throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptOne() }
        source.resume()
        self.source = source
    }

    private func acceptOne() {
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return }
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        Thread.detachNewThread { [weak self] in self?.serve(client) }
    }

    private func serve(_ client: Int32) {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(client, &buffer, buffer.count)
            if count <= 0 { break }
            pending.append(buffer, count: count)
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = pending.subdata(in: pending.startIndex..<newline)
                pending.removeSubrange(pending.startIndex...newline)
                if !line.isEmpty { onLine(client, line) }
            }
            // A line this long is not ours.
            if pending.count > 2_000_000 { break }
        }
        writeQueue.sync { _ = close(client) }
        onClose(client)
    }

    func send(_ object: [String: Any], to client: Int32) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(UInt8(ascii: "\n"))
        writeQueue.async {
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let written = write(client, raw.baseAddress! + offset, raw.count - offset)
                    if written <= 0 { break }
                    offset += written
                }
            }
        }
    }
}

private extension Double {
    var nilIfNotFinite: Double? { isFinite ? self : nil }
}
