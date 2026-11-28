import AppKit
import Foundation

/// What plays on this Mac, whoever plays it.
struct NowPlayingTrack: Equatable {
    var title: String
    var artist: String?
    var album: String?
    var duration: Double?
    /// Seconds into the track at `measuredAt`.
    var elapsed: Double?
    var measuredAt: Date
    var playing: Bool
    var rate: Double = 1
    var appName: String?
    var bundleID: String?
    var artwork: Data?

    /// The same song, whatever its position.
    var identity: String { [bundleID ?? "", title, artist ?? "", album ?? ""].joined(separator: "\u{1}") }

    func position(at now: Date) -> Double? {
        guard let elapsed else { return nil }
        let moved = playing ? now.timeIntervalSince(measuredAt) * (rate > 0 ? rate : 1) : 0
        let value = max(0, elapsed + moved)
        return duration.map { min(value, $0) } ?? value
    }

    /// Reads the system's dictionary (keys of the MediaRemote framework). Nil when it names nothing.
    static func parse(_ info: [String: Any], playing: Bool?, now: Date = Date()) -> NowPlayingTrack? {
        func text(_ key: String) -> String? {
            let value = (info["kMRMediaRemoteNowPlayingInfo" + key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        func number(_ key: String) -> Double? {
            let value = (info["kMRMediaRemoteNowPlayingInfo" + key] as? NSNumber)?.doubleValue
            return value.flatMap { $0.isFinite ? $0 : nil }
        }
        guard let title = text("Title") else { return nil }
        let rate = number("PlaybackRate")
        return NowPlayingTrack(
            title: title, artist: text("Artist"), album: text("Album"),
            duration: number("Duration").flatMap { $0 > 0 ? $0 : nil },
            elapsed: number("ElapsedTime").map { max(0, $0) },
            measuredAt: info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date ?? now,
            playing: playing ?? ((rate ?? 0) > 0), rate: rate.flatMap { $0 > 0 ? $0 : nil } ?? 1,
            artwork: info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data)
    }
}

/// The system's "now playing" (what Control Center shows): Apple Music, Spotify, videos and music in browsers, and any
/// player that tells macOS what it plays. It comes from the private MediaRemote framework, loaded at run time; where
/// macOS no longer answers (15.4 and later), the service stays quiet and the music integrations can be used instead.
@MainActor
final class NowPlayingService: ObservableObject {
    static let shared = NowPlayingService()

    @Published private(set) var track: NowPlayingTrack?
    @Published private(set) var artwork: NSImage?
    /// Earlier tracks, newest first.
    @Published private(set) var history: [NowPlayingTrack] = []

    private typealias Register = @convention(c) (DispatchQueue) -> Void
    private typealias GetInfo = @convention(c) (DispatchQueue, @escaping @convention(block) (NSDictionary?) -> Void) -> Void
    private typealias GetPID = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void
    private typealias GetPlaying = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    private typealias SendCommand = @convention(c) (UInt32, NSDictionary?) -> Bool
    private typealias SetElapsed = @convention(c) (Double) -> Void

    private struct Remote {
        let register: Register
        let info: GetInfo
        let pid: GetPID
        let playing: GetPlaying
        let send: SendCommand
        let seek: SetElapsed
    }

    private static let remote: Remote? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let register = symbol("MRMediaRemoteRegisterForNowPlayingNotifications", Register.self),
              let info = symbol("MRMediaRemoteGetNowPlayingInfo", GetInfo.self),
              let pid = symbol("MRMediaRemoteGetNowPlayingApplicationPID", GetPID.self),
              let playing = symbol("MRMediaRemoteGetNowPlayingApplicationIsPlaying", GetPlaying.self),
              let send = symbol("MRMediaRemoteSendCommand", SendCommand.self),
              let seek = symbol("MRMediaRemoteSetElapsedTime", SetElapsed.self) else { return nil }
        return Remote(register: register, info: info, pid: pid, playing: playing, send: send, seek: seek)
    }()

    var available: Bool { Self.remote != nil }

    enum Command: String {
        case toggle, next, previous

        var code: UInt32 { self == .toggle ? 2 : self == .next ? 4 : 5 }
    }

    /// A paused track leaves the closed island after this long; the Media page keeps it.
    static let pausedLinger: TimeInterval = 90

    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var running = false
    private var pausedSince: Date?
    private var published: IslandContent?
    private var artworkKey = ""
    private var thumbnail: String?
    private var refreshPending = false

    /// Starts or stops with the Media switch and the app being in the island.
    func sync(store: AppStore) {
        let wanted = (store.settings.islandMedia ?? true) && IslandService.shared.app(.media, in: store) != nil
        if wanted { start() } else { stop() }
    }

    private func start() {
        guard !running, let remote = Self.remote else { return }
        running = true
        remote.register(.main)
        for name in ["kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                     "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                     "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"] {
            observers.append(NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            })
        }
        // Some players change position or state without a notification.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    private func stop() {
        guard running else { return }
        running = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        timer?.invalidate()
        timer = nil
        track = nil
        artwork = nil
        publish()
    }

    /// Several notifications arrive together on a track change: one look, a moment later.
    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self?.refreshPending = false
            self?.refresh()
        }
    }

    private func refresh() {
        guard running, let remote = Self.remote else { return }
        remote.info(.main) { [weak self] dictionary in
            MainActor.assumeIsolated {
                let info = dictionary as? [String: Any] ?? [:]
                remote.playing(.main) { playing in
                    remote.pid(.main) { pid in
                        MainActor.assumeIsolated { self?.take(info, playing: playing, pid: pid) }
                    }
                }
            }
        }
    }

    private func take(_ info: [String: Any], playing: Bool, pid: Int32) {
        guard running else { return }
        var next = NowPlayingTrack.parse(info, playing: playing)
        if next != nil, pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
            next?.appName = app.localizedName
            next?.bundleID = app.bundleIdentifier
        }
        if let old = track, let new = next, old.identity == new.identity {
            // The artwork often arrives a moment after the title, and is not sent every time.
            if new.artwork == nil { next?.artwork = old.artwork }
        } else if let old = track {
            history.removeAll { $0.identity == old.identity || $0.identity == next?.identity }
            history.insert(old, at: 0)
            history = Array(history.prefix(8))
        }
        if next?.playing == true || next == nil { pausedSince = nil }
        // Something already paused when first seen is not a running process: only the Media page shows it.
        else if track == nil { pausedSince = .distantPast }
        else if pausedSince == nil { pausedSince = Date() }
        if next != track { track = next }
        let key = next.map { "\($0.identity)\u{1}\($0.artwork?.count ?? 0)" } ?? ""
        if key != artworkKey {
            artworkKey = key
            artwork = next?.artwork.flatMap(NSImage.init(data:))
            thumbnail = artwork.flatMap(Self.thumbnail)
        }
        publish()
    }

    /// The track as the island's activity; ends it when nothing plays, or a pause has lasted.
    private func publish() {
        let store = AppStore.shared
        let island = IslandService.shared
        guard let app = store.allMiniApps.first(where: { $0.nativeApp == .media }) else { return }
        let lingered = pausedSince.map { Date().timeIntervalSince($0) > Self.pausedLinger } ?? false
        guard running, let track, !lingered else {
            if published != nil { published = nil; island.end(appID: app.id, announceStop: false) }
            return
        }
        var content = IslandContent(icon: "music.note", title: track.title,
                                    subtitle: [track.artist, track.appName].compactMap { $0 }.first,
                                    tint: "#FF6F8B",
                                    actions: [.init(id: "previous", title: "Previous", icon: "backward.fill"),
                                              .init(id: "toggle", title: track.playing ? "Pause" : "Play",
                                                    icon: track.playing ? "pause.fill" : "play.fill"),
                                              .init(id: "next", title: "Next", icon: "forward.fill")])
        content.style = .media
        content.playing = track.playing
        content.image = thumbnail
        content.badge = track.bundleID.flatMap { AppIconService.dataURL(pid: nil, bundleIdentifier: $0, path: nil, size: 32) }
        if let duration = track.duration, let position = track.position(at: Date()) {
            content.duration = duration
            // In whole percents, so a playing song does not redraw the island on every look.
            content.progress = (position / duration * 100).rounded() / 100
        }
        guard content != published else { return }
        published = content
        island.update(appID: app.id, key: "now", content: content)
    }

    static func thumbnail(_ image: NSImage) -> String? {
        let side = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        // Filled and centred: a video's wide picture is cropped to the square.
        let scale = max(CGFloat(side) / size.width, CGFloat(side) / size.height)
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: (CGFloat(side) - drawn.width) / 2, y: (CGFloat(side) - drawn.height) / 2,
                              width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
            .map { "data:image/jpeg;base64," + $0.base64EncodedString() }
    }

    // MARK: Controls

    func perform(_ command: Command) {
        _ = Self.remote?.send(command.code, nil)
        // Shown at once; the player's own news follows.
        if command == .toggle, var next = track {
            next.elapsed = next.position(at: Date())
            next.measuredAt = Date()
            next.playing.toggle()
            track = next
            pausedSince = next.playing ? nil : Date()
            publish()
        }
        scheduleRefresh()
    }

    func seek(to seconds: Double) {
        guard var next = track else { return }
        Self.remote?.seek(max(0, seconds))
        next.elapsed = max(0, seconds)
        next.measuredAt = Date()
        track = next
        publish()
    }

    /// Brings the player to the front.
    func openPlayer() {
        guard let id = track?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
