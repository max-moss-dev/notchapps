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
        #expect(content.actions.map(\.id) == ["resume", "open"])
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

    @Test func limitCountsDownAndTurnsOrangeThenRed() {
        // 50 min used of 60: 10 left, outside the 5 minute warning.
        var media = timer(worked: 40, runStartedAt: (1_800_000_000 - 600) * 1000)
        var content = ProductiveTimerIntegration.content(media, limit: 60, warn: 5, now: now)
        #expect(content.endsAt == now.addingTimeInterval(600))
        #expect(content.startedAt == nil && content.playing == true)
        #expect(content.subtitle == "Time left 10:00 · limit 1h")
        #expect(content.tint == "#7B6CF6")
        #expect(content.progress != nil && abs(content.progress! - 50.0 / 60.0) < 0.001)
        // 56 min: inside the warning.
        media = timer(worked: 46, runStartedAt: (1_800_000_000 - 600) * 1000)
        content = ProductiveTimerIntegration.content(media, limit: 60, warn: 5, now: now)
        #expect(content.tint == "#F5B63D")
        // 65 min: over by 5.
        media = timer(worked: 55, runStartedAt: (1_800_000_000 - 600) * 1000)
        content = ProductiveTimerIntegration.content(media, limit: 60, warn: 5, now: now)
        #expect(content.endsAt == nil)
        #expect(content.subtitle == "Over by 5:00 · limit 1h")
        #expect(content.tint == "#F0584D")
        #expect(content.startedAt == now.addingTimeInterval(-300))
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
