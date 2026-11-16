import Foundation
import Testing
@testable import Orc

@Suite struct ProductiveTimerTests {
    private func message(_ state: [String: Any]) -> [String: Any] { ["type": "state", "tab": 4, "state": state] }

    @Test func timerStateIsParsedAsATimer() throws {
        let media = try #require(BrowserMediaBridge.media(from: message([
            "kind": "timer", "title": "Fix header", "artist": "#12", "playing": true, "startedAt": 1_800_000_000_000.0,
            "timerId": "77", "todayMinutes": 120.0, "site": "app.productive.io"]), browserPID: nil))
        #expect(media.kind == "timer")
        #expect(media.startedAt == 1_800_000_000_000)
        #expect(media.trackID == "77")
        #expect(media.todayMinutes == 120)
    }

    @Test func musicStaysMusic() throws {
        let media = try #require(BrowserMediaBridge.media(from: message(["title": "Song", "playing": true]), browserPID: nil))
        #expect(media.kind == "media")
        #expect(media.startedAt == nil)
    }

    @Test func runningTimerCountsUpWithStop() throws {
        let media = try #require(BrowserMediaBridge.media(from: message([
            "kind": "timer", "title": "Fix header", "artist": "#12", "playing": true, "startedAt": 1_800_000_000_000.0,
            "todayMinutes": 200.0]), browserPID: nil))
        let content = ProductiveTimerIntegration.content(media)
        #expect(content.startedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(content.subtitle == "Productive #12 · 3h 20m logged today")
        #expect(content.actions.map(\.id) == ["stop", "open"])
        #expect(content.playing == nil)
    }

    @Test func stoppedTimerOffersResume() throws {
        let media = try #require(BrowserMediaBridge.media(from: message([
            "kind": "timer", "title": "Fix header", "playing": false, "todayMinutes": 45.0]), browserPID: nil))
        let content = ProductiveTimerIntegration.content(media)
        #expect(content.startedAt == nil)
        #expect(content.playing == false)
        #expect(content.subtitle == "Stopped · 45m logged today")
        #expect(content.actions.map(\.id) == ["resume", "dismiss", "open"])
    }

    @Test func durationsRead() {
        #expect(ProductiveTimerIntegration.duration(minutes: 0.2) == "<1m")
        #expect(ProductiveTimerIntegration.duration(minutes: 59) == "59m")
        #expect(ProductiveTimerIntegration.duration(minutes: 60) == "1h")
        #expect(ProductiveTimerIntegration.duration(minutes: 320) == "5h 20m")
    }

    @Test func rowKeysRoundTrip() {
        #expect(ProductiveTimerIntegration.tab(fromKey: ProductiveTimerIntegration.key(for: 41)) == 41)
        #expect(ProductiveTimerIntegration.tab(fromKey: "tab-41") == nil)
    }

    @Test func aTimerRunningInTheIslandIsTrackedByTheDayTracker() throws {
        let media = try #require(BrowserMediaBridge.media(from: message([
            "kind": "timer", "title": "Fix header", "playing": true, "startedAt": 1_800_000_000_000.0]), browserPID: nil))
        let content = ProductiveTimerIntegration.content(media)
        #expect(content.startedAt != nil && content.playing != false && content.style != .media)
    }
}

