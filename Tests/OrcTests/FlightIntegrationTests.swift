import CoreGraphics
import Foundation
import Testing
@testable import Orc

@Suite struct FlightIntegrationTests {
    // MARK: Spotify

    @Test func spotifyNotificationIsParsed() {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Track ID": "spotify:track:4uLU6hMCjMI75M1A2tKUQC",
                                        "Name": "Never Gonna Give You Up", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody"]
        let track = SpotifyIntegration.track(from: info)
        #expect(track?.title == "Never Gonna Give You Up")
        #expect(track?.state == .playing)
        let content = SpotifyIntegration.content(track!, cover: "https://i.scdn.co/x.jpg")
        #expect(content.style == .media)
        #expect(content.subtitle == "Rick Astley")
        #expect(content.playing == true)
        #expect(content.image == "https://i.scdn.co/x.jpg")
    }

    @Test func spotifyStoppedNeedsNoTrackButPlayingDoes() {
        #expect(SpotifyIntegration.track(from: ["Player State": "Stopped"])?.state == .stopped)
        #expect(SpotifyIntegration.track(from: ["Player State": "Playing"]) == nil)
        #expect(SpotifyIntegration.track(from: ["Player State": "Dancing", "Track ID": "x", "Name": "y"]) == nil)
        #expect(SpotifyIntegration.track(from: nil) == nil)
    }

