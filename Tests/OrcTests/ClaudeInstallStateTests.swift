import Foundation
import Testing
@testable import Orc

@Suite struct ClaudeInstallStateTests {
    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func theExtensionIsFoundByItsIdOrItsFolder() {
        let none = json(#"{"extensions": {"ant.dir.gh.k6l3.osascript": {"id": "ant.dir.gh.k6l3.osascript"}}}"#)
        #expect(!ClaudeInstallState.extensionAdded(installations: none, folders: ["ant.dir.gh.k6l3.osascript"]))
        #expect(!ClaudeInstallState.extensionAdded(installations: nil))
        #expect(!ClaudeInstallState.extensionAdded(installations: json("not json")))
        let added = json(#"{"extensions": {"local.mcpb.chubi.chubi": {}}}"#)
        #expect(ClaudeInstallState.extensionAdded(installations: added))
        #expect(ClaudeInstallState.extensionAdded(installations: nil, folders: ["local.mcpb.chubi.chubi"]))
        // The old name does not count: Chubi replaced it.
        let old = json(#"{"extensions": {"local.mcpb.notchapps.notchapps": {}}}"#)
        #expect(!ClaudeInstallState.extensionAdded(installations: old))
    }

    @Test func readingAHomeFindsTheExtensionAndAnEmptyHomeFindsNone() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("claude-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        #expect(ClaudeInstallState.read(home: home) == ClaudeInstallState())

        let support = home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try json(#"{"extensions": {"local.mcpb.chubi.chubi": {}}}"#)
            .write(to: support.appendingPathComponent("extensions-installations.json"))
        #expect(ClaudeInstallState.read(home: home) == ClaudeInstallState(extensionAdded: true))
    }
}
