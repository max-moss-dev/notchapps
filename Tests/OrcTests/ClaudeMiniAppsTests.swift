import Foundation
import Testing
@testable import Orc

struct ClaudeMiniAppsTests {
    @Test func installedPageIsAnIslandAppWithItsOwnIDAndNoNativePermissions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("claude-fixture")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let title = "Назва 🍎"
        let encoded = Data(title.utf8).base64EncodedString()
        let page = "<!-- notchapps-name \(encoded) -->\n<!doctype html><html></html>"
        let file = folder.appendingPathComponent("island.html")
        try page.write(to: file, atomically: true, encoding: .utf8)

        let manifest = try ClaudeMiniApps.manifest(in: folder)
        #expect(manifest.id == "claude-fixture")
        #expect(manifest.name == title)
        #expect(manifest.entry(for: .island) == "island.html")
        #expect(manifest.permissions.isEmpty)
        #expect(manifest.backend == nil)

        try "<!doctype html><html></html>".write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try ClaudeMiniApps.manifest(in: folder) }
    }
}