    @Test func spotifyOEmbed() {
        #expect(SpotifyIntegration.oEmbedURL(for: "spotify:track:4uLU6hMCjMI75M1A2tKUQC")?.absoluteString
                == "https://open.spotify.com/oembed?url=https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC")
        #expect(SpotifyIntegration.oEmbedURL(for: "spotify:ad:123") == nil)
        #expect(SpotifyIntegration.oEmbedURL(for: "spotify:local:a:b:c") == nil)
        #expect(SpotifyIntegration.thumbnail(from: Data(#"{"thumbnail_url":"https://image-cdn.spotify.com/a"}"#.utf8)) == "https://image-cdn.spotify.com/a")
        #expect(SpotifyIntegration.thumbnail(from: Data(#"{"thumbnail_url":"http://x"}"#.utf8)) == nil)
    }

    // MARK: Browser

    @Test func youtubeMusicTitleBecomesMedia() {
        let media = BrowserMusicIntegration.media(url: "https://music.youtube.com/watch?v=abc_123-X&list=RD", title: "Song Name - YouTube Music")
        #expect(media?.title == "Song Name")
        #expect(media?.service == "YouTube Music")
        #expect(media?.cover == "https://i.ytimg.com/vi/abc_123-X/mqdefault.jpg")
    }

    @Test func youtubeTitleDropsCountAndSuffix() {
        let media = BrowserMusicIntegration.media(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", title: "(3) A video - YouTube")
        #expect(media?.title == "A video")
        #expect(media?.service == "YouTube")
    }

    @Test func nonWatchPagesAreIgnored() {
        #expect(BrowserMusicIntegration.media(url: "https://music.youtube.com/", title: "YouTube Music") == nil)
        // YouTube Music's tab title is only the service's name: the song comes from oEmbed.
        let music = BrowserMusicIntegration.media(url: "https://music.youtube.com/watch?v=vyh8pQ-XwRQ&list=RD", title: "YouTube Music")
        #expect(music?.videoID == "vyh8pQ-XwRQ")
        #expect(music?.title == "")
        #expect(BrowserMusicIntegration.media(url: "https://www.youtube.com/shorts/abc", title: "x - YouTube") == nil)
        #expect(BrowserMusicIntegration.media(url: "https://evil.example/watch?v=abc", title: "x - YouTube") == nil)
        #expect(BrowserMusicIntegration.media(url: "https://www.youtube.com/watch?v=a$b", title: "x") == nil)
    }

    @Test func youtubeOEmbedDropsTopicSuffix() {
        let data = Data(#"{"title":"Song","author_name":"Artist - Topic","thumbnail_url":"https://i.ytimg.com/vi/x/hqdefault.jpg"}"#.utf8)
        #expect(BrowserMusicIntegration.oEmbed(from: data)?.author == "Artist")
        #expect(BrowserMusicIntegration.oEmbed(from: data)?.title == "Song")
        #expect(BrowserMusicIntegration.oEmbed(from: Data("{}".utf8)) == nil)
        #expect(BrowserMusicIntegration.oEmbedURL(for: "abc")?.absoluteString == "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v%3Dabc&format=json")
        var media = BrowserMedia(videoID: "x", title: "Song", service: "YouTube Music", cover: "c")
        #expect(BrowserMusicIntegration.content(media).subtitle == "YouTube Music")
        media.author = "Artist"
        #expect(BrowserMusicIntegration.content(media).subtitle == "Artist")
    }

    @Test func scriptOutputIsSplitIntoTabs() {
        let tabs = BrowserMusicIntegration.tabs(in: "https://music.youtube.com/watch?v=a\tOne - YouTube Music\nhttps://www.youtube.com/watch?v=b\tTwo\twith tab\n\n")
        #expect(tabs.count == 2)
        #expect(tabs[1].title == "Two\twith tab")
    }

    // MARK: Notion

    @Test func notionDatabaseIDFromAddress() {
        let id = "0123456789abcdef0123456789abcdef"
        #expect(NotionIntegration.databaseID(from: "https://www.notion.so/team/Tasks-\(id)?v=fedcba9876543210fedcba9876543210") == id)
        #expect(NotionIntegration.databaseID(from: "01234567-89ab-cdef-0123-456789abcdef") == id)
        #expect(NotionIntegration.databaseID(from: id.uppercased()) == id)
        #expect(NotionIntegration.databaseID(from: "nonsense") == nil)
    }

    @Test func notionTasksSkipDoneAndReadDates() {
        let json = """
        {"results": [
         {"id": "p1", "url": "https://www.notion.so/p1", "properties": {
            "Name": {"type": "title", "title": [{"plain_text": "Write "}, {"plain_text": "report"}]},
            "Status": {"type": "status", "status": {"name": "In progress"}},
            "Due": {"type": "date", "date": {"start": "2026-11-16"}}}},
         {"id": "p2", "properties": {
            "Name": {"type": "title", "title": [{"plain_text": "Old"}]},
            "Status": {"type": "status", "status": {"name": "Done"}}}},
         {"id": "p3", "properties": {
            "Task": {"type": "title", "title": [{"plain_text": "Ticked"}]},
            "Done": {"type": "checkbox", "checkbox": true}}},
         {"id": "p4", "archived": true, "properties": {"Name": {"type": "title", "title": [{"plain_text": "Gone"}]}}},
         {"id": "p5", "properties": {"Name": {"type": "title", "title": []}}}
        ]}
        """
        let tasks = NotionIntegration.tasks(from: Data(json.utf8))
        #expect(tasks.map(\.id) == ["p1"])
        #expect(tasks[0].title == "Write report")
        #expect(tasks[0].due != nil)
        #expect(tasks[0].hasTime == false)
        #expect(tasks[0].url?.absoluteString == "https://www.notion.so/p1")
        #expect(NotionIntegration.tasks(from: Data("{}".utf8)).isEmpty)
    }

    // MARK: Flights

    @Test func onlyTasksNewSinceLastPollFly() {
        #expect(TaskRows.newKeys(previous: nil, current: ["task-a", "task-b"]).isEmpty)
        #expect(TaskRows.newKeys(previous: ["task-a"], current: ["task-a", "task-b"]) == ["task-b"])
        #expect(TaskRows.newKeys(previous: ["task-a"], current: ["task-a"]).isEmpty)
    }

    @Test func windowBoundsKeepRealWindowsOfTheAppFrontFirst() {
        func window(pid: Int, layer: Int = 0, alpha: Double = 1, x: Double, w: Double = 800, h: Double = 600) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: ["X": x, "Y": 10, "Width": w, "Height": h]]
        }
        let list = [window(pid: 2, x: 0), window(pid: 1, layer: 25, x: 1), window(pid: 1, alpha: 0, x: 2),
                    window(pid: 1, x: 3, w: 40, h: 40), window(pid: 1, x: 4), window(pid: 1, x: 5)]
        let bounds = FlightSource.windowBounds(in: list, pids: [1])
        #expect(bounds.map(\.minX) == [4, 5])
    }

    @Test func coordinatesFlipAndCardStaysInsideWindow() {
        let flipped = FlightSource.cocoaRect(CGRect(x: 100, y: 50, width: 400, height: 300), primaryHeight: 1000)
        #expect(flipped == CGRect(x: 100, y: 650, width: 400, height: 300))
        let window = CGRect(x: 100, y: 650, width: 400, height: 300)
        #expect(window.contains(FlightSource.card(in: window)))
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 120)
        #expect(tiny.contains(FlightSource.card(in: tiny)))
    }
}

