import Foundation

/// One Claude artifact a Claude Code session published, as the Artifacts app lists it.
struct ArtifactEntry: Codable, Equatable, Sendable {
    var url: String
    var title: String
    var project: String
    /// Milliseconds since 1970 (what `Date.now()` gives the page).
    var at: Double
}

/// The artifacts Claude Code publishes, kept for the Artifacts app. The `PostToolUse` hook of the `Artifact` tool
/// (see `ClaudeCodeHooks`) turns its input and result into an entry; the list lives in the app's data folder as
/// `artifacts.json`, which the page reads with `chubi.readDataFile`. Only the link, the title and the project are kept,
/// never the page itself.
enum ArtifactLog {
    /// The app's folder in `Apps/` and in `Data/`.
    nonisolated static let folderName = "artifacts"
    nonisolated static let fileName = "artifacts.json"
    nonisolated static let limit = 50

    /// The entry for a `PostToolUse` payload of the `Artifact` tool, or nil when it published nothing (another tool, a
    /// read or a list, an upload to the asset store, or no claude.ai link in the result). `title` is empty when Claude
    /// gave none (an update keeps the title the entry already has).
    nonisolated static func entry(from payload: [String: Any], now: Date = Date()) -> ArtifactEntry? {
        guard payload["tool_name"] as? String == "Artifact" else { return nil }
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let action = input["action"] as? String ?? "publish"
        guard action == "publish", input["asset"] as? Bool != true else { return nil }
        guard let url = link(in: payload["tool_response"]) ?? link(in: input["url"]) else { return nil }
        var title = (input["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if title.isEmpty, let path = input["file_path"] as? String {
            title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        }
        let project = (payload["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        return ArtifactEntry(url: url, title: String(title.prefix(120)), project: project, at: (now.timeIntervalSince1970 * 1000).rounded())
    }

    /// The first claude.ai artifact link in a tool result (text, or JSON holding text).
    nonisolated static func link(in value: Any?) -> String? {
        var text = ""
        if let string = value as? String {
            text = string
        } else if let value, JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) {
            text = String(decoding: data, as: UTF8.self)
        }
        // JSON escapes slashes as \/ in some encoders.
        text = text.replacingOccurrences(of: "\\/", with: "/")
        guard let range = text.range(of: #"https://claude\.ai/(?:code/)?artifact/[A-Za-z0-9_-]+"#, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    /// Puts `entry` first in `list`, replacing an older entry for the same link (it keeps the old title when the new one
    /// is empty), and keeps the newest `limit`.
    nonisolated static func merged(_ entry: ArtifactEntry, into list: [ArtifactEntry]) -> [ArtifactEntry] {
        var entry = entry
        let old = list.first { $0.url == entry.url }
        if entry.title.isEmpty { entry.title = old?.title ?? "Artifact" }
        if entry.project.isEmpty { entry.project = old?.project ?? "" }
        return Array(([entry] + list.filter { $0.url != entry.url }).prefix(limit))
    }

    /// Adds `entry` to `folder/artifacts.json`.
    nonisolated static func record(_ entry: ArtifactEntry, in folder: URL) {
        let file = folder.appendingPathComponent(fileName)
        let old = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }?.artifacts ?? []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(Stored(artifacts: merged(entry, into: old))).write(to: file, options: .atomic)
        } catch {
            AppLog.error("Artifacts: could not save the list: \(error.localizedDescription)")
        }
    }

    private struct Stored: Codable { var artifacts: [ArtifactEntry] }
}