@Suite struct ProductiveLimitTests {
    private func timer(worked: Double?, estimate: Double? = nil, runStartedAt: Double?, playing: Bool = true) -> BrowserTabMedia {
        var media = BrowserTabMedia(tab: 1, title: "Fix header", artist: "#12", album: "", artwork: "https://app.productive.io/icon.png",
                                    playing: playing, duration: nil, position: nil, site: "app.productive.io", canNext: false, canPrevious: false)
        media.kind = "timer"
        media.startedAt = runStartedAt
        media.runStartedAt = runStartedAt
        media.workedMinutes = worked
        media.estimateMinutes = estimate
        media.taskID = "5"
        return media
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func usedIsWorkedPlusThisRun() {
        let media = timer(worked: 30, runStartedAt: (1_800_000_000 - 600) * 1000)
        #expect(ProductiveTimerIntegration.usedSeconds(media, now: now) == 30 * 60 + 600)
        #expect(ProductiveTimerIntegration.leftSeconds(media, limit: 60, now: now) == 60 * 60 - 2400)
    }

    @Test func clockShowsTimeSpentAndTheLimitIsTheLineUnderIt() {
        // 40 min worked before, a 10 minute run: 50 min spent of 60.
        var media = timer(worked: 40, runStartedAt: (1_800_000_000 - 600) * 1000)
        var content = ProductiveTimerIntegration.content(media, limit: 60, warn: 15, now: now)
        #expect(content.endsAt == nil)
        #expect(content.startedAt == now.addingTimeInterval(-3000))
        #expect(content.subtitle == "Left 10m · limit 1h")
        #expect(content.tint == "#F5B63D")
        #expect(content.progress != nil && abs(content.progress! - 50.0 / 60.0) < 0.001)
        // 20 min left: outside the 15 minute warning.
        media = timer(worked: 30, runStartedAt: (1_800_000_000 - 600) * 1000)
        content = ProductiveTimerIntegration.content(media, limit: 60, warn: 15, now: now)
        #expect(content.tint == "#7B6CF6")
        #expect(content.subtitle == "Left 20m · limit 1h")
        // 65 min: over by 5, the clock keeps counting the time spent.
        media = timer(worked: 55, runStartedAt: (1_800_000_000 - 600) * 1000)
        content = ProductiveTimerIntegration.content(media, limit: 60, warn: 15, now: now)
        #expect(content.endsAt == nil)
        #expect(content.subtitle == "Over by 5m · limit 1h")
        #expect(content.tint == "#F0584D")
        #expect(content.startedAt == now.addingTimeInterval(-3900))
    }

    @Test func rowCarriesProductiveIconAndBrowserBadge() {
        let media = timer(worked: 0, runStartedAt: 1_800_000_000_000)
        let content = ProductiveTimerIntegration.content(media, browserIcon: "data:image/png;base64,AAAA")
        #expect(content.image == "https://app.productive.io/icon.png")
        #expect(content.badge == "data:image/png;base64,AAAA")
    }

    @Test func ownLimitBeatsTheEstimate() {
        ProductiveLimits.set(nil, for: "limit-test")
        #expect(ProductiveLimits.minutes(for: "limit-test") == nil)
        ProductiveLimits.set(45, for: "limit-test")
        #expect(ProductiveLimits.minutes(for: "limit-test") == 45)
        ProductiveLimits.set(0, for: "limit-test")
        #expect(ProductiveLimits.minutes(for: "limit-test") == nil)
    }
}

@Suite struct ProductiveIconTests {
    @Test func rowUsesProductivesTouchIconWhenThePageSentNone() {
        var media = BrowserTabMedia(tab: 1, title: "t", artist: "", album: "", artwork: nil, playing: true, duration: nil, position: nil,
                                    site: "app.productive.io", canNext: false, canPrevious: false)
        media.kind = "timer"
        media.startedAt = 1_800_000_000_000
        #expect(ProductiveTimerIntegration.content(media).image == ProductiveTimerIntegration.productiveIcon)
        media.artwork = "https://assets.productive.io/other.png"
        #expect(ProductiveTimerIntegration.content(media).image == "https://assets.productive.io/other.png")
    }
}

@Suite struct TaskTimerCoordinatorTests {
    private func activity(_ actions: [String], started: Bool = true) -> IslandService.Activity {
        var content = IslandContent(icon: "x", title: "Task")
        if started { content.startedAt = Date() }
        content.actions = actions.map { .init(id: $0, title: $0) }
        return IslandService.Activity(appID: UUID(), key: "main", content: content, updatedAt: Date())
    }

    @Test func aTimerIsEndedWithItsStopOrPauseButton() {
        #expect(TaskTimerCoordinator.stopAction(for: activity(["pause", "done"]))?.id == "pause")
        #expect(TaskTimerCoordinator.stopAction(for: activity(["stop", "open"]))?.id == "stop")
        #expect(TaskTimerCoordinator.stopAction(for: activity(["open"])) == nil)
    }

    @MainActor @Test func productiveIsATaskTimerIntegration() {
        #expect(IntegrationRegistry.shared.integration("productive-timer")?.tracksTime == true)
        #expect(IntegrationRegistry.shared.integration("spotify")?.tracksTime == false)
    }

    @Test func severalAtOnceIsOffByDefault() {
        #expect(AppSettings.defaults.islandSeveralTimers == nil)
    }
}

@Suite struct SourceBadgeTests {
    @Test func browserMusicRowCarriesTheBrowserIcon() {
        let media = BrowserTabMedia(tab: 1, title: "Song", artist: "A", album: "", artwork: nil, playing: true, duration: nil, position: nil,
                                    site: "music.youtube.com", canNext: true, canPrevious: true)
        #expect(BrowserMusicIntegration.content(media, browserIcon: "data:image/png;base64,AA").badge == "data:image/png;base64,AA")
        #expect(BrowserMusicIntegration.content(media).badge == nil)
    }

