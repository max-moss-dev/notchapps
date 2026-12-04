import Foundation

/// What a running image job looks like in the notch: a live row with a ring that fills while Codex works (also in the
/// closed notch), and when it ends a notice that opens Try-on on the result when it is clicked.
@MainActor
enum GenerationStatus {
    static let sourceID = UUID(uuidString: "0BC0B1A5-0000-4000-8000-000000000003")!
    /// About how long a picture takes; the ring fills towards it and waits near the end.
    nonisolated static let expectedSeconds: Double = 150

    private struct Job { var title: String; var detail: String; var since: Date }
    private static var jobs: [String: Job] = [:]
    private static var ticker: Task<Void, Never>?

    nonisolated static func progress(elapsed: TimeInterval) -> Double { min(0.94, max(0.04, elapsed / expectedSeconds)) }

    static func handle(_ event: TryOnEvent, island: IslandService = .shared) {
        switch event {
        case .started(let id, let title, let detail):
            jobs[id] = Job(title: title, detail: detail, since: Date())
            publish(id, island: island, quiet: false)
            guard ticker == nil else { return }
            ticker = Task { @MainActor in
                while !Task.isCancelled, !jobs.isEmpty {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    for id in jobs.keys { publish(id, island: .shared, quiet: true) }
                }
                ticker = nil
            }
        case .ended(let id):
            guard jobs.removeValue(forKey: id) != nil else { return }
            island.end(appID: sourceID, key: id, announceStop: false)
            if jobs.isEmpty { ticker?.cancel(); ticker = nil }
        case .finished(let id, let title, let body, let ok, let characterID, let resultID):
            if jobs.removeValue(forKey: id) != nil { island.end(appID: sourceID, key: id, announceStop: false) }
            let shown = island.notifyInIsland(title: title, body: body, icon: "tshirt.fill", ok: ok) {
                TryOnStore.shared.show(characterID: characterID, resultID: resultID)
                if let app = island.app(.tryOn, in: .shared) { island.openApp(app.id, store: .shared) }
            }
            if !shown { AppNotices.shared.post(title: title, body: body) }
        }
    }

    private static func publish(_ id: String, island: IslandService, quiet: Bool) {
        guard let job = jobs[id] else { return }
        let seconds = Int(Date().timeIntervalSince(job.since))
        var content = IslandContent(icon: "wand.and.stars", title: job.title,
                                    subtitle: "\(job.detail) · \(seconds / 60):\(String(format: "%02d", seconds % 60))",
                                    progress: progress(elapsed: Date().timeIntervalSince(job.since)), tint: "#B58CFF")
        content.level = .live
        content.quiet = quiet
        island.update(appID: sourceID, key: id, content: content)
    }
}
