import Foundation
import Testing
@testable import Orc

@Suite struct MiniAppStructureTests {
    @Test func folderTokenChangesOnEditAndDelete() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sub = folder.appendingPathComponent("js", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "a".write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "x".write(to: sub.appendingPathComponent("a.js"), atomically: true, encoding: .utf8)
        let first = AppStore.folderVersionToken(at: folder)
        #expect(first == AppStore.folderVersionToken(at: folder))
        try "xy".write(to: sub.appendingPathComponent("a.js"), atomically: true, encoding: .utf8)
        let second = AppStore.folderVersionToken(at: folder)
        #expect(first != second)
        try FileManager.default.removeItem(at: sub.appendingPathComponent("a.js"))
        #expect(second != AppStore.folderVersionToken(at: folder))
    }
}

@Suite struct ChatToolCallTests {
}

@Suite struct WebSurfaceTests {
    @Test func onlyBareHostsAreValid() {
        #expect(WebSurfaceService.isValidHost("music.youtube.com"))
        #expect(WebSurfaceService.isValidHost("accounts.google.com"))
        #expect(!WebSurfaceService.isValidHost("https://music.youtube.com"))
        #expect(!WebSurfaceService.isValidHost("music.youtube.com/watch"))
        #expect(!WebSurfaceService.isValidHost("localhost"))
        #expect(!WebSurfaceService.isValidHost("evil.com:8080"))
    }

    @Test func manifestKeepsWebHostsAndPermission() throws {
        let manifest = RuntimeWebAppManifest(id: "m", name: "M", permissions: [.webSurface], webHosts: ["music.youtube.com"])
        let decoded = try JSONDecoder().decode(RuntimeWebAppManifest.self, from: JSONEncoder().encode(manifest))
        #expect(decoded.webHosts == ["music.youtube.com"])
        #expect(decoded.permissions == [.webSurface])
    }
}
