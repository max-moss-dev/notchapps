import Combine
import Foundation

/// One task timer at a time: when a task timer starts (a task in the Tasks app, a Productive timer, later Notion or
/// Todoist), the others that run are stopped, unless the user allowed several (Settings → Timers).
///
/// A task timer is an island activity from the Tasks app or from an integration that `tracksTime`, that counts (a
/// `startedAt` or an `endsAt`) and is not paused. It is stopped with its own "stop" or "pause" button, the same action
/// the user would press, so each app or integration ends its timer its own way.
@MainActor
final class TaskTimerCoordinator {
    static let shared = TaskTimerCoordinator()

    private var cancellable: AnyCancellable?
    /// The timers that ran at the last look; nil until the first look (what already runs at launch is left alone).
    private var known: Set<String>?

    private init() {}

    func start() {
        guard cancellable == nil else { return }
        cancellable = IslandService.shared.activitiesPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] activities in MainActor.assumeIsolated { self?.check(activities) } }
    }

    private func check(_ activities: [IslandService.Activity]) {
        let store = AppStore.shared
        let timers = activities.filter { Self.isTaskTimer($0, in: store) }
        let now = Set(timers.map(\.id))
        defer { known = now }
        guard let known, !(store.settings.islandSeveralTimers ?? false) else { return }
        // Activities are newest first: the newest one that just started keeps running.
        guard let keeper = timers.first(where: { !known.contains($0.id) }) else { return }
        for other in timers where other.id != keeper.id {
            // An integration has one timer: a second activity from the same one is the same timer seen again (a Productive
            // timer shows in every open Productive tab), and stopping it would stop the real timer.
            if other.appID == keeper.appID, IntegrationRegistry.shared.integration(source: other.appID) != nil { continue }
            stop(other)
        }
    }

    private func stop(_ timer: IslandService.Activity) {
        guard let action = Self.stopAction(for: timer) else { return }
        AppLog.info("Timer \"\(timer.content.title)\" stopped: another task timer started", source: "island")
        if IntegrationRegistry.shared.integration(source: timer.appID) != nil {
            IntegrationRunner.shared.perform(action.id, source: timer.appID, key: timer.key)
        } else {
            SurfacePages.emit(appID: timer.appID, type: "action",
                              data: ["zone": SurfaceZone.island.rawValue, "id": action.id, "activity": timer.key])
        }
    }

    // MARK: Pure

    /// The Tasks app's runtime id.
    nonisolated static let tasksAppRuntimeID = "notes"

    static func isTaskTimer(_ activity: IslandService.Activity, in store: AppStore) -> Bool {
        let content = activity.content
        guard !activity.waits, content.style != .media, content.playing != false,
              content.startedAt != nil || content.endsAt != nil else { return false }
        if let integration = IntegrationRegistry.shared.integration(source: activity.appID) { return integration.tracksTime }
        return store.miniApp(with: activity.appID)?.runtimeID == tasksAppRuntimeID
    }

    /// The button that ends the timer: "stop" or "pause".
    nonisolated static func stopAction(for activity: IslandService.Activity) -> IslandContent.Action? {
        activity.content.actions.first { $0.id == "stop" } ?? activity.content.actions.first { $0.id == "pause" }
    }
}
