import AppKit
import Combine
import Foundation

/// Polls the task integrations that are on and keeps their rows in the island current. One row per task, under the
/// integration's own island source.
@MainActor
final class IntegrationRunner {
    static let shared = IntegrationRunner()
    static let pollSeconds: TimeInterval = 60

    private var timer: Timer?
    private var observer: AnyCancellable?
    /// Row keys each integration has in the island now, to remove the ones that went away.
    private var published: [String: Set<String>] = [:]
    private var refreshing: Set<String> = []
    private var store: AppStore?

    private init() {}

    func start(store: AppStore) {
        self.store = store
        // The Productive timer comes with the same browser extension as music and video: whoever has that on gets it
        // switched on once (it can be switched off again).
        let flag = "migrated.productive-timer"
        if !UserDefaults.standard.bool(forKey: flag) {
            UserDefaults.standard.set(true, forKey: flag)
            if IntegrationRegistry.shared.isEnabled("browsermusic", in: store) { store.setIntegration("productive-timer", enabled: true) }
        }
        observer = store.$settings.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAll() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAll() }
        }
        NotificationCenter.default.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAll() }
        }
        refreshAll()
    }

    func refreshAll() {
        guard let store else { return }
        let registry = IntegrationRegistry.shared
        for integration in registry.all.compactMap({ $0 as? any TaskIntegration }) {
            if registry.isEnabled(integration.id, in: store), integration.isAuthorized {
                refresh(integration)
            } else {
                clear(integration)
            }
        }
        for integration in registry.all.compactMap({ $0 as? any StatusIntegration }) {
            if registry.isEnabled(integration.id, in: store), integration.isAuthorized {
                integration.start()
            } else {
                integration.stop()
                IslandService.shared.end(appID: integration.sourceID)
            }
        }
    }

    func refresh(_ integration: any TaskIntegration) {
        guard !refreshing.contains(integration.id) else { return }
        refreshing.insert(integration.id)
        Task { @MainActor in
            defer { refreshing.remove(integration.id) }
            do {
                let tasks = try await integration.fetchTasks()
                remember(tasks)
                IntegrationRegistry.shared.setError(nil, for: integration.id)
                publish(tasks, from: integration)
            } catch {
                IntegrationRegistry.shared.setError(error.localizedDescription, for: integration.id)
                AppLog.warn("\(integration.name): \(error.localizedDescription)", source: "integration")
            }
        }
    }

    private func publish(_ tasks: [IntegrationTask], from integration: any TaskIntegration) {
        let island = IslandService.shared
        let rows = TaskRows.rows(from: tasks, integration: integration.name, icon: integration.icon, canComplete: integration.canComplete, now: Date())
        let keys = Set(rows.map(\.key))
        // The first poll only learns what is there; after that a new task flies in.
        let fresh = integration.flyBundleIDs == nil ? [] : TaskRows.newKeys(previous: published[integration.id], current: rows.map(\.key))
        let flying = rows.last { fresh.contains($0.key) }
        for gone in (published[integration.id] ?? []).subtracting(keys) { island.end(appID: integration.sourceID, key: gone) }
        for row in rows where row.key != flying?.key { island.update(appID: integration.sourceID, key: row.key, content: row.content) }
        published[integration.id] = keys
        if let flying, let bundleIDs = integration.flyBundleIDs {
            let source = integration.sourceID
            Task { @MainActor in
                await IslandFlight.fly(from: FlightSource.rect(forBundleIDs: bundleIDs), picture: nil, sourceID: source,
                                       landing: (flying.key, flying.content))
            }
        }
    }

    private func clear(_ integration: any Integration) {
        guard published[integration.id] != nil else { return }
        IslandService.shared.end(appID: integration.sourceID)
        published[integration.id] = nil
    }

    /// A button on one of the rows.
    func perform(_ actionID: String, source: UUID, key: String) {
        if let other = IntegrationRegistry.shared.integration(source: source), !(other is any TaskIntegration) {
            other.perform(actionID, key: key)
            return
        }
        guard let integration = IntegrationRegistry.shared.integration(source: source) as? any TaskIntegration,
              key.hasPrefix("task-") else { return }
        let taskID = String(key.dropFirst("task-".count))
        switch actionID {
        case "done":
            // The row goes at once; the next refresh brings it back if the service refused.
            IslandService.shared.end(appID: source, key: key)
            published[integration.id]?.remove(key)
            Task { @MainActor in
                do { try await integration.complete(taskID) }
                catch { IntegrationRegistry.shared.setError("Could not complete: \(error.localizedDescription)", for: integration.id) }
                refresh(integration)
            }
        case "open":
            if let url = lastURLs[key] { NSWorkspace.shared.open(url) }
        default:
            break
        }
    }

    /// Open links by row key, filled when rows are published.
    private(set) var lastURLs: [String: URL] = [:]
    func remember(_ tasks: [IntegrationTask]) { lastURLs = Dictionary(tasks.compactMap { t in t.url.map { ("task-\(t.id)", $0) } }, uniquingKeysWith: { a, _ in a }) }
}