@Suite struct BrowserExtensionTests {
    private func message(_ state: [String: Any]?, tab: Int = 7, window: [String: Any]? = ["left": 100, "top": 50, "width": 1200, "height": 800, "state": "normal"]) -> [String: Any] {
        var m: [String: Any] = ["type": state == nil ? "gone" : "state", "tab": tab]
        if let state { m["state"] = state }
        if let window { m["window"] = window }
        return m
    }

    @Test func stateMessageIsParsed() {
        let media = BrowserMediaBridge.media(from: message(["title": " Dark Disco ", "artist": "Jerry Heil", "artwork": "https://lh3.googleusercontent.com/x",
                                                             "playing": true, "duration": 180, "position": 45, "site": "music.youtube.com",
                                                             "canNext": true, "canPrevious": true]), browserPID: 42)
        #expect(media?.title == "Dark Disco")
        #expect(media?.window == CGRect(x: 100, y: 50, width: 1200, height: 800))
        #expect(media?.browserPID == 42)
        let content = BrowserMusicIntegration.content(media!)
        #expect(content.style == .media)
        #expect(content.subtitle == "Jerry Heil")
        #expect(content.progress == 0.25)
        #expect(content.actions.map(\.id) == ["previous", "toggle", "next"])
        #expect(content.actions[1].title == "Pause")
    }

    @Test func unsafeOrEmptyStatesAreDropped() {
        #expect(BrowserMediaBridge.media(from: message(nil), browserPID: nil) == nil)
        #expect(BrowserMediaBridge.media(from: message(["title": "  "]), browserPID: nil) == nil)
        let http = BrowserMediaBridge.media(from: message(["title": "x", "artwork": "http://insecure/x.jpg", "duration": -1]), browserPID: nil)
        #expect(http?.artwork == nil)
        #expect(http?.duration == nil)
        let minimized = BrowserMediaBridge.media(from: message(["title": "x"], window: ["left": 0, "top": 0, "width": 10, "height": 10, "state": "minimized"]), browserPID: nil)
        #expect(minimized?.window == nil)
    }

    @Test func pausedSiteWithoutNextGetsOnlyPlay() {
        let media = BrowserTabMedia(tab: 1, title: "Video", artist: "", album: "", artwork: nil, playing: false, duration: nil, position: nil,
                                    site: "www.example.com", canNext: false, canPrevious: false)
        let content = BrowserMusicIntegration.content(media)
        #expect(content.subtitle == "example.com")
        #expect(content.actions.map(\.id) == ["toggle"])
        #expect(content.actions[0].title == "Play")
    }

    @Test func eachTabHasItsOwnRowKey() {
        #expect(BrowserMusicIntegration.key(for: 42) == "tab-42")
        #expect(BrowserMusicIntegration.tab(fromKey: "tab-42") == 42)
        #expect(BrowserMusicIntegration.tab(fromKey: "media") == nil)
        #expect(BrowserMusicIntegration.tab(fromKey: "tab-x") == nil)
        func tab(_ id: Int, _ playing: Bool) -> BrowserTabMedia {
            BrowserTabMedia(tab: id, title: "t", artist: "", album: "", artwork: nil, playing: playing, duration: nil, position: nil,
                            site: "s", canNext: false, canPrevious: false)
        }
        #expect(tab(1, true).sameTrack(as: tab(1, false)))
        #expect(!tab(1, true).sameTrack(as: tab(2, true)))
    }

    @Test func hostManifestAllowsOnlyOurExtension() throws {
        let data = try #require(BrowserMediaBridge.hostManifest(hostPath: "/Applications/NotchApps.app/Contents/MacOS/NotchAppsMediaHost"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["name"] as? String == "app.notchapps.media")
        #expect(json["type"] as? String == "stdio")
        #expect(json["allowed_origins"] as? [String] == ["chrome-extension://ojpimpmdakbmpmigoffeppldcmnmoadi/"])
    }
}

