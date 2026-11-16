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

    func fetchTasks() async throws -> [IntegrationTask] { Self.tasks(from: try await query()) }

    func complete(_ taskID: String) async throws {}

    private func query() async throws -> Data {
        guard let token = IntegrationCredentials.token(for: id), let database = IntegrationCredentials.token(for: databaseKey),
              let url = URL(string: "\(Self.base)/databases/\(database)/query") else { throw IntegrationError.notAuthorized }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "page_size": 50,
            "sorts": [["timestamp": "last_edited_time", "direction": "descending"]],
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401: throw IntegrationError.server("Notion refused the secret.")
        case 404: throw IntegrationError.server("Notion cannot see that database. Add the integration under ••• → Connections.")
        default: throw IntegrationError.server("Notion answered \(status).")
        }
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

    static let doneNames: Set<String> = ["done", "complete", "completed", "finished", "closed", "cancelled", "canceled", "archived", "готово", "завершено"]

    /// Open tasks from a database query. The title is the title property; done is a status (or select) named like
    /// "Done" or a checked checkbox named like "Done"; the date is the first date property.
    nonisolated static func tasks(from data: Data) -> [IntegrationTask] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = json["results"] as? [[String: Any]] else { return [] }
        return pages.compactMap { page in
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
}
