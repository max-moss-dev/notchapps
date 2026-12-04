import AppKit
import Foundation

/// A Claude artifact the notch can open. Claude Desktop keeps no list of a user's artifacts on disk, so this list is
/// Chubi's own: links added by hand (or by Claude, which can write the file), kept in `artifacts.json`.
struct SavedArtifact: Codable, Identifiable, Equatable {
    /// The artifact's id from its link.
    var id: String
    var title: String
    var url: String
    /// "page", "doc" or "design".
    var kind: String?
    var updated: Date?
    /// Kept on top of the Artifacts app and on the launcher.
    var pinned: Bool?

    var link: URL? { URL(string: url) }
}

/// An artifact installed as an app by Claude Desktop (listed in its `artifact-apps-installed.json`).
struct InstalledArtifactApp: Identifiable, Equatable {
    let id: String
    let name: String
    let bundle: URL
}

@MainActor
final class ArtifactsStore: ObservableObject {
    static let shared = ArtifactsStore()

    @Published private(set) var saved: [SavedArtifact] = []
    @Published private(set) var installed: [InstalledArtifactApp] = []

    private let file: NativeAppFile<[SavedArtifact]>
    private let home: URL

    init(file: NativeAppFile<[SavedArtifact]> = NativeAppFile("artifacts.json"),
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.file = file
        self.home = home
        reload()
    }

    /// Reads both lists again; cheap enough for a page that looks every few seconds.
    func reload() {
        let list = (file.load() ?? []).sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
        if list != saved { saved = list }
        let apps = Self.installedApps(home: home)
        if apps != installed { installed = apps }
    }

    @discardableResult
    func add(link: String, title: String?) -> Bool {
        guard let id = Self.artifactID(from: link) else { return false }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = saved
        if let index = list.firstIndex(where: { $0.id == id }) {
            if let name, !name.isEmpty { list[index].title = name }
        } else {
            list.append(SavedArtifact(id: id, title: (name?.isEmpty == false ? name : nil) ?? "Artifact \(id.prefix(6))",
                                      url: "https://claude.ai/artifact/\(id)", kind: nil, updated: Date()))
        }
        save(list)
        return true
    }

    func rename(_ id: String, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = saved.firstIndex(where: { $0.id == id }) else { return }
        var list = saved
        list[index].title = name
        save(list)
    }

    func remove(_ id: String) { save(saved.filter { $0.id != id }) }

    var pinned: [SavedArtifact] { saved.filter { $0.pinned == true } }

    func togglePin(_ id: String) {
        guard let index = saved.firstIndex(where: { $0.id == id }) else { return }
        var list = saved
        list[index].pinned = list[index].pinned == true ? nil : true
        save(list)
    }

    /// The installed Claude app with the artifact's name, whose icon stands for it (an installed artifact has its own).
    func installedApp(named title: String) -> InstalledArtifactApp? {
        installed.first { $0.name.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// The organisation Claude Desktop keeps the artifacts under, from its list of installed artifact apps.
    nonisolated static func claudeOrg(home: URL) -> String? {
        let list = home.appendingPathComponent("Library/Application Support/Claude/artifact-apps-installed.json")
        guard let data = try? Data(contentsOf: list),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = root["apps"] as? [[String: Any]] else { return nil }
        return apps.compactMap { $0["org"] as? String }.first
    }

    private func save(_ list: [SavedArtifact]) {
        file.save(list)
        saved = list.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    /// `claude.ai/artifact/<id>` (also `claude.ai/code/artifact/<id>`); the id is letters and digits (or a UUID).
    nonisolated static func artifactID(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https", url.host == "claude.ai" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let index = parts.firstIndex(of: "artifact"), parts.indices.contains(index + 1) else { return nil }
        let id = parts[index + 1]
        return id.range(of: #"\A[A-Za-z0-9-]{8,64}\z"#, options: .regularExpression) != nil ? id : nil
    }

    /// The artifacts installed as apps whose bundle is still on this Mac (`~/Applications/Claude Apps`).
    nonisolated static func installedApps(home: URL) -> [InstalledArtifactApp] {
        let list = home.appendingPathComponent("Library/Application Support/Claude/artifact-apps-installed.json")
        guard let data = try? Data(contentsOf: list),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = root["apps"] as? [[String: Any]] else { return [] }
        let folders = [home.appendingPathComponent("Applications/Claude Apps", isDirectory: true),
                       URL(fileURLWithPath: "/Applications/Claude Apps", isDirectory: true)]
        return apps.compactMap { entry in
            guard let bundle = entry["bundle"] as? String, !bundle.contains("/"),
                  let found = folders.map({ $0.appendingPathComponent(bundle) }).first(where: { FileManager.default.fileExists(atPath: $0.path) })
            else { return nil }
            return InstalledArtifactApp(id: entry["installId"] as? String ?? bundle,
                                        name: (bundle as NSString).deletingPathExtension, bundle: found)
        }
    }
}

/// Opens an artifact where it belongs: in the Claude app when it is installed (it is signed in there, the browser may
/// not be), in the browser when it is not.
@MainActor
enum ArtifactOpener {
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) }

    /// The link the Claude app itself uses for "open in app" (`claude://claude.ai/artifact/<id>?org=<org>`).
    nonisolated static func deepLink(id: String, org: String?) -> URL? {
        var parts = URLComponents()
        parts.scheme = "claude"
        parts.host = "claude.ai"
        parts.path = "/artifact/\(id)"
        if let org { parts.queryItems = [URLQueryItem(name: "org", value: org)] }
        return parts.url
    }

    static func open(_ artifact: SavedArtifact, service: IslandService, store: AppStore) {
        // The notch tucks away first, so it does not cover what opens.
        service.close(store: store)
        let web = artifact.link ?? URL(string: "https://claude.ai/artifact/\(artifact.id)")
        guard let app = claudeApp, let link = deepLink(id: artifact.id, org: ArtifactsStore.claudeOrg(home: FileManager.default.homeDirectoryForCurrentUser)) else {
            if let web { NSWorkspace.shared.open(web) }
            return
        }
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil, let web { Task { @MainActor in NSWorkspace.shared.open(web) } }
        }
    }
}
