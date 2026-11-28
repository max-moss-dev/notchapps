import Foundation
import CryptoKit

/// User-authored island pages installed from Claude Desktop or Claude Code.
enum ClaudeMiniApps {
    static let directoryName = "ClaudeApps"
    static let entryName = "island.html"
    static let maximumBytes = 2_000_000
    private static let syncLimit = 16_384
    private static let syncFile = "artifact-sync.json"

    static func readSync(in folder: URL) throws -> [String: Any] {
        let file = folder.appendingPathComponent(syncFile)
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber, size.intValue <= syncLimit,
                  let state = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return snapshot(state)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return ["state": NSNull(), "revision": "empty"]
        }
    }

    static func writeSync(_ state: [String: Any], in folder: URL, expectedRevision: String? = nil) throws -> [String: Any] {
        // A page can post NaN or a Date, which would raise an Objective-C exception while encoding.
        guard JSONSerialization.isValidJSONObject(state) else {
            throw RuntimeWebBridgeError.invalidParameters("Shared state must be plain JSON")
        }
        let data = try JSONSerialization.data(withJSONObject: state)
        guard data.count <= syncLimit else {
            throw RuntimeWebBridgeError.invalidParameters("Shared state must fit within 16 KB")
        }
        let current = try readSync(in: folder)
        let previous = current["state"] as? [String: Any] ?? [:]
        if let existing = current["state"] as? NSDictionary, existing == state as NSDictionary {
            return current.merging(["applied": false]) { _, new in new }
        }
        if let expectedRevision, expectedRevision != current["revision"] as? String {
            return current.merging(["applied": false, "conflict": true]) { _, new in new }
        }
        // Older artifacts use a millisecond timestamp. A delayed write must not undo a later control.
        if expectedRevision == nil, let timestamp = (state["ts"] as? NSNumber)?.doubleValue,
           let previousTime = (previous["ts"] as? NSNumber)?.doubleValue, timestamp <= previousTime {
            return current.merging(["applied": false, "conflict": true]) { _, new in new }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(syncFile), options: .atomic)
        return snapshot(state).merging(["applied": true]) { _, new in new }
    }

    private static func snapshot(_ state: [String: Any]) -> [String: Any] {
        let bytes = (try? JSONSerialization.data(withJSONObject: state, options: .sortedKeys)) ?? Data()
        return ["state": state, "revision": SHA256.hash(data: bytes).description]
    }

    static func owns(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.range(of: #"\Aclaude-[a-z0-9]+(?:-[a-z0-9]+)*\z"#, options: .regularExpression) != nil
            && id.utf8.count <= 64
    }

    static func manifest(in folder: URL) throws -> RuntimeWebAppManifest {
        let id = folder.lastPathComponent
        let file = folder.appendingPathComponent(entryName)
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard owns(id), values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= maximumBytes else { throw InvalidPage() }
        let contents = try String(contentsOf: file, encoding: .utf8)
        let marker = "<!-- notchapps-name "
        guard let header = contents.split(separator: "\n", maxSplits: 1).first,
              header.hasPrefix(marker), header.hasSuffix(" -->"),
              let data = Data(base64Encoded: String(header.dropFirst(marker.count).dropLast(4))),
              let name = String(data: data, encoding: .utf8),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 80 else { throw InvalidPage() }
        return RuntimeWebAppManifest(id: id, name: name, details: "Created with Claude",
                                     icon: icon(id: id, name: name), entry: entryName,
                                     surfaces: [AppSurface(zone: "island", entry: entryName, devices: ["mac"])])
    }

    /// A symbol for an app Claude made, from the words of its id and name (English or Ukrainian).
    static func icon(id: String, name: String) -> String {
        let text = "\(id) \(name)".lowercased()
        let kinds: [(symbol: String, words: [String])] = [
            ("timer", ["timer", "pomodoro", "countdown", "stopwatch", "таймер", "помодоро", "секундомір"]),
            ("note.text", ["note", "pad", "memo", "нотат", "записн"]),
            ("checklist", ["task", "todo", "habit", "задач", "звич", "справ"]),
            ("cloud.sun.fill", ["weather", "погод"]),
            ("calendar", ["calendar", "meeting", "календар", "зустріч"]),
            ("plus.forwardslash.minus", ["calc", "convert", "калькул", "конверт"]),
            ("chart.bar.fill", ["stat", "chart", "track", "статист", "трекер"]),
            ("music.note", ["music", "player", "radio", "музик", "радіо"]),
            ("gamecontroller.fill", ["game", "гра"]),
            ("drop.fill", ["water", "вод"]),
        ]
        return kinds.first { kind in kind.words.contains { text.contains($0) } }?.symbol ?? "sparkles"
    }

    private struct InvalidPage: LocalizedError {
        var errorDescription: String? { "Invalid Claude miniapp. Reinstall it from Claude." }
    }
}
