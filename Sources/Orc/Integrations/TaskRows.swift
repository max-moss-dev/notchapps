import Foundation

/// Turns an integration's tasks into island rows. Pure, so the ordering and wording are tested.
enum TaskRows {
    static let maxRows = 6
    /// A task whose time came this recently is something waiting for the user; older ones are just overdue.
    static let dueWindow: TimeInterval = 15 * 60

    struct Row: Equatable {
        var key: String
        var content: IslandContent
    }

    static func rows(from tasks: [IntegrationTask], integration: String, icon: String, canComplete: Bool = true, now: Date, calendar: Calendar = .current) -> [Row] {
        let sorted = tasks.sorted { a, b in
            let (ra, rb) = (rank(a, now: now), rank(b, now: now))
            if ra != rb { return ra < rb }
            if let da = a.due, let db = b.due, da != db { return da < db }
            if a.priority != b.priority { return a.priority > b.priority }
            return a.title < b.title
        }
        return sorted.prefix(maxRows).map { task in
            var content = IslandContent(icon: mark(for: task), title: task.title,
                                        subtitle: subtitle(for: task, integration: integration, now: now, calendar: calendar),
                                        tint: tint(for: task))
            content.level = isDueNow(task, now: now) ? .attention : .ambient
            content.actions = canComplete ? [.init(id: "done", title: "Done", icon: "checkmark")] : []
            if task.url != nil { content.actions.append(.init(id: "open", title: "Open", icon: "arrow.up.forward")) }
            return Row(key: "task-\(task.id)", content: content)
        }
    }

    /// Row keys in `current` that were not there at the last poll. Nothing is new on the first poll (`previous` is nil).
    static func newKeys(previous: Set<String>?, current: [String]) -> Set<String> {
        guard let previous else { return [] }
        return Set(current).subtracting(previous)
    }

    /// Due now first, then overdue, then today, then the rest.
    private static func rank(_ task: IntegrationTask, now: Date) -> Int {
        guard let due = task.due else { return 3 }
        if isDueNow(task, now: now) { return 0 }
        if due < now { return task.hasTime ? 1 : 2 }
        return 2
    }

    static func isDueNow(_ task: IntegrationTask, now: Date) -> Bool {
        guard task.hasTime, let due = task.due else { return false }
        return due <= now && now.timeIntervalSince(due) <= dueWindow
    }

    static func subtitle(for task: IntegrationTask, integration: String, now: Date, calendar: Calendar) -> String {
        var parts: [String] = []
        if let due = task.due {
            let startOfToday = calendar.startOfDay(for: now)
            let startOfDue = calendar.startOfDay(for: due)
            let days = calendar.dateComponents([.day], from: startOfToday, to: startOfDue).day ?? 0
            let time = task.hasTime ? due.formatted(date: .omitted, time: .shortened) : nil
            if days < 0 || (days == 0 && task.hasTime && due < now) {
                parts.append("Overdue")
            } else if days == 0 {
                parts.append(time.map { "Today \($0)" } ?? "Today")
            } else if days == 1 {
                parts.append(time.map { "Tomorrow \($0)" } ?? "Tomorrow")
            } else {
                parts.append(due.formatted(.dateTime.month(.abbreviated).day()))
            }
        }
        parts.append(task.project ?? integration)
        return parts.joined(separator: " · ")
    }

    private static func mark(for task: IntegrationTask) -> String {
        task.priority >= 3 ? "exclamationmark.circle" : "circle"
    }

    private static func tint(for task: IntegrationTask) -> String? {
        switch task.priority {
        case 3: "#FF6B5E"
        case 2: "#FFA94D"
        case 1: "#5AA9FF"
        default: nil
        }
    }
}
