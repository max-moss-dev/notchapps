import Foundation
import Testing
@testable import Orc

@Suite struct MeetingTrackerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    private let call = (site: "Google Meet", title: "Standup", code: "abc-defg-hij")

    @Test func joinThenLeaveLogsOneCall() {
        var log = MeetingLog(), tabs: [Int: Date] = [:]
        log.update(tab: 1, meeting: call, now: at(0), openByTab: &tabs)
        log.update(tab: 1, meeting: call, now: at(5), openByTab: &tabs)
        log.update(tab: 1, meeting: nil, now: at(30), openByTab: &tabs)
        #expect(log.segments.count == 1)
        #expect(log.segments[0].length(until: at(99)) == 1800)
        #expect(log.day(containing: at(0), now: at(31)).total == 1800)
    }

    @Test func twoTabsInTheSameCallCountOnce() {
        var log = MeetingLog(), tabs: [Int: Date] = [:]
        log.update(tab: 1, meeting: call, now: at(0), openByTab: &tabs)
        log.update(tab: 2, meeting: call, now: at(2), openByTab: &tabs)
        log.update(tab: 1, meeting: nil, now: at(10), openByTab: &tabs)
        #expect(log.open.count == 1)
        log.update(tab: 2, meeting: nil, now: at(20), openByTab: &tabs)
        #expect(log.segments.count == 1)
        #expect(log.segments[0].length(until: at(99)) == 1200)
    }

    @Test func staleCallEndsWhereTheAppLastSawIt() {
        var log = MeetingLog(), tabs: [Int: Date] = [:]
        log.update(tab: 1, meeting: call, now: at(0), openByTab: &tabs)
        log.lastSeen = at(12)
        log.closeStale(now: at(500))
        #expect(log.segments[0].length(until: at(500)) == 720)
    }

    @Test func blinkIsNotKept() {
        var log = MeetingLog(), tabs: [Int: Date] = [:]
        log.update(tab: 1, meeting: call, now: at(0), openByTab: &tabs)
        log.update(tab: 1, meeting: nil, now: t0.addingTimeInterval(2), openByTab: &tabs)
        #expect(log.segments.isEmpty)
    }

    @Test func parseNeedsACode() {
        #expect(MeetingTracker.parse(["site": "Google Meet", "title": "x"]) == nil)
        #expect(MeetingTracker.parse(["site": "Google Meet", "code": "abc-defg-hij"])?.code == "abc-defg-hij")
    }
}
