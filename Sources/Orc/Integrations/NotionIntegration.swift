import Foundation

/// Notion tasks from one database, through the official API with an internal integration secret. Setup on Notion's side:
/// create an integration (notion.so/profile/integrations), open the tasks database, ••• → Connections → add it, and
/// paste the secret here with the database's ID (or its address). Read only: the Done button would need to know which
/// property marks a task done in that database. A task that is new since the last poll flies in from the Notion app.
@MainActor
final class NotionIntegration: TaskIntegration {
    let id = "notion"
    let name = "Notion"
    let icon = "doc.text"
    let summary = "Open tasks of one Notion database; a new one flies in from the Notion app."
    let category = IntegrationCategory.tasks
    var badgeBundleID: String? { "notion.id" }
    let auth = IntegrationAuth.token(help: "notion.so/profile/integrations → new internal integration → secret. Then in the database: ••• → Connections → add it. Paste the database address or ID below.",
                                     url: URL(string: "https://www.notion.so/profile/integrations"), extra: "Database address or ID")
    let canComplete = false
    let flyBundleIDs: [String]? = ["notion.id"]

    private static let base = "https://api.notion.com/v1"
    private var databaseKey: String { "\(id)-database" }
    var isAuthorized: Bool { IntegrationCredentials.token(for: id) != nil && IntegrationCredentials.token(for: databaseKey) != nil }

    func connect(token: String, extra: String?) async throws {
        guard let database = Self.databaseID(from: extra ?? "") else { throw IntegrationError.server("That is not a Notion database address or ID.") }
        try IntegrationCredentials.save(token, for: id)
        try IntegrationCredentials.save(database, for: databaseKey)
        do { _ = try await query() } catch { disconnect(); throw error }
    }

    func disconnect() {
        IntegrationCredentials.remove(for: id)
        IntegrationCredentials.remove(for: databaseKey)
    }

    func fetchTasks() async throws -> [IntegrationTask] {
        let tasks = Self.tasks(from: try await query())
        widgetCache = (Date(), tasks)
        return tasks
    }

    /// The newest tasks for the Notion widget (`NotionWidgetServer`): the last fetch when it is under 15 s old, else a fresh one.
    private var widgetCache: (at: Date, tasks: [IntegrationTask])?
    func tasksForWidget() async throws -> [IntegrationTask] {
        if let widgetCache, Date().timeIntervalSince(widgetCache.at) < 15 { return widgetCache.tasks }
        return try await fetchTasks()
    }

    func complete(_ taskID: String) async throws {}

    private func query() async throws -> Data {
        guard let database = IntegrationCredentials.token(for: databaseKey) else { throw IntegrationError.notAuthorized }
        return try await send("POST", "/databases/\(database)/query", body: [
            "page_size": 50,
            "sorts": [["timestamp": "last_edited_time", "direction": "descending"]],
        ])
    }

    /// One call to Notion's API with the saved secret.
    private func send(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Data {
        guard let token = IntegrationCredentials.token(for: id), let url = URL(string: "\(Self.base)\(path)") else { throw IntegrationError.notAuthorized }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401: throw IntegrationError.server("Notion refused the secret.")
        case 403: throw IntegrationError.server("The Notion integration may not change this page. Give it the \"Update content\" capability.")
        case 404: throw IntegrationError.server("Notion cannot see that database. Add the integration under ••• → Connections.")
        case 429: throw IntegrationError.server("Notion is busy (rate limit).")
        default: throw IntegrationError.server("Notion answered \(status).")
        }
    }

    // MARK: Running tasks

    /// Tasks the user set to "In progress" (or whose timer checkbox is ticked), newest start first.
    func runningTasks() async throws -> [NotionRunningTask] { Self.running(from: try await query()) }

    /// Ends a running task in Notion: its status goes back to a "stopped" option (Not started, To do, Paused…), or the
    /// timer checkbox is cleared.
    func stop(_ task: NotionRunningTask) async throws {
        var value: [String: Any]
        switch task.kind {
        case .checkbox:
            value = ["checkbox": false]
        case .status, .select:
            let name = try await stopOption(for: task)
            value = [task.kind == .status ? "status" : "select": ["name": name]]
        }
        _ = try await send("PATCH", "/pages/\(task.id)", body: ["properties": [task.property: value]])
    }

    private var stopOptions: [String: String] = [:]

    private func stopOption(for task: NotionRunningTask) async throws -> String {
        if let known = stopOptions[task.property] { return known }
        guard let database = IntegrationCredentials.token(for: databaseKey) else { throw IntegrationError.notAuthorized }
        let data = try await send("GET", "/databases/\(database)")
        guard let name = Self.stopOption(forProperty: task.property, kind: task.kind, in: data) else {
            throw IntegrationError.server("No status in \"\(task.property)\" to stop the task with.")
        }
        stopOptions[task.property] = name
        return name
    }

    // MARK: Parsing (pure, tested)

