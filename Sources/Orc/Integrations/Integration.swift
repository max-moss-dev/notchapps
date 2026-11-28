import CryptoKit
import Foundation

/// How a user lets an integration reach their data.
enum IntegrationAuth: Equatable {
    /// Needs nothing (system events).
    case none
    /// A macOS permission prompt (Reminders, Calendar, Bluetooth).
    case permission
    /// A personal token the user pastes; `help` says where to find it.
    /// `extra` names a second field some services need next to the token (Productive: the organization ID).
    case token(help: String, url: URL?, extra: String? = nil)
}

enum IntegrationCategory: String, CaseIterable {
    case tasks = "Tasks and productivity"
    case system = "System"
    case music = "Music and media"
    case communication = "Communication"
    case developer = "Developer and AI"
}

/// One thing the notch can show or do for an outside app or a system event. Each one lives in its own file under
/// `Integrations/` and is listed once in `IntegrationRegistry.all`. See docs/integrations.md for the recipe.
@MainActor
protocol Integration: AnyObject {
    /// Stable, lowercase, never renamed: it keys the settings, the stored token and the island source.
    var id: String { get }
    var name: String { get }
    /// SF Symbol.
    var icon: String { get }
    var summary: String { get }
    var category: IntegrationCategory { get }
    var auth: IntegrationAuth { get }
    /// The auth server's name for the service when it offers "Sign in with"; nil when only a token works.
    var oauthProvider: String? { get }
    /// Whether the permission or token is in place now.
    var isAuthorized: Bool { get }
    /// Asks for the permission (`.permission`); a token is saved with `IntegrationCredentials`.
    func authorize() async throws
    /// Forgets the account (token) or does nothing for permissions, which only System Settings can take back.
    func disconnect()
    /// Saves the token (and `extra`) after the service accepted it.
    func connect(token: String, extra: String?) async throws
    /// Whether its island rows are task timers (a running task counts time): starting one stops the others
    /// (`TaskTimerCoordinator`). Tasks services (Productive, Notion, Todoist) say true when they run timers.
    var tracksTime: Bool { get }
    /// The app this integration shows things from (Spotify, Notion, Reminders...): its icon sits small on the corner of
    /// each of its rows in the island, so it is clear where a row comes from. Nil for browser rows (they badge the browser).
    var badgeBundleID: String? { get }
    /// Extra setup shown in Settings while the integration is on.
    var setup: IntegrationSetup? { get }
    func perform(_ actionID: String, key: String)
}

/// A line and a button under an integration's switch in Settings, for setup that is neither a permission nor a token
/// (installing a browser extension).
struct IntegrationSetup {
    var note: String
    var button: String?
    var run: (@MainActor () -> Void)?
}

extension Integration {
    var oauthProvider: String? { nil }
    var setup: IntegrationSetup? { nil }
    var tracksTime: Bool { false }
    var badgeBundleID: String? { nil }
    /// A button on one of the integration's island rows (not tasks: those go through `TaskIntegration`).
    func perform(_ actionID: String, key: String) {}
    /// The island source this integration's activities belong to.
    var sourceID: UUID { IntegrationRegistry.sourceID(for: id) }
    func authorize() async throws {}
    func disconnect() { IntegrationCredentials.remove(for: id) }
    /// Checks and saves what the user pasted; throws a message for the user when the service refuses it.
    func connect(token: String, extra: String?) async throws { try IntegrationCredentials.save(token, for: id) }
}

/// An integration whose content is a list of tasks. The kit polls it, turns the tasks into island rows (see
/// `TaskRows`) and routes the Done button back to `complete`.
@MainActor
protocol TaskIntegration: Integration {
    func fetchTasks() async throws -> [IntegrationTask]
    func complete(_ taskID: String) async throws
    /// False when the service only lets us read (no Done button).
    var canComplete: Bool { get }
    /// Bundle IDs of the app the tasks live in. When set, a task that is new since the last poll flies into the notch
    /// from that app's window (or the top centre when it has none) instead of just appearing.
    var flyBundleIDs: [String]? { get }
}

