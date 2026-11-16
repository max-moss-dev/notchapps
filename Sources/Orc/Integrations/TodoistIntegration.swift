import Foundation

/// Todoist through its API with the user's personal token (Todoist → Settings → Integrations → Developer).
@MainActor
final class TodoistIntegration: TaskIntegration {
    let id = "todoist"
    let name = "Todoist"
    let icon = "checkmark.circle"
    let summary = "Tasks due today or overdue, with a Done button."
    let category = IntegrationCategory.tasks
    var badgeBundleID: String? { "com.todoist.mac.Todoist" }
    let auth = IntegrationAuth.token(help: "Todoist → Settings → Integrations → Developer → API token.",
                                     url: URL(string: "https://app.todoist.com/app/settings/integrations/developer"), extra: nil)

    let oauthProvider: String? = "todoist"

    private static let base = "https://api.todoist.com/api/v1"
    var isAuthorized: Bool { IntegrationCredentials.token(for: id) != nil }

    /// Tries the token before keeping it, so a typo shows up at once.
    func connect(token: String, extra: String?) async throws {
        try IntegrationCredentials.save(token, for: id)
        do { _ = try await request("/projects") } catch { IntegrationCredentials.remove(for: id); throw error }
    }

    func fetchTasks() async throws -> [IntegrationTask] {
        let tasksData = try await request("/tasks/filter?query=" + "today | overdue".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)
        let projectsData = try? await request("/projects")
        let projects = projectsData.map(Self.projectNames) ?? [:]
        return Self.tasks(from: tasksData, projects: projects)
    }

    func complete(_ taskID: String) async throws {
        _ = try await request("/tasks/\(taskID)/close", method: "POST")
    }

    private func request(_ path: String, method: String = "GET") async throws -> Data {
        guard let token = IntegrationCredentials.token(for: id) else { throw IntegrationError.notAuthorized }
        guard let url = URL(string: Self.base + path) else { throw IntegrationError.server("Bad address.") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw IntegrationError.server("Todoist refused the token.") }
        guard (200..<300).contains(status) else { throw IntegrationError.server("Todoist answered \(status).") }
        return data
    }

    // MARK: Parsing (pure, tested)

    /// The API answers `{"results": [...]}`; an older shape is a bare array. Both are read.
    nonisolated static func items(in data: Data) -> [[String: Any]] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        if let list = json as? [[String: Any]] { return list }
        return ((json as? [String: Any])?["results"] as? [[String: Any]]) ?? []
    }

    nonisolated static func projectNames(from data: Data) -> [String: String] {
        var names: [String: String] = [:]
        for item in items(in: data) {
            if let id = item["id"] as? String, let name = item["name"] as? String { names[id] = name }
        }
        return names
    }

    nonisolated static func tasks(from data: Data, projects: [String: String]) -> [IntegrationTask] {
        items(in: data).compactMap { item in
            guard let id = item["id"] as? String, let title = item["content"] as? String, item["checked"] as? Bool != true else { return nil }
            let due = parseDue(item["due"] as? [String: Any])
            // Todoist priority 4 is the highest (shown as p1).
            let priority = max(0, ((item["priority"] as? Int) ?? 1) - 1)
            return IntegrationTask(id: id, title: title, due: due?.date, hasTime: due?.hasTime ?? false,
                                   project: (item["project_id"] as? String).flatMap { projects[$0] },
                                   priority: priority, url: URL(string: "https://app.todoist.com/app/task/\(id)"))
        }
    }

    nonisolated static func parseDue(_ due: [String: Any]?) -> (date: Date, hasTime: Bool)? {
        guard let due, let text = due["date"] as? String else { return nil }
        if text.count == 10 {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: text).map { ($0, false) }
        }
        // Floating times have no zone and mean the user's local time; fixed ones end in Z or an offset.
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return (date, true) }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return (date, true) }
        let local = DateFormatter()
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return local.date(from: text).map { ($0, true) }
    }
}
