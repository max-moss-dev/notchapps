import AppKit
import Foundation

/// A song as Spotify's desktop app announces it.
struct SpotifyTrack: Equatable, Sendable {
    enum State: String, Sendable { case playing = "Playing", paused = "Paused", stopped = "Stopped" }
    var uri: String
    var title: String
    var artist: String
    var album: String
    var state: State
}

/// Spotify desktop: the app posts the distributed notification `com.spotify.client.PlaybackStateChanged` on every
/// song change, play and pause. No account, no permission. A song the user starts in Spotify (Spotify in front) flies
/// from Spotify's window into the notch as the announcement; other changes, pausing and resuming only update. The cover comes from Spotify's public
/// oEmbed endpoint (no key), because the notification carries none.
@MainActor
final class SpotifyIntegration: StatusIntegration {
    let id = "spotify"
    let name = "Spotify"
    let icon = "music.note"
    let summary = "The song that plays in Spotify, flying into the notch when it changes."
    let category = IntegrationCategory.music
    var badgeBundleID: String? { "com.spotify.client" }
    let auth = IntegrationAuth.none
    var isAuthorized: Bool { true }

    static let notification = Notification.Name("com.spotify.client.PlaybackStateChanged")
    static let bundleID = "com.spotify.client"
    static let tint = "#1DB954"

    private var observer: NSObjectProtocol?
    private var lastURI: String?
    private var covers: [String: String] = [:]
    /// Newest event wins: a slow cover lookup of an older song must not land after a newer one.
    private var generation = 0

    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: Self.notification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo
            MainActor.assumeIsolated { self?.handle(info) }
        }
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        lastURI = nil
        generation += 1
    }

    private func handle(_ info: [AnyHashable: Any]?) {
        guard let track = Self.track(from: info) else { return }
        generation += 1
        let mine = generation
        let island = IslandService.shared
        switch track.state {
        case .stopped:
            lastURI = nil
            island.end(appID: sourceID)
        case .paused:
            island.update(appID: sourceID, key: "song", content: Self.content(track, cover: covers[track.uri]))
        case .playing:
            let changed = track.uri != lastURI
            lastURI = track.uri
            Task { @MainActor in
                let cover = await self.cover(for: track.uri)
                guard mine == self.generation else { return }
                let content = Self.content(track, cover: cover)
                // Flies only when the user changed the song in Spotify itself; one that follows on its own, or one
                // skipped with the media keys from another app, only updates.
                if changed, FlightSource.isFrontmost([Self.bundleID]) {
                    await IslandFlight.fly(from: FlightSource.rect(forBundleIDs: [Self.bundleID]), picture: nil, sourceID: self.sourceID,
                                           landing: ("song", content))
                } else {
                    island.update(appID: self.sourceID, key: "song", content: content)
                }
            }
        }
    }

    /// A click on the song's row brings Spotify forward.
    func perform(_ actionID: String, key: String) {
        guard actionID == "open" else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.activate()
    }

    private func cover(for uri: String) async -> String? {
        if let cached = covers[uri] { return cached }
        guard let endpoint = Self.oEmbedURL(for: uri) else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 4)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let url = Self.thumbnail(from: data) else { return nil }
        covers[uri] = url
        if covers.count > 40 { covers = [uri: url] }
        return url
    }

    // MARK: Parsing (pure, tested)

    nonisolated static func track(from info: [AnyHashable: Any]?) -> SpotifyTrack? {
        guard let info, let state = (info["Player State"] as? String).flatMap(SpotifyTrack.State.init(rawValue:)) else { return nil }
        let uri = (info["Track ID"] as? String) ?? ""
        let title = (info["Name"] as? String) ?? ""
        guard state == .stopped || (!uri.isEmpty && !title.isEmpty) else { return nil }
        return SpotifyTrack(uri: uri, title: title, artist: (info["Artist"] as? String) ?? "", album: (info["Album"] as? String) ?? "", state: state)
    }

    nonisolated static func content(_ track: SpotifyTrack, cover: String?) -> IslandContent {
        var content = IslandContent(icon: "music.note", title: track.title,
                                    subtitle: track.artist.isEmpty ? track.album : track.artist, tint: tint)
        content.style = .media
        content.image = cover
        content.playing = track.state == .playing
        return content
    }

    /// `spotify:track:ID` becomes the oEmbed lookup for `https://open.spotify.com/track/ID`; ads and local files have none.
    nonisolated static func oEmbedURL(for uri: String) -> URL? {
        let parts = uri.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == "spotify", ["track", "episode"].contains(parts[1]),
              parts[2].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        var components = URLComponents(string: "https://open.spotify.com/oembed")
        components?.queryItems = [URLQueryItem(name: "url", value: "https://open.spotify.com/\(parts[1])/\(parts[2])")]
        return components?.url
    }

    nonisolated static func thumbnail(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = json["thumbnail_url"] as? String, url.hasPrefix("https://") else { return nil }
        return url
    }
}
