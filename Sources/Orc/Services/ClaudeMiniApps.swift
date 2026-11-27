import Foundation

/// User-authored island pages installed by the Claude Code plugin.
enum ClaudeMiniApps {
    static let directoryName = "ClaudeApps"
    static let entryName = "island.html"
    static let maximumBytes = 2_000_000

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
        return RuntimeWebAppManifest(id: id, name: name, details: "Created with Claude Code",
                                     icon: "app.dashed", entry: entryName,
                                     surfaces: [AppSurface(zone: "island", entry: entryName, devices: ["mac"])])
    }

    private struct InvalidPage: LocalizedError {
        var errorDescription: String? { "Invalid Claude miniapp. Install the page with the NotchApps plugin." }
    }
}