    /// The 32-hex database ID from an address (`notion.so/ws/<name>-<id>?v=…`), a dashed UUID or the bare ID.
    nonisolated static func databaseID(from text: String) -> String? {
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "?").first.map(String.init) ?? ""
        let compact = path.replacingOccurrences(of: "-", with: "")
        guard compact.count >= 32 else { return nil }
        let tail = String(compact.suffix(32)).lowercased()
        return tail.allSatisfy({ $0.isHexDigit }) ? tail : nil
    }

    static let runningNames: Set<String> = ["in progress", "doing", "started", "working", "working on it", "in work", "active",
                                            "в роботі", "у роботі", "в процесі", "у процесі", "виконується"]
    /// Names tried first when a running task is stopped.
    static let stoppedPreference = ["not started", "to do", "todo", "paused", "backlog", "not running", "stopped",
                                    "не розпочато", "до виконання", "на паузі"]
    static let timerCheckboxNames: Set<String> = ["timer", "running", "working", "in progress", "doing", "в роботі"]

    nonisolated static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? plain.date(from: text)
    }

    /// Tasks that run now: a status or select named like "In progress", or a checkbox named like "Timer" that is ticked. The
    /// start is the page's last edit (when the status changed). Newest first.
    nonisolated static func running(from data: Data) -> [NotionRunningTask] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = json["results"] as? [[String: Any]] else { return [] }
        let found: [NotionRunningTask] = pages.compactMap { page in
            guard let id = page["id"] as? String, page["archived"] as? Bool != true, page["in_trash"] as? Bool != true,
                  let properties = page["properties"] as? [String: [String: Any]] else { return nil }
            var title: String?
            var hit: (String, NotionRunningTask.Kind)?
            for (name, property) in properties.sorted(by: { $0.key < $1.key }) {
                switch property["type"] as? String {
                case "title":
                    title = (property["title"] as? [[String: Any]])?.compactMap { $0["plain_text"] as? String }.joined()
                case "status", "select":
                    let type = property["type"] as! String
                    let value = (property[type] as? [String: Any])?["name"] as? String
                    if hit == nil, let value, runningNames.contains(value.lowercased()) { hit = (name, type == "status" ? .status : .select) }
                case "checkbox":
                    if hit == nil, property["checkbox"] as? Bool == true, timerCheckboxNames.contains(name.lowercased()) { hit = (name, .checkbox) }
                default: break
                }
            }
            guard let (property, kind) = hit, let title, !title.isEmpty else { return nil }
            let edited = (page["last_edited_time"] as? String).flatMap(parseDate) ?? Date()
            return NotionRunningTask(id: id, title: title, url: (page["url"] as? String).flatMap(URL.init(string:)),
                                     property: property, kind: kind, startedAt: edited)
        }
        return found.sorted { $0.startedAt > $1.startedAt }
    }

    /// The option a stopped task gets, from the database's own description (`GET /databases/{id}`): the first of the usual
    /// names, else the first option that is neither running nor done.
    nonisolated static func stopOption(forProperty name: String, kind: NotionRunningTask.Kind, in data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let property = (json["properties"] as? [String: [String: Any]])?[name],
              let type = property["type"] as? String, let options = (property[type] as? [String: Any])?["options"] as? [[String: Any]] else { return nil }
        let names = options.compactMap { $0["name"] as? String }
        if let preferred = stoppedPreference.compactMap({ want in names.first { $0.lowercased() == want } }).first { return preferred }
        return names.first { !runningNames.contains($0.lowercased()) && !doneNames.contains($0.lowercased()) }
    }

    static let doneNames: Set<String> = ["done", "complete", "completed", "finished", "closed", "cancelled", "canceled", "archived", "готово", "завершено"]

    /// Open tasks from a database query. The title is the title property; done is a status (or select) named like
    /// "Done" or a checked checkbox named like "Done"; the date is the first date property.
    nonisolated static func tasks(from data: Data) -> [IntegrationTask] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = json["results"] as? [[String: Any]] else { return [] }
        return pages.compactMap { task(from: $0) }
    }

    /// One page of the query as an open task. Not optimised: the optimiser of Swift 6.0.3 crashes on this code when
    /// building for Apple silicon.
    @_optimize(none)
    private nonisolated static func task(from page: [String: Any]) -> IntegrationTask? {
        guard let id = page["id"] as? String, page["archived"] as? Bool != true, page["in_trash"] as? Bool != true,
              let properties = page["properties"] as? [String: [String: Any]] else { return nil }
        var title: String?, due: String?
        for (name, property) in properties.sorted(by: { $0.key < $1.key }) {
            switch property["type"] as? String {
            case "title":
                title = (property["title"] as? [[String: Any]])?.compactMap { $0["plain_text"] as? String }.joined()
            case "status", "select":
                let value = (property[property["type"] as! String] as? [String: Any])?["name"] as? String
                if let value, doneNames.contains(value.lowercased()) { return nil }
            case "checkbox":
                if property["checkbox"] as? Bool == true, doneNames.contains(name.lowercased()) { return nil }
            case "date":
                if due == nil, let start = (property["date"] as? [String: Any])?["start"] as? String { due = start }
            default: break
            }
        }
        guard let title, !title.isEmpty else { return nil }
        let parsed = due.flatMap { TodoistIntegration.parseDue(["date": $0]) }
        return IntegrationTask(id: id, title: title, due: parsed?.date, hasTime: parsed?.hasTime ?? false, project: nil, priority: 0,
                               url: (page["url"] as? String).flatMap(URL.init(string:)))
    }
}


/// A Notion task that is running: set to "In progress", or its timer checkbox is ticked.
struct NotionRunningTask: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case status, select, checkbox }
    var id: String
    var title: String
    var url: URL?
    /// The property that says it runs, so stopping can write it back.
    var property: String
    var kind: Kind
    var startedAt: Date
}
