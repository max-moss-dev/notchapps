import Foundation
import Testing
@testable import Orc

@Suite struct DayTrackerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    private let design = DayTrackerLog.Running(source: "notes/main", title: "Design", app: "Notes")

    @Test func untitledThenTaskThenUntitled() {
        var log = DayTrackerLog()
        log.start(now: at(0), running: nil)
        log.follow(nil, now: at(1))
        log.follow(design, now: at(10))
        log.follow(nil, now: at(40))
        log.stop(now: at(45))
        #expect(log.segments.map(\.title) == ["No task", "Design", "No task"])
        #expect(log.segments.map { $0.length(until: at(45)) } == [600, 1800, 300])
        let day = log.day(containing: at(0), now: at(45))
        #expect(day.total == 2700)
        #expect(day.untitled == 900)
        #expect(!log.isOn)
    }

    @Test func taskTimerNeverSwitchesTrackerOn() {
        var log = DayTrackerLog()
        log.follow(design, now: at(0))
        log.follow(nil, now: at(5))
        log.follow(design, now: at(6))
        #expect(!log.isOn)
        #expect(log.segments.isEmpty)
    }

    @Test func stopSticksWhileTasksKeepRunning() {
        var log = DayTrackerLog()
        log.start(now: at(0), running: design)
        log.stop(now: at(5))
        log.follow(design, now: at(6))
        log.follow(nil, now: at(8))
        log.follow(design, now: at(9))
        #expect(!log.isOn)
        #expect(log.segments.map(\.title) == ["Design"])
    }

    @Test func taskSwitchedInPlaceOpensNewSegment() {
        var log = DayTrackerLog()
        log.start(now: at(0), running: design)
        log.follow(.init(source: "notes/main", title: "Review", app: "Notes"), now: at(10))
        #expect(log.segments.map(\.title) == ["Design", "Review"])
    }

    @Test func blipIsDroppedAndTheTaskBeforeItCarriesOn() {
        var log = DayTrackerLog()
        log.start(now: at(0), running: nil)
        log.follow(design, now: at(5))
        log.follow(nil, now: at(5).addingTimeInterval(0.4))
        #expect(log.segments.map(\.title) == ["No task"])
        #expect(log.segments[0].end == nil)
    }

    @Test func segmentsAcrossMidnightAreSplitByDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midnight = calendar.startOfDay(for: t0).addingTimeInterval(86_400)
        var log = DayTrackerLog()
        log.start(now: midnight.addingTimeInterval(-600), running: nil)
        log.stop(now: midnight.addingTimeInterval(1200))
        let days = log.days(3, now: midnight.addingTimeInterval(1200), calendar: calendar)
        #expect(days.count == 2)
        #expect(days[0].untitled == 1200)
        #expect(days[1].untitled == 600)
    }

    @Test func formatsHoursAndMinutes() {
        #expect(DayTrackerLog.hm(0) == "0:00")
        #expect(DayTrackerLog.hm(3_725) == "1:02")
    }
}

@Suite struct DayTrackerSnapshotTests {
    @MainActor @Test func snapshotCarriesTheSwitchTheCurrentSegmentAndTheDay() throws {
        let snapshot = DayTracker.shared.snapshot(dayOffset: 0)
        #expect(snapshot["on"] is Bool)
        #expect(snapshot["hasEarlier"] as? Bool == true)
        let day = try #require(snapshot["day"] as? [String: Any])
        #expect(day["parts"] is [[String: Any]])
        #expect(day["total"] is Double)
        // Days before the oldest the log keeps say there is nothing earlier.
        #expect(DayTracker.shared.snapshot(dayOffset: -60)["hasEarlier"] as? Bool == false)
    }

    @Test func nothingRunningIsLoggedAsNoTask() {
        #expect(DayTrackerLog.untitled == "No task")
    }
}

@Suite struct IslandScaleTests {
    @MainActor @Test func theOpenIslandWidthStaysWithinItsLimits() {
        let service = IslandService.shared
        defer { service.liveScale = nil }
        service.liveScale = 9
        #expect(service.scale(in: .shared) == CGFloat(IslandGeometry.maxScale))
        service.liveScale = 0.2
        #expect(service.scale(in: .shared) == CGFloat(IslandGeometry.minScale))
    }

    @Test func theWindowHoldsTheWidestIsland() {
        #expect(IslandGeometry.openWidth * CGFloat(IslandGeometry.maxScale) <= IslandGeometry.windowWidth)
    }
}

@Suite struct WideLayoutTests {
    @MainActor @Test func nothingActiveMeansNoWideItemsAndTheNormalViewStays() {
        let service = IslandService.shared
        defer { service.liveScale = nil }
        service.liveScale = 2
        // With nothing running the wide view has nothing to show, so the island does not go wide.
        if service.wideItems(in: .shared).isEmpty { #expect(!service.isWide(in: .shared)) }
    }

    @MainActor @Test func columnsFitTheWidthAndFramesStayInside() {
        let layout = IslandService.shared.wideLayout(in: .shared, width: 760)
        for frame in layout.frames.values {
            #expect(frame.minX >= 14 - 0.01 && frame.maxX <= 760 - 14 + 0.01)
        }
    }
}

@Suite struct PerformanceFixesTests {
    @MainActor @Test func integrationSourceIDsAreStableAndLookupsFindThem() {
        let registry = IntegrationRegistry.shared
        for integration in registry.all {
            #expect(IntegrationRegistry.sourceID(for: integration.id) == integration.sourceID)
            #expect(registry.integration(source: integration.sourceID)?.id == integration.id)
        }
    }

    @Test func aSignInSettingsLinkNamesTheNotchAppsTab() {
        #expect(IslandSettingsTab(rawValue: "integrations") == .integrations)
    }
}

@Suite struct CloseAppTests {
    @MainActor @Test func closingAnAppForgetsItSoTheIslandOpensOnTheList() {
        let service = IslandService.shared
        service.closeApp(store: .shared)
        #expect(service.lastOpenedAppID == nil)
        #expect(service.openedAppID == nil)
    }
}
