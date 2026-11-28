import Foundation
import Testing
@testable import Orc

/// The apps NotchApps ships (repo `Apps/`, copied into the bundle): each must load as an island-only app.
@Suite struct BundledAppsTests {
    private var appsFolder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Apps", isDirectory: true)
    }

    private func folders() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: appsFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    @Test func shipsTheApps() throws {
        #expect(Set(try folders().map(\.lastPathComponent)) == ["claude", "files", "media", "running-apps"])
    }

    @Test func everyAppIsAnIslandPageWithNoBackend() throws {
        for folder in try folders() {
            let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
            let manifest = try JSONDecoder().decode(RuntimeWebAppManifest.self, from: data)
            #expect(manifest.schemaVersion == 1)
            #expect(manifest.backend == nil, "\(manifest.id) must not need a backend")
            let island = try #require(manifest.entry(for: .island), "\(manifest.id) has no island page")
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(island).path))
            #expect(manifest.entry == island, "\(manifest.id): the island page is the whole app")
        }
    }

    @Test func nativeAppsHaveAFolderEach() throws {
        let names = Set(try folders().map(\.lastPathComponent))
        for app in NativeApp.allCases { #expect(names.contains(app.runtimeID)) }
        #expect(NativeApp.launcherOrder.first == "claude")
        #expect(Set(NativeApp.launcherOrder) == names)
    }

    @Test func pagesUseTheNotchBridgeOnly() throws {
        for folder in try folders() {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { ["js", "html"].contains($0.pathExtension) } ?? []
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                #expect(!text.contains("window.orc"), "\(file.lastPathComponent) still talks to window.orc")
            }
        }
    }
}

@Suite struct RivalNotchAppsTests {
    @Test func knownNotchAppsAreFoundByBundleOrName() {
        #expect(RivalNotchApps.isRival(bundleID: "com.henrikruscon.Alcove", name: nil))
        #expect(RivalNotchApps.isRival(bundleID: nil, name: "NotchNook"))
        #expect(RivalNotchApps.isRival(bundleID: "ai.orc.pm", name: "Orc"))
        #expect(!RivalNotchApps.isRival(bundleID: "com.apple.finder", name: "Finder"))
    }

    @Test func givesWayOnlyToAChosenAppThatRuns() {
        #expect(RivalNotchApps.yields(owner: "orc", running: ["Orc", "Finder"]))
        #expect(RivalNotchApps.yields(owner: "alcove", running: ["Alcove", "Orc"]))
        // Chosen but not running: the default owner (this app) draws, even with Orc running.
        #expect(!RivalNotchApps.yields(owner: "alcove", running: ["Orc"]))
        #expect(!RivalNotchApps.yields(owner: nil, running: ["Orc"]))
        #expect(!RivalNotchApps.yields(owner: "notchapps", running: ["Orc"]))
    }
}