extension TaskIntegration {
    var canComplete: Bool { true }
    var flyBundleIDs: [String]? { nil }
}

/// An integration that publishes its own island activities from an event or a timer (now playing, battery). The runner
/// starts it while it is switched on and authorized, and stops it otherwise; `start` and `stop` may be called twice.
@MainActor
protocol StatusIntegration: Integration {
    func start()
    func stop()
}

/// A task from any service, reduced to what the island shows.
struct IntegrationTask: Equatable, Sendable {
    var id: String
    var title: String
    var due: Date?
    /// False when only the day is known (all-day task).
    var hasTime = false
    var project: String?
    /// 0 none, 1 low, 2 medium, 3 high.
    var priority = 0
    var url: URL?
}

enum IntegrationError: LocalizedError {
    case notAuthorized
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized: "Not connected."
        case .server(let message): message
        }
    }
}

/// Where tokens live: a file only the user can read, like `ConnectorService`'s. A Keychain item would ask for the
/// password again after every unsigned build; this moves there once the app is signed with a Developer ID.
enum IntegrationCredentials {
    static var folder: URL { AppIdentity.supportFolder.appendingPathComponent("Credentials", isDirectory: true) }

    private static func url(_ id: String) -> URL { folder.appendingPathComponent("\(id).token") }

    static func token(for id: String) -> String? {
        guard let text = try? String(contentsOf: url(id), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func save(_ token: String, for id: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = url(id)
        try token.trimmingCharacters(in: .whitespacesAndNewlines).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func remove(for id: String) { try? FileManager.default.removeItem(at: url(id)) }
}

/// Every integration, which of them are on, and the island source of each.
@MainActor
final class IntegrationRegistry: ObservableObject {
    static let shared = IntegrationRegistry()

    let all: [any Integration] = [RemindersIntegration(), TodoistIntegration(), ProductiveIntegration(), ProductiveTimerIntegration(),
                                 NotionIntegration(), NotionTimerIntegration(), ArtifactTimerIntegration(), SpotifyIntegration(), BrowserMusicIntegration()]

    /// Last error of each integration, shown in Settings.
    @Published private(set) var errors: [String: String] = [:]

    private init() {}

    /// A fixed id per integration id, so the island's saved state keeps pointing at the same source across launches.
    nonisolated static func sourceID(for id: String) -> UUID {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let known = cachedSourceIDs[id] { return known }
        let digest = SHA256.hash(data: Data("notchapps.integration.\(id)".utf8))
        let bytes = Array(digest.prefix(16))
        let uuid = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                               bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        cachedSourceIDs[id] = uuid
        return uuid
    }

    /// The hash is worked out once per integration: it is asked for on every island update and button press.
    nonisolated(unsafe) private static var cachedSourceIDs: [String: UUID] = [:]
    private static let cacheLock = NSLock()

    func integration(_ id: String) -> (any Integration)? { all.first { $0.id == id } }
    func integration(source: UUID) -> (any Integration)? { bySource[source] }
    private lazy var bySource: [UUID: any Integration] = Dictionary(uniqueKeysWithValues: all.map { ($0.sourceID, $0) })

    /// Claude comes first: the one integration that belongs to it is on from the start, the rest wait for the user.
    nonisolated static let onByDefault: Set<String> = ["artifact-timer"]

    func isEnabled(_ id: String, in store: AppStore) -> Bool {
        Self.onByDefault.contains(id) ? !(store.settings.integrationsDisabled ?? []).contains(id)
            : (store.settings.integrationsEnabled ?? []).contains(id)
    }

    /// Sources of the integrations that are on; the island keeps their rows.
    func activeSourceIDs(in store: AppStore) -> Set<UUID> {
        Set(all.filter { isEnabled($0.id, in: store) }.map(\.sourceID))
    }

    func setError(_ message: String?, for id: String) {
        if let message { errors[id] = message } else { errors.removeValue(forKey: id) }
    }
}