    @MainActor @Test func outsideAppIntegrationsNameTheirApp() {
        let registry = IntegrationRegistry.shared
        #expect(registry.integration("spotify")?.badgeBundleID == "com.spotify.client")
        #expect(registry.integration("notion")?.badgeBundleID == "notion.id")
        #expect(registry.integration("browsermusic")?.badgeBundleID == nil)
    }
}

@Suite(.serialized) struct ProductiveDoneTests {
    @Test func doneTasksAreKeptNewestFirstAndCanBeTakenBack() {
        ProductiveDone.clear()
        let a = ProductiveDone.Item(key: "a", title: "A", number: "#1", iconURL: nil, taskID: "1", doneAt: 1, spentSeconds: 60)
        let b = ProductiveDone.Item(key: "b", title: "B", number: "#2", iconURL: nil, taskID: "2", doneAt: 2, spentSeconds: 120)
        ProductiveDone.add(a)
        ProductiveDone.add(b)
        #expect(ProductiveDone.items.map(\.key) == ["b", "a"])
        ProductiveDone.add(a)
        #expect(ProductiveDone.items.map(\.key) == ["a", "b"])
        ProductiveDone.remove(key: "a")
        #expect(!ProductiveDone.contains(key: "a") && ProductiveDone.contains(key: "b"))
        ProductiveDone.clear()
        #expect(ProductiveDone.items.isEmpty)
    }

    @Test func theSameTaskUnderTwoKeysIsListedOnce() {
        ProductiveDone.clear()
        ProductiveDone.add(.init(key: "timer-1", title: "Add gtm scripts", number: "", iconURL: nil, taskID: nil, doneAt: 1, spentSeconds: 10))
        ProductiveDone.add(.init(key: "s:9|add gtm scripts", title: "Add  GTM scripts", number: "", iconURL: nil, taskID: nil, doneAt: 2, spentSeconds: 20))
        #expect(ProductiveDone.items.count == 1)
        #expect(ProductiveDone.items.first?.key == "s:9|add gtm scripts")
        ProductiveDone.clear()
    }
}

@Suite struct ProductiveTimeSpentTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func media(worked: Double?, entry: Double?, run: Double?, started: Double?, playing: Bool = true) -> BrowserTabMedia {
        var m = BrowserTabMedia(tab: 1, title: "Add gtm scripts", artist: "", album: "", artwork: nil, playing: playing, duration: nil, position: nil,
                                site: "app.productive.io", canNext: false, canPrevious: false)
        m.kind = "timer"; m.workedMinutes = worked; m.entryMinutes = entry; m.runStartedAt = run; m.startedAt = started
        return m
    }

    @Test func aTimerWithoutATaskCountsFromItsEntry() {
        // 9 min already on the entry, this run began 18 s ago: 9:18, not 0:18.
        let m = media(worked: 0, entry: 9, run: (1_800_000_000 - 18) * 1000, started: (1_800_000_000 - 558) * 1000)
        #expect(ProductiveTimerIntegration.usedSeconds(m, now: now) == 9 * 60 + 18)
        let content = ProductiveTimerIntegration.content(m, now: now)
        #expect(content.startedAt == now.addingTimeInterval(-(9 * 60 + 18)))
    }

    @Test func anOlderExtensionStillGivesTheRightClock() {
        // No run start sent, only the entry-based start (run start minus the entry time): 9:18 ago.
        let m = media(worked: nil, entry: nil, run: nil, started: (1_800_000_000 - 558) * 1000)
        #expect(ProductiveTimerIntegration.usedSeconds(m, now: now) == 558)
    }

    @Test func aStoppedTimerKeepsItsTime() {
        let m = media(worked: 30, entry: 9, run: nil, started: nil, playing: false)
        #expect(ProductiveTimerIntegration.usedSeconds(m, now: now) == 30 * 60)
    }
}

@Suite struct ProductiveLimitKeyTests {
    private func timer(_ title: String, task: String? = nil, service: String? = nil) -> BrowserTabMedia {
        var media = BrowserTabMedia(tab: 1, title: title, artist: "", album: "", artwork: nil, playing: true, duration: nil, position: nil,
                                    site: "app.productive.io", canNext: false, canPrevious: false)
        media.taskID = task
        media.serviceID = service
        return media
    }

    @Test func everyTimerCanHaveALimit() {
        #expect(timer("Add GTM Scripts", service: "9").limitKey == "s:9|add gtm scripts")
        #expect(timer("Add GTM Scripts", task: "55", service: "9").limitKey == "55")
    }

    @Test func spacingAndCaseDoNotSplitALimitButAnotherBudgetLineDoes() {
        #expect(timer("Add  GTM   scripts ", service: "9").limitKey == timer("add gtm scripts", service: "9").limitKey)
        #expect(timer("Add gtm scripts", service: "9").limitKey != timer("Add gtm scripts", service: "10").limitKey)
    }
}