@Suite struct UserStartedFlightTests {
    @Test func flightComesOnlyWithAUserStart() {
        var message: [String: Any] = ["type": "state", "tab": 3, "state": ["title": "Song", "playing": true]]
        #expect(BrowserMediaBridge.media(from: message, browserPID: nil)?.flight == nil)
        message["flight"] = ["rect": ["x": 10, "y": 20, "w": 300, "h": 170], "inner": ["w": 1200, "h": 700], "dpr": 2,
                             "picture": "data:image/jpeg;base64,AAAA"]
        let flight = BrowserMediaBridge.media(from: message, browserPID: nil)?.flight
        #expect(flight?.rect == CGRect(x: 10, y: 20, width: 300, height: 170))
        #expect(flight?.picture == "data:image/jpeg;base64,AAAA")
        message["flight"] = ["rect": ["x": 10, "y": 20, "w": 300, "h": 170], "inner": ["w": 1200, "h": 700], "picture": "https://x/y.jpg"]
        #expect(BrowserMediaBridge.media(from: message, browserPID: nil)?.flight?.picture == nil)
    }

    @Test func elementLandsOnScreenUnderTheToolbar() {
        // A 1200×800 window whose page is 1200×720 (an 80 pt toolbar), no zoom on a 2× screen.
        let flight = BrowserFlight(rect: CGRect(x: 100, y: 50, width: 300, height: 170), viewport: CGSize(width: 1200, height: 720),
                                   devicePixelRatio: 2, picture: nil)
        let rect = flight.screenRect(window: CGRect(x: 200, y: 100, width: 1200, height: 800), backingScale: 2)
        #expect(rect == CGRect(x: 300, y: 230, width: 300, height: 170))
    }

    @Test func pageZoomAndSidebarAreTakenIntoAccount() {
        // 125 % zoom: the page is 800×480 CSS px = 1000×600 pt, in a 1240×700 window with a 240 pt sidebar on the left.
        let flight = BrowserFlight(rect: CGRect(x: 0, y: 0, width: 80, height: 40), viewport: CGSize(width: 800, height: 480),
                                   devicePixelRatio: 2.5, picture: nil)
        let rect = flight.screenRect(window: CGRect(x: 0, y: 0, width: 1240, height: 700), backingScale: 2)
        #expect(rect == CGRect(x: 240, y: 100, width: 100, height: 50))
    }

    @Test func cardIsCentredAndNeverBiggerThanTheElement() {
        let rect = FlightSource.centred(CGSize(width: 300, height: 64), in: CGRect(x: 0, y: 0, width: 1000, height: 600))
        #expect(rect == CGRect(x: 350, y: 268, width: 300, height: 64))
        #expect(FlightSource.centred(CGSize(width: 300, height: 64), in: CGRect(x: 0, y: 0, width: 100, height: 40)).size == CGSize(width: 100, height: 40))
    }
}

@Suite struct KeyStartTests {
    @Test func userStartWithoutABoxStillFlies() {
        let message: [String: Any] = ["type": "state", "tab": 5, "state": ["title": "Song", "playing": true],
                                      "flight": ["rect": NSNull(), "inner": NSNull(), "dpr": NSNull(), "picture": NSNull()]]
        let flight = BrowserMediaBridge.media(from: message, browserPID: nil)?.flight
        #expect(flight != nil)
        #expect(flight?.rect == .zero)
        #expect(flight?.picture == nil)
    }
}

@Suite struct PausedRowTests {
    @Test func pausedTabKeepsItsRowOnceItPlayed() {
        #expect(BrowserMusicIntegration.listed(playing: true, hasPlayed: false))
        #expect(BrowserMusicIntegration.listed(playing: false, hasPlayed: true))
        #expect(!BrowserMusicIntegration.listed(playing: false, hasPlayed: false))
    }

    @Test @MainActor func closedIslandShowsWhatPlaysOverWhatIsPaused() {
        func activity(_ key: String, playing: Bool?) -> IslandService.Activity {
            var content = IslandContent(title: key)
            content.style = .media
            content.playing = playing
            return IslandService.Activity(appID: UUID(), key: key, content: content, updatedAt: Date())
        }
        let paused = activity("paused", playing: false), music = activity("music", playing: true)
        #expect(IslandService.preferPlaying(paused, in: [paused, music])?.key == "music")
        #expect(IslandService.preferPlaying(music, in: [paused, music])?.key == "music")
        #expect(IslandService.preferPlaying(paused, in: [paused])?.key == "paused")
        let timer = activity("timer", playing: nil)
        #expect(IslandService.preferPlaying(timer, in: [timer, music])?.key == "timer")
    }
}
