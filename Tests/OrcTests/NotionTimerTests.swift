import Foundation
import Testing
@testable import Orc

@Suite struct NotionTimerTests {
    private func message(_ state: [String: Any]) -> [String: Any] { ["type": "state", "tab": 9, "state": state] }

    @Test func notionStateIsParsedAsANotionTimer() throws {
        let media = try #require(BrowserMediaBridge.media(from: message([
            "kind": "notion", "title": "Write the brief", "site": "Notion", "playing": true,
            "startedAt": 1_800_000_000_000.0, "timerId": "1800000000000"]), browserPID: nil))
        #expect(media.kind == "notion")
        #expect(media.startedAt == 1_800_000_000_000)
        #expect(media.trackID == "1800000000000")
    }

    @Test func unknownKindsStayMusic() throws {
        let media = try #require(BrowserMediaBridge.media(from: message(["kind": "other", "title": "Song", "playing": true]), browserPID: nil))
        #expect(media.kind == "media")
    }

    @Test func runningTimerCountsUpWithStopAndOpen() throws {
        let media = try #require(BrowserMediaBridge.media(from: message([
            "kind": "notion", "title": "Write the brief", "playing": true, "startedAt": 1_800_000_000_000.0]), browserPID: nil))
        let content = NotionTimerIntegration.content(media)
        #expect(content.title == "Write the brief")
        #expect(content.startedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(content.actions.map(\.id) == ["stop", "open"])
    }

    @Test func keysRoundTrip() {
        #expect(NotionTimerIntegration.tab(fromKey: NotionTimerIntegration.key(for: 12)) == 12)
        #expect(NotionTimerIntegration.tab(fromKey: "timer-12") == nil)
    }
}

@Suite struct NotionStatusTimerTests {
    private func page(_ id: String, title: String, edited: String, props: [String: Any]) -> [String: Any] {
        var properties: [String: Any] = ["Name": ["type": "title", "title": [["plain_text": title]]]]
        for (key, value) in props { properties[key] = value }
        return ["id": id, "archived": false, "last_edited_time": edited, "url": "https://notion.so/\(id)", "properties": properties]
    }

    private func query(_ pages: [[String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: ["results": pages]) }

    private func status(_ name: String) -> [String: Any] { ["type": "status", "status": ["name": name]] }

    @Test func inProgressTasksRunNewestFirst() {
        let data = query([
            page("a", title: "Old", edited: "2026-11-23T09:00:00.000Z", props: ["Status": status("In progress")]),
            page("b", title: "New", edited: "2026-11-23T10:00:00.000Z", props: ["Status": status("In progress")]),
            page("c", title: "Waiting", edited: "2026-11-23T11:00:00.000Z", props: ["Status": status("Not started")]),
            page("d", title: "Finished", edited: "2026-11-23T11:30:00.000Z", props: ["Status": status("Done")]),
        ])
        let running = NotionIntegration.running(from: data)
        #expect(running.map(\.title) == ["New", "Old"])
        #expect(running[0].property == "Status")
        #expect(running[0].kind == .status)
        #expect(running[0].startedAt == ISO8601DateFormatter().date(from: "2026-11-23T10:00:00Z"))
    }

    @Test func ukrainianAndSelectNamesCount() {
        let data = query([
            page("a", title: "Задача", edited: "2026-11-23T09:00:00.000Z", props: ["Стан": status("В роботі")]),
            page("b", title: "Chosen", edited: "2026-11-23T10:00:00.000Z", props: ["Stage": ["type": "select", "select": ["name": "Doing"]]]),
        ])
        let running = NotionIntegration.running(from: data)
        #expect(Set(running.map(\.title)) == ["Задача", "Chosen"])
        #expect(running.first { $0.title == "Chosen" }?.kind == .select)
    }

    @Test func tickedTimerCheckboxRuns() {
        let data = query([
            page("a", title: "Boxed", edited: "2026-11-23T09:00:00.000Z", props: ["Timer": ["type": "checkbox", "checkbox": true]]),
            page("b", title: "Unticked", edited: "2026-11-23T10:00:00.000Z", props: ["Timer": ["type": "checkbox", "checkbox": false]]),
            page("c", title: "Other box", edited: "2026-11-23T10:00:00.000Z", props: ["Reviewed": ["type": "checkbox", "checkbox": true]]),
        ])
        let running = NotionIntegration.running(from: data)
        #expect(running.map(\.title) == ["Boxed"])
        #expect(running[0].kind == .checkbox)
    }

    @Test func archivedPagesAndPagesWithoutTitleDoNotRun() {
        var archived = page("a", title: "Gone", edited: "2026-11-23T09:00:00.000Z", props: ["Status": status("In progress")])
        archived["archived"] = true
        let data = query([archived, page("b", title: "", edited: "2026-11-23T09:00:00.000Z", props: ["Status": status("In progress")])])
        #expect(NotionIntegration.running(from: data).isEmpty)
    }

    @Test func stopOptionPrefersNotStarted() throws {
        let database: [String: Any] = ["properties": ["Status": ["type": "status", "status": ["options": [
            ["name": "Backlog"], ["name": "Not started"], ["name": "In progress"], ["name": "Done"]]]]]]
        let data = try JSONSerialization.data(withJSONObject: database)
        #expect(NotionIntegration.stopOption(forProperty: "Status", kind: .status, in: data) == "Not started")
    }

    @Test func stopOptionFallsBackToAnythingNotRunningOrDone() throws {
        let database: [String: Any] = ["properties": ["Stage": ["type": "select", "select": ["options": [
            ["name": "Doing"], ["name": "Ideas"], ["name": "Done"]]]]]]
        let data = try JSONSerialization.data(withJSONObject: database)
        #expect(NotionIntegration.stopOption(forProperty: "Stage", kind: .select, in: data) == "Ideas")
        #expect(NotionIntegration.stopOption(forProperty: "Missing", kind: .select, in: data) == nil)
    }

    @Test func diffFindsStartedAndEnded() {
        let a = NotionRunningTask(id: "a", title: "A", url: nil, property: "Status", kind: .status, startedAt: Date())
        let b = NotionRunningTask(id: "b", title: "B", url: nil, property: "Status", kind: .status, startedAt: Date())
        let result = NotionTimerIntegration.diff(known: ["a", "gone"], running: [a, b])
        #expect(result.started.map(\.id) == ["b"])
        #expect(result.ended == ["gone"])
    }

    @Test func dateParsingHandlesFractions() {
        #expect(NotionIntegration.parseDate("2026-11-23T10:00:00.123Z") != nil)
        #expect(NotionIntegration.parseDate("2026-11-23T10:00:00Z") != nil)
        #expect(NotionIntegration.parseDate("nope") == nil)
    }
}
