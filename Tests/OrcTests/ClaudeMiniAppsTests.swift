import Foundation
import Testing
@testable import Orc

struct ClaudeMiniAppsTests {
    @Test func artifactStateInteroperatesWithDesktopExtensionJSON() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try ClaudeMiniApps.readSync(in: folder)["state"] is NSNull)

        let file = folder.appendingPathComponent("artifact-sync.json")
        let state: [String: Any] = ["phase": "focus", "running": true, "endsAt": 1_800_000_000_000]
        _ = try ClaudeMiniApps.writeSync(state, in: folder)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        #expect(written?["endsAt"] as? Int == 1_800_000_000_000)
        try Data(#"{"phase":"focus","running":false,"remaining":4500}"#.utf8).write(to: file, options: .atomic)
        let paused = try ClaudeMiniApps.readSync(in: folder)["state"] as? [String: Any]
        #expect(paused?["running"] as? Bool == false)
        #expect(paused?["remaining"] as? Int == 4500)
    }

    @Test func newestTimestampWinsAndARepeatedWriteIsNotApplied() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let started: [String: Any] = ["running": true, "ts": 2_000]
        #expect(try ClaudeMiniApps.writeSync(started, in: folder)["applied"] as? Bool == true)
        // A retry of the same write changes nothing, so it cannot fly twice.
        #expect(try ClaudeMiniApps.writeSync(started, in: folder)["applied"] as? Bool == false)
        let late = try ClaudeMiniApps.writeSync(["running": false, "ts": 1_000], in: folder)
        #expect(late["applied"] as? Bool == false)
        #expect((late["state"] as? [String: Any])?["running"] as? Bool == true)
        #expect(try ClaudeMiniApps.writeSync(["running": false, "ts": 3_000], in: folder)["applied"] as? Bool == true)
        #expect(throws: (any Error).self) { try ClaudeMiniApps.writeSync(["ts": Double.nan], in: folder) }
    }

    @Test @MainActor func flightNeedsNoAppAndStartsOutsideTheNotch() {
        #expect(ClaudeArtifactFlight.content(options: [:], fallbackTitle: "Claude")?.title == "Claude")
        let content = ClaudeArtifactFlight.content(options: ["title": "Saved", "subtitle": NSNull(), "actions": []], fallbackTitle: "Claude")
        #expect(content?.title == "Saved")
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let notch = CGRect(x: 620, y: 868, width: 200, height: 32)
        let size = CGSize(width: 300, height: 64)
        let middle = ClaudeArtifactFlight.origin(pointer: CGPoint(x: 400, y: 300), screen: screen, notch: notch, size: size)
        #expect(middle == CGRect(x: 250, y: 268, width: 300, height: 64))
        let corner = ClaudeArtifactFlight.origin(pointer: CGPoint(x: 1439, y: 1), screen: screen, notch: notch, size: size)
        #expect(screen.contains(corner))
        let inside = ClaudeArtifactFlight.origin(pointer: CGPoint(x: 720, y: 890), screen: screen, notch: notch, size: size)
        #expect(inside.maxY < notch.minY)
    }

    @Test func aTooLargeOrCorruptStateIsRefusedAndTheSavedOneStays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try ClaudeMiniApps.writeSync(["n": 1, "ts": 1], in: folder)
        #expect(throws: (any Error).self) {
            try ClaudeMiniApps.writeSync(["big": String(repeating: "x", count: 16_384), "ts": 2], in: folder)
        }
        #expect((try ClaudeMiniApps.readSync(in: folder)["state"] as? [String: Any])?["n"] as? Int == 1)

        try Data("{".utf8).write(to: folder.appendingPathComponent("artifact-sync.json"))
        #expect(throws: (any Error).self) { try ClaudeMiniApps.readSync(in: folder) }
    }

    @Test func theRevisionFollowsTheStateAndGuardsAConditionalWrite() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try ClaudeMiniApps.writeSync(["a": 1, "b": "two", "ts": 1_795_815_757_873], in: folder)
        let revision = try #require(first["revision"] as? String)
        // A long read compares revisions: reading what was written must give the same one.
        #expect(try ClaudeMiniApps.readSync(in: folder)["revision"] as? String == revision)

        let wrong = try ClaudeMiniApps.writeSync(["a": 2], in: folder, expectedRevision: "empty")
        #expect(wrong["conflict"] as? Bool == true)
        let right = try ClaudeMiniApps.writeSync(["a": 2], in: folder, expectedRevision: revision)
        #expect(right["applied"] as? Bool == true)
        #expect(right["revision"] as? String != revision)
    }

    @Test @MainActor func aFlightStartsOnItsOwnScreenAndNeverInTheNotch() {
        // A second screen left of and below the main one.
        let screen = CGRect(x: -1920, y: -180, width: 1920, height: 1080)
        let notch = CGRect(x: -1060, y: 868, width: 200, height: 32)
        let size = CGSize(width: 300, height: 64)
        for pointer in [CGPoint(x: -1920, y: -180), CGPoint(x: -1, y: 899), CGPoint(x: -960, y: 890),
                        CGPoint(x: -960, y: 850), CGPoint(x: -1100, y: 880)] {
            let start = ClaudeArtifactFlight.origin(pointer: pointer, screen: screen, notch: notch, size: size)
            #expect(screen.contains(start), "\(pointer)")
            #expect(!start.intersects(notch), "\(pointer)")
        }
    }

    @Test @MainActor func nothingFliesWhileTheIslandIsOff() {
        #expect(!ClaudeArtifactFlight.play(options: ["title": "Saved"], fallbackTitle: "Claude"))
    }

    @Test @MainActor func aLandedCountdownStaysUntilItRunsOut() {
        let now = Date(timeIntervalSince1970: 10_000)
        var content = IslandContent(title: "Focus")
        #expect(ClaudeArtifactFlight.noticeDuration(content, now: now) == ClaudeArtifactFlight.noticeSeconds)
        content.endsAt = now.addingTimeInterval(600)
        #expect(ClaudeArtifactFlight.noticeDuration(content, now: now) == 600 + ClaudeArtifactFlight.noticeSeconds)
    }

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
