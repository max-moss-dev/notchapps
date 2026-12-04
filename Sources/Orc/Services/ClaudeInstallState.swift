import Foundation

/// Whether Chubi's extension is already in Claude, read from the files Claude keeps: the notch hides its
/// "add Chubi to Claude" card once it is. Nothing here changes anything in Claude.
struct ClaudeInstallState: Equatable {
    var extensionAdded = false

    static func read(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeInstallState {
        let support = home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
        let fileManager = FileManager.default
        func data(_ url: URL) -> Data? { try? Data(contentsOf: url) }

        let extensionFolders = (try? fileManager.contentsOfDirectory(atPath: support.appendingPathComponent("Claude Extensions").path)) ?? []
        let added = extensionAdded(installations: data(support.appendingPathComponent("extensions-installations.json")),
                                   folders: extensionFolders)

        return ClaudeInstallState(extensionAdded: added)
    }

    private static var key: String { AppIdentity.name.lowercased() }

    /// `extensions-installations.json` is `{"extensions": {"<id>": {…}}}`; ours is `local.mcpb.chubi.chubi`.
    static func extensionAdded(installations: Data?, folders: [String] = []) -> Bool {
        if folders.contains(where: { $0.lowercased().contains(key) }) { return true }
        guard let installations,
              let root = try? JSONSerialization.jsonObject(with: installations) as? [String: Any],
              let extensions = root["extensions"] as? [String: Any] else { return false }
        return extensions.keys.contains { $0.lowercased().contains(key) }
    }
}

@MainActor
final class ClaudeInstallWatcher: ObservableObject {
    static let shared = ClaudeInstallWatcher()
    @Published private(set) var state = ClaudeInstallState()

    /// Set after the first read, so an extension that was already there at launch does not announce itself.
    private var hasRead = false
    private var polling: Task<Void, Never>?
    /// Where the notice goes; injectable for tests.
    var announce: () -> Void = {
        AppNotices.shared.post(title: "Chubi is connected to Claude", body: "The extension is installed. Claude can build Chubi apps now.")
    }

    /// Reads the files off the main thread; the card follows when the answer changes.
    func refresh() {
        Task.detached(priority: .utility) { [weak self] in
            let latest = ClaudeInstallState.read()
            await MainActor.run { self?.apply(latest) }
        }
    }

    /// Takes a read: a notice when the extension turned up since the last one.
    func apply(_ latest: ClaudeInstallState) {
        let justAdded = hasRead && !state.extensionAdded && latest.extensionAdded
        hasRead = true
        guard state != latest else { return }
        state = latest
        if justAdded { announce() }
    }

    /// After the file was opened with Claude: looks every few seconds (for up to ten minutes) until the extension is
    /// in, so the notice comes even when no Chubi page is open.
    func watchUntilAdded() {
        polling?.cancel()
        polling = Task { [weak self] in
            let latest = await Task.detached(priority: .utility) { ClaudeInstallState.read() }.value
            self?.apply(latest)
            for _ in 0..<200 {
                guard !Task.isCancelled, let self, !self.state.extensionAdded else { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                let latest = await Task.detached(priority: .utility) { ClaudeInstallState.read() }.value
                self.apply(latest)
            }
        }
    }
}
