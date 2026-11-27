import Foundation
import Testing
@testable import Orc

@Suite struct IntegrationTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func sourceIDsAreStableAndDistinct() {
        #expect(IntegrationRegistry.sourceID(for: "todoist") == IntegrationRegistry.sourceID(for: "todoist"))
        #expect(IntegrationRegistry.sourceID(for: "todoist") != IntegrationRegistry.sourceID(for: "reminders"))
    }

    @Test func dueNowComesFirstAndWaits() {
        let now = date("2026-11-12T12:00:00Z")
        let tasks = [
            IntegrationTask(id: "a", title: "later today", due: date("2026-11-12T18:00:00Z"), hasTime: true),
            IntegrationTask(id: "b", title: "due now", due: date("2026-11-12T11:55:00Z"), hasTime: true),
            IntegrationTask(id: "c", title: "no date"),
        ]
        let rows = TaskRows.rows(from: tasks, integration: "Todoist", icon: "checkmark.circle", now: now, calendar: calendar)
        #expect(rows.map(\.key) == ["task-b", "task-a", "task-c"])
        #expect(rows[0].content.level == .attention)
        #expect(rows[1].content.level == .ambient)
        #expect(rows[0].content.actions.first?.id == "done")
    }

    @Test func oldOverdueDoesNotWait() {
        let now = date("2026-11-12T12:00:00Z")
        let task = IntegrationTask(id: "a", title: "old", due: date("2026-11-12T08:00:00Z"), hasTime: true)
        let rows = TaskRows.rows(from: [task], integration: "Todoist", icon: "x", now: now, calendar: calendar)
        #expect(rows[0].content.level == .ambient)
        #expect(rows[0].content.subtitle?.hasPrefix("Overdue") == true)
    }

    @Test func rowsAreCappedAndOpenNeedsALink() {
        let now = date("2026-11-12T12:00:00Z")
        let tasks = (0..<10).map { IntegrationTask(id: "\($0)", title: "t\($0)", url: URL(string: "https://example.com/\($0)")) }
        let rows = TaskRows.rows(from: tasks, integration: "Todoist", icon: "x", now: now, calendar: calendar)
        #expect(rows.count == TaskRows.maxRows)
        #expect(rows[0].content.actions.map(\.id) == ["done", "open"])
    }

    @Test func subtitleNamesDayAndProject() {
        let now = date("2026-11-12T12:00:00Z")
        let today = IntegrationTask(id: "1", title: "x", due: date("2026-11-12T00:00:00Z"), project: "Inbox")
        #expect(TaskRows.subtitle(for: today, integration: "Todoist", now: now, calendar: calendar) == "Today · Inbox")
        let tomorrow = IntegrationTask(id: "2", title: "x", due: date("2026-11-13T00:00:00Z"))
        #expect(TaskRows.subtitle(for: tomorrow, integration: "Todoist", now: now, calendar: calendar) == "Tomorrow · Todoist")
    }

    @Test func todoistReadsResultsAndBareArrays() throws {
        let body = #"{"results":[{"id":"9","content":"Pay rent","priority":4,"project_id":"p1","checked":false,"due":{"date":"2026-11-12T09:30:00Z"}},{"id":"8","content":"done","checked":true}],"next_cursor":null}"#
        let tasks = TodoistIntegration.tasks(from: Data(body.utf8), projects: ["p1": "Home"])
        #expect(tasks.count == 1)
        #expect(tasks[0].title == "Pay rent" && tasks[0].project == "Home" && tasks[0].priority == 3 && tasks[0].hasTime)
        let bare = TodoistIntegration.tasks(from: Data(#"[{"id":"1","content":"A","priority":1}]"#.utf8), projects: [:])
        #expect(bare.count == 1 && bare[0].priority == 0 && bare[0].due == nil)
    }

    @Test func todoistDueFormats() {
        #expect(TodoistIntegration.parseDue(["date": "2026-11-12"])?.hasTime == false)
        #expect(TodoistIntegration.parseDue(["date": "2026-11-12T14:00:00"])?.hasTime == true)
        #expect(TodoistIntegration.parseDue(["date": "2026-11-12T14:00:00.000Z"])?.hasTime == true)
        #expect(TodoistIntegration.parseDue(nil) == nil)
    }

    @Test func remindersPriorityMapping() {
        #expect(RemindersIntegration.priority(1) == 3)
        #expect(RemindersIntegration.priority(5) == 2)
        #expect(RemindersIntegration.priority(9) == 1)
        #expect(RemindersIntegration.priority(0) == 0)
    }

    @Test func productiveKeepsOpenTasksDueTodayOrEarlier() {
        let body = #"{"data":[{"id":"1","attributes":{"title":"Late","due_date":"2026-11-10","closed":false}},{"id":"2","attributes":{"title":"Future","due_date":"2026-11-20","closed":false}},{"id":"3","attributes":{"title":"Closed","due_date":"2026-11-10","closed":true}},{"id":"4","attributes":{"title":"No date"}}]}"#
        let now = date("2026-11-12T12:00:00Z")
        let tasks = ProductiveIntegration.tasks(from: Data(body.utf8), organizationID: "7", today: now, calendar: calendar)
        #expect(tasks.map(\.title) == ["Late"])
    }

    @Test func readOnlyIntegrationsHaveNoDoneButton() {
        let rows = TaskRows.rows(from: [IntegrationTask(id: "1", title: "x")], integration: "Productive", icon: "x", canComplete: false,
                                 now: Date(), calendar: calendar)
        #expect(rows[0].content.actions.isEmpty)
    }

    @Test func pkceChallengeMatchesTheServerRule() {
        // The server compares base64url(sha256(verifier)) with the challenge the app sent.
        #expect(OAuthSignIn.challenge(for: "verifier-123") == "Ds3NpaREu9I2EYq6l0l3ZkFyv_Gt5O4EpGD6cZlY0Kg")
        #expect(OAuthSignIn.randomString().count >= 43)
        #expect(OAuthSignIn.randomString() != OAuthSignIn.randomString())
    }

    @Test func startURLCarriesChallengeAndState() throws {
        let url = OAuthSignIn.startURL(server: URL(string: "https://auth.example.com")!, provider: "todoist", challenge: "c", state: "s")
        #expect(url.absoluteString == "https://auth.example.com/start/todoist?challenge=c&state=s")
    }

    @Test func callbackParsingIsStrict() {
        let good = URL(string: "notchapps://oauth/todoist?handoff=h1&state=s1")!
        let parsed = OAuthSignIn.parseCallback(good)
        #expect(parsed?.provider == "todoist" && parsed?.handoff == "h1" && parsed?.state == "s1")
        #expect(OAuthSignIn.parseCallback(URL(string: "https://oauth/todoist?handoff=h&state=s")!) == nil)
        #expect(OAuthSignIn.parseCallback(URL(string: "notchapps://other/todoist?handoff=h&state=s")!) == nil)
        #expect(OAuthSignIn.parseCallback(URL(string: "notchapps://oauth/todoist?state=s")!) == nil)
    }

    @Test @MainActor func artifactTimerRowsAndKeys() {
        #expect(ArtifactTimerIntegration.key(for: 12) == "artifact-12")
        #expect(ArtifactTimerIntegration.tab(fromKey: "artifact-12") == 12)
        #expect(ArtifactTimerIntegration.tab(fromKey: "notion-12") == nil)
        var media = BrowserTabMedia(tab: 12, title: "Fix mobile nav overflow", artist: "", album: "", artwork: nil, playing: true, site: "Claude artifact", canNext: false, canPrevious: false)
        media.kind = "artifact"
        media.startedAt = 1_000_000
        let content = ArtifactTimerIntegration.content(media)
        #expect(content.title == "Fix mobile nav overflow")
        #expect(content.subtitle == "Claude artifact")
        #expect(content.startedAt == Date(timeIntervalSince1970: 1000))
        #expect(content.actions.map(\.id) == ["stop", "open"])
    }

    @Test @MainActor func artifactTimerIsRegisteredAndCountsTime() {
        let integration = IntegrationRegistry.shared.all.first { $0.id == "artifact-timer" }
        #expect(integration != nil)
        #expect(integration?.tracksTime == true)
    }

    @Test func artifactTimerLinks() {
        func parse(_ text: String) -> ArtifactTimerIntegration.LinkCommand? { ArtifactTimerIntegration.parse(link: URL(string: text)!) }
        #expect(parse("notchapps://timer/start?title=Fix%20mobile%20%20nav") == .start(title: "Fix mobile nav"))
        #expect(parse("notchapps://timer/stop") == .stop)
        #expect(parse("notchapps://timer/start") == nil)
        #expect(parse("notchapps://timer/start?title=%20") == nil)
        #expect(parse("notchapps://timer/other") == nil)
        #expect(parse("notchapps://settings/start?title=x") == nil)
        #expect(parse("https://timer/start?title=x") == nil)
        #expect(parse("notchapps://timer/start?title=\(String(repeating: "a", count: 500))") == .start(title: String(repeating: "a", count: 200)))
    }
}
