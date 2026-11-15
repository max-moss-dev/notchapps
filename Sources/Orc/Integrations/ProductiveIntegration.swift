import Foundation

/// Productive: your open tasks that are due today or overdue. Read only: Orc may not close a task there
/// (`ConnectorPolicy` allows only workflow status changes for apps), so rows have no Done button.
@MainActor
final class ProductiveIntegration: TaskIntegration {
    let id = "productive"
    let name = "Productive"
    let icon = "checklist"
    let summary = "Your tasks due today or overdue."
    let category = IntegrationCategory.tasks
    let auth = IntegrationAuth.token(help: "Productive → Settings → API integrations. The same page shows the organization ID.",
                                     url: URL(string: "https://app.productive.io/"), extra: "Organization ID")
    let canComplete = false

    private var account: ConnectorService.Account? { ConnectorService.shared.accounts[.productive] }
    var isAuthorized: Bool { account != nil }

    func connect(token: String, extra: String?) async throws {
        await ConnectorService.shared.connect(.productive, token: token, organizationID: extra ?? "")
        if let message = ConnectorService.shared.error, account == nil { throw IntegrationError.server(message) }
    }

    func disconnect() { ConnectorService.shared.disconnect(.productive) }

    func fetchTasks() async throws -> [IntegrationTask] {
        guard let account, let person = account.personID else { throw IntegrationError.notAuthorized }
        let data = try await ConnectorService.shared.get(.productive, path: "/tasks", query: [
            URLQueryItem(name: "filter[assignee_id]", value: person),
            URLQueryItem(name: "filter[status]", value: "1"),
            URLQueryItem(name: "sort", value: "due_date"),
            URLQueryItem(name: "page[size]", value: "100"),
        ])
        return Self.tasks(from: data, organizationID: account.organizationID)
    }

    func complete(_ taskID: String) async throws {}

    /// Open tasks with a due date of today or earlier.
    nonisolated static func tasks(from data: Data, organizationID: String, today: Date = Date(), calendar: Calendar = .current) -> [IntegrationTask] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else { return [] }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: today)) ?? today
        return items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let attributes = item["attributes"] as? [String: Any] ?? [:]
            guard attributes["closed"] as? Bool != true, let title = attributes["title"] as? String,
                  let dueText = attributes["due_date"] as? String, let due = formatter.date(from: dueText), due < endOfToday else { return nil }
            return IntegrationTask(id: id, title: title, due: due, hasTime: false, project: nil, priority: 0,
                                   url: URL(string: "https://app.productive.io/\(organizationID)/tasks/\(id)"))
        }
    }
}
