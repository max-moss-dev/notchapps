import EventKit
import Foundation

/// Apple Reminders through EventKit: what is due today or overdue, and a Done button.
@MainActor
final class RemindersIntegration: TaskIntegration {
    let id = "reminders"
    let name = "Reminders"
    let icon = "checklist"
    let summary = "Reminders due today or overdue, with a Done button."
    let category = IntegrationCategory.tasks
    var badgeBundleID: String? { "com.apple.reminders" }
    let auth = IntegrationAuth.permission

    private let store = EKEventStore()

    var isAuthorized: Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14.0, *) { return status == .fullAccess }
        return status == .authorized
    }

    func authorize() async throws {
        let granted: Bool
        if #available(macOS 14.0, *) { granted = try await store.requestFullAccessToReminders() }
        else { granted = try await store.requestAccess(to: .reminder) }
        if !granted { throw IntegrationError.notAuthorized }
    }

    func disconnect() {}

    func fetchTasks() async throws -> [IntegrationTask] {
        guard isAuthorized else { throw IntegrationError.notAuthorized }
        let calendar = Calendar.current
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: endOfToday, calendars: nil)
        let store = self.store
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                // Mapped inside the callback: EKReminder is not Sendable.
                let tasks = (reminders ?? []).map { reminder -> IntegrationTask in
                    let components = reminder.dueDateComponents
                    return IntegrationTask(id: reminder.calendarItemIdentifier,
                                           title: reminder.title ?? "Untitled",
                                           due: components.flatMap { Calendar.current.date(from: $0) },
                                           hasTime: components?.hour != nil,
                                           project: reminder.calendar?.title,
                                           priority: Self.priority(reminder.priority),
                                           url: nil)
                }
                continuation.resume(returning: tasks)
            }
        }
    }

    func complete(_ taskID: String) async throws {
        guard let reminder = store.calendarItem(withIdentifier: taskID) as? EKReminder else { throw IntegrationError.server("Reminder not found.") }
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
    }

    /// EventKit: 1-4 high, 5 medium, 6-9 low, 0 none.
    nonisolated static func priority(_ value: Int) -> Int {
        switch value {
        case 1...4: 3
        case 5: 2
        case 6...9: 1
        default: 0
        }
    }
}
