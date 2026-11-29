import Foundation
import Testing
@testable import Orc

/// The move from the previous identity, on a throwaway home folder.
@Suite struct IdentityMigrationTests {
    private let manager = FileManager.default

    private func makeHome() throws -> URL {
        let home = manager.temporaryDirectory.appendingPathComponent("chubi-migration-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func write(_ text: String, _ path: String, in home: URL) throws {
        let file = home.appendingPathComponent(path)
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String, in home: URL) -> String? {
        try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)
    }

    private func migration(_ home: URL) -> IdentityMigration {
        IdentityMigration(home: home, codexHome: home.appendingPathComponent(".codex"))
    }

    @Test func dataSettingsAndHooksMoveToChubi() throws {
        let home = try makeHome()
        defer { try? manager.removeItem(at: home) }
        let old = "Library/Application Support/NotchApps", new = "Library/Application Support/Chubi"
        let oldID = IdentityMigration.sourceID(seed: "notchapps.integration.spotify").uuidString
        let newID = IdentityMigration.sourceID(seed: "chubi.integration.spotify").uuidString
        try write(#"{"quiet":["\#(oldID)"],"file":"\#(home.path)/Library/Application Support/NotchApps/Files/a.txt","escaped":"\/Movies\/NotchApps\/a.mov","url":"file:///Users/x/Library/Application%20Support/NotchApps/Files","other":"Movies/NotchApps-old"}"#,
                  "\(old)/state.json", in: home)
        try write("<!-- notchapps-name VGltZXI= -->\n<p>timer</p>", "\(old)/ClaudeApps/claude-timer/index.html", in: home)
        try write("socket", "\(old)/island.sock", in: home)
        try write("log", "Library/Logs/NotchApps/orc.log", in: home)
        try write("picture", "Pictures/NotchApps/shot.png", in: home)
        try write("storage", "Library/WebKit/app.notchapps.mac/WebsiteData/LocalStorage/a", in: home)
        try write("{}", "Library/Application Support/Google/Chrome/NativeMessagingHosts/app.notchapps.media.json", in: home)
        let mine = #""$HOME/Library/Application Support/NotchApps/bin/orc-island" hook claude-code"#
        let orc = #""$HOME/Library/Application Support/OrcPM/bin/orc-island" hook claude-code"#
        let settings = try JSONSerialization.data(withJSONObject: ["hooks": ["Stop": [["hooks": [["command": mine], ["command": orc]]]]]])
        try write(String(decoding: settings, as: UTF8.self), ".claude/settings.json", in: home)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appendingPathComponent(".claude/settings.json").path)

        let report = migration(home).run()

        #expect(report.problems.isEmpty)
        let state = try #require(read("\(new)/state.json", in: home))
        #expect(state.contains(newID) && !state.contains(oldID))
        #expect(state.contains("Application Support/Chubi/Files/a.txt"))
        #expect(state.contains(#"\/Movies\/Chubi\/a.mov"#))
        #expect(state.contains("Application%20Support/Chubi/Files"))
        #expect(state.contains("Movies/NotchApps-old"), "a folder that only starts with the old name is not ours")
        #expect(read("\(new)/ClaudeApps/claude-timer/index.html", in: home) == "<!-- chubi-name VGltZXI= -->\n<p>timer</p>")
        #expect(read("\(new)/island.sock", in: home) == nil)
        #expect(read("Library/Logs/Chubi/orc.log", in: home) == "log")
        #expect(read("Pictures/Chubi/shot.png", in: home) == "picture")
        #expect(read("Library/WebKit/app.chubi.mac/WebsiteData/LocalStorage/a", in: home) == "storage")
        #expect(read("Library/Application Support/Google/Chrome/NativeMessagingHosts/app.notchapps.media.json", in: home) == nil)
        let updated = home.appendingPathComponent(".claude/settings.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: updated)) as? [String: Any])
        let groups = (root["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]
        let commands = (groups?.first?["hooks"] as? [[String: Any]])?.compactMap { $0["command"] as? String }
        #expect(commands == [mine.replacingOccurrences(of: "NotchApps", with: "Chubi"), orc])
        #expect(try manager.attributesOfItem(atPath: updated.path)[.posixPermissions] as? Int == 0o600)
        #expect(read(".claude/settings.json.pre-chubi", in: home)?.contains("NotchApps") == true)
        #expect(!manager.fileExists(atPath: home.appendingPathComponent(old).path))

        let again = migration(home).run()
        #expect(again.done.isEmpty && again.problems.isEmpty)
    }

    @Test func realDataReplacesAFolderMadeBeforeTheMove() throws {
        let home = try makeHome()
        defer { try? manager.removeItem(at: home) }
        try write("real", "Library/Application Support/NotchApps/state.json", in: home)
        try write("stray", "Library/Application Support/Chubi/state.json", in: home)

        let report = migration(home).run()

        #expect(report.problems.isEmpty)
        #expect(read("Library/Application Support/Chubi/state.json", in: home) == "real")
        let support = home.appendingPathComponent("Library/Application Support")
        let aside = try #require(try manager.contentsOfDirectory(atPath: support.path).first { $0.hasPrefix("Chubi.set-aside-") })
        #expect(read("Library/Application Support/\(aside)/state.json", in: home) == "stray")
    }

    @Test func leftoversMergeWithoutOverwriting() throws {
        let home = try makeHome()
        defer { try? manager.removeItem(at: home) }
        try write("old", "Library/Application Support/NotchApps/Files/same.txt", in: home)
        try write("only old", "Library/Application Support/NotchApps/Files/kept.txt", in: home)
        try write("new", "Library/Application Support/Chubi/Files/same.txt", in: home)

        let report = migration(home).run()

        #expect(report.problems.isEmpty)
        #expect(read("Library/Application Support/Chubi/Files/same.txt", in: home) == "new")
        #expect(read("Library/Application Support/Chubi/Files/kept.txt", in: home) == "only old")
        #expect(read("Library/Application Support/NotchApps/Files/same.txt", in: home) == "old")
    }

    @Test func aMacWithoutTheOldAppIsLeftAlone() throws {
        let home = try makeHome()
        defer { try? manager.removeItem(at: home) }
        let report = migration(home).run()
        #expect(report.done.isEmpty && report.problems.isEmpty)
        #expect(try manager.contentsOfDirectory(atPath: home.path).isEmpty)
    }

    @Test func oldSettingsAreCopiedWithoutTheScreenRecordingMark() throws {
        let suite = "chubi-migration-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("window", forKey: "recorderTarget")
        IdentityMigration.adopt(["recorderTarget": "screen", "mirrorFlipped": true, "screenCaptureRequestGeneration": 2], into: defaults)
        #expect(defaults.string(forKey: "recorderTarget") == "window")
        #expect(defaults.bool(forKey: "mirrorFlipped"))
        #expect(defaults.object(forKey: "screenCaptureRequestGeneration") == nil)
    }

    @MainActor @Test func islandSourcesAreTheOnesTheRegistryUses() {
        for integration in IntegrationRegistry.shared.all {
            #expect(IdentityMigration.integrationIDs.contains(integration.id), "\(integration.id) keeps its saved island source")
            #expect(IdentityMigration.sourceID(seed: IdentityMigration.newSourceSeed + integration.id) == integration.sourceID)
        }
    }
}
