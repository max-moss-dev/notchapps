import Foundation
import Testing
@testable import Orc

struct ClaudeCodeHooksTests {
    private func tempSettings(_ json: String?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orc-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("settings.json")
        if let json { try json.write(to: url, atomically: true, encoding: .utf8) }
        return url
    }

    private func read(_ url: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    }

    @Test func connectKeepsOtherSettingsAndHooksAndNeverDoubles() throws {
        let url = try tempSettings(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#)
        try ClaudeCodeHooks.setConnected(true, settingsURL: url)
        try ClaudeCodeHooks.setConnected(true, settingsURL: url)
        let root = try read(url)
        #expect(root["model"] as? String == "opus")
        let hooks = try #require(root["hooks"] as? [String: Any])
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        let commands = stop.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
        #expect(commands.contains("say done"))
        #expect(commands.filter { $0.contains("orc-island") }.count == 1)
        #expect(stop.allSatisfy { $0["matcher"] == nil })
        let pre = try #require(hooks["PreToolUse"] as? [[String: Any]])
        #expect(pre.first?["matcher"] as? String == "*")
        #expect(ClaudeCodeHooks.isConnected(settingsURL: url))
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("notchapps-backup").path))
    }

    @Test func disconnectRemovesOnlyOrcHooks() throws {
        let url = try tempSettings(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#)
        try ClaudeCodeHooks.setConnected(true, settingsURL: url)
        try ClaudeCodeHooks.setConnected(false, settingsURL: url)
        let hooks = try #require(try read(url)["hooks"] as? [String: Any])
        #expect(hooks.keys.sorted() == ["Stop"])
        #expect(!ClaudeCodeHooks.isConnected(settingsURL: url))
    }

    @Test func brokenSettingsAreLeftAlone() throws {
        let url = try tempSettings("{ not json")
        #expect(throws: (any Error).self) { try ClaudeCodeHooks.setConnected(true, settingsURL: url) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "{ not json")
    }

    @Test @MainActor func describesToolsAndDecisions() throws {
        #expect(ClaudeCodeHooks.describe(tool: "Bash", input: ["command": "npm test\nmore"]) == "Bash: npm test")
        #expect(ClaudeCodeHooks.describe(tool: "Edit", input: ["file_path": "/a/b/AppStore.swift"]) == "Edit: AppStore.swift")
        #expect(ClaudeCodeHooks.describe(tool: "Task", input: nil) == "Task")
        let data = Data(ClaudeCodeHooks.decision(["behavior": "allow"]).utf8)
        let output = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let specific = try #require(output["hookSpecificOutput"] as? [String: Any])
        #expect(specific["hookEventName"] as? String == "PermissionRequest")
        #expect((specific["decision"] as? [String: Any])?["behavior"] as? String == "allow")
    }

    /// Orc and other notch apps hook the same events: connecting and disconnecting this app must leave theirs.
    @Test func anotherNotchAppsHooksStayThroughConnectAndDisconnect() throws {
        let orc = "\"$HOME/Library/Application Support/OrcPM/bin/orc-island\" hook claude-code"
        let data = try JSONSerialization.data(withJSONObject: ["hooks": ["PostToolUse": [["matcher": "*", "hooks": [["type": "command", "command": orc]]]]]])
        let url = try tempSettings(String(decoding: data, as: UTF8.self))
        #expect(!ClaudeCodeHooks.isConnected(settingsURL: url), "Orc's hook is not this app's")
        func commands() throws -> [String] {
            let hooks = try read(url)["hooks"] as? [String: Any] ?? [:]
            let post = hooks["PostToolUse"] as? [[String: Any]] ?? []
            return post.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
        }
        try ClaudeCodeHooks.setConnected(true, settingsURL: url)
        #expect(try commands() == [orc, ClaudeCodeHooks.command])
        try ClaudeCodeHooks.setConnected(false, settingsURL: url)
        #expect(try commands() == [orc])
    }

    /// Session rows follow the agent process: the hook's parent, found past the shell the hook runs in.
    @Test func agentProcessIsFoundPastTheShellAndEndsWithIt() throws {
        let me = ProcessInfo.processInfo.processIdentifier
        #expect(ClaudeCodeHooks.agentProcess(fromHookParent: me) == me)
        #expect(ClaudeCodeHooks.isAlive(me))

        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Two commands, so sh stays as the parent of sleep instead of exec'ing it.
        shell.arguments = ["-c", "/bin/sleep 5; true"]
        try shell.run()
        defer { if shell.isRunning { shell.terminate() } }
        Thread.sleep(forTimeInterval: 0.3)
        #expect(["sh", "bash"].contains(ClaudeCodeHooks.processInfo(shell.processIdentifier)?.name ?? ""), "/bin/sh is bash on macOS")
        #expect(ClaudeCodeHooks.agentProcess(fromHookParent: shell.processIdentifier) == me)

        shell.terminate()
        shell.waitUntilExit()
        #expect(!ClaudeCodeHooks.isAlive(shell.processIdentifier))
        #expect(ClaudeCodeHooks.agentProcess(fromHookParent: shell.processIdentifier) == nil)
    }

    @Test func artifactEntryFromAPublish() throws {
        let payload: [String: Any] = [
            "tool_name": "Artifact", "cwd": "/Users/x/Projects/site",
            "tool_input": ["file_path": "/tmp/pricing-table.html", "title": "Pricing table"],
            "tool_response": "Published. https://claude.ai/artifact/ab12-CD_3 (private). Watching: yes",
        ]
        let entry = try #require(ArtifactLog.entry(from: payload, now: Date(timeIntervalSince1970: 100)))
        #expect(entry == ArtifactEntry(url: "https://claude.ai/artifact/ab12-CD_3", title: "Pricing table", project: "site", at: 100_000))
    }

    @Test func artifactEntryReadsJSONResultsAndFallsBackToTheFileName() throws {
        let payload: [String: Any] = [
            "tool_name": "Artifact", "tool_input": ["file_path": "/tmp/report.html"],
            "tool_response": ["url": "https://claude.ai/code/artifact/0f0f-aa"],
        ]
        let entry = try #require(ArtifactLog.entry(from: payload))
        #expect(entry.url == "https://claude.ai/code/artifact/0f0f-aa")
        #expect(entry.title == "report")
    }

    @Test func artifactEntryIgnoresEverythingElse() {
        let link = "https://claude.ai/artifact/abc"
        #expect(ArtifactLog.entry(from: ["tool_name": "Bash", "tool_response": link]) == nil)
        #expect(ArtifactLog.entry(from: ["tool_name": "Artifact", "tool_input": ["action": "list"], "tool_response": link]) == nil)
        #expect(ArtifactLog.entry(from: ["tool_name": "Artifact", "tool_input": ["asset": true], "tool_response": link]) == nil)
        #expect(ArtifactLog.entry(from: ["tool_name": "Artifact", "tool_input": ["file_path": "/a.html"], "tool_response": "Refused"]) == nil)
        #expect(ArtifactLog.entry(from: ["tool_name": "Artifact", "tool_input": ["url": "https://evil.example/artifact/abc"], "tool_response": "ok"]) == nil)
    }

    @Test func artifactListKeepsNewestFirstWithoutDoubles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orc-artifacts-\(UUID().uuidString)")
        ArtifactLog.record(ArtifactEntry(url: "https://claude.ai/artifact/a", title: "A", project: "p", at: 1), in: folder)
        ArtifactLog.record(ArtifactEntry(url: "https://claude.ai/artifact/b", title: "B", project: "p", at: 2), in: folder)
        // An update without a title keeps the old one and moves to the front.
        ArtifactLog.record(ArtifactEntry(url: "https://claude.ai/artifact/a", title: "", project: "", at: 3), in: folder)
        let data = try Data(contentsOf: folder.appendingPathComponent(ArtifactLog.fileName))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let list = try #require(root["artifacts"] as? [[String: Any]])
        #expect(list.map { $0["title"] as? String } == ["A", "B"])
        #expect(list.first?["project"] as? String == "p")
        #expect(list.first?["at"] as? Double == 3)
    }

    @Test func artifactListIsCapped() {
        var list: [ArtifactEntry] = []
        for i in 0..<(ArtifactLog.limit + 5) {
            list = ArtifactLog.merged(ArtifactEntry(url: "https://claude.ai/artifact/\(i)", title: "t", project: "", at: Double(i)), into: list)
        }
        #expect(list.count == ArtifactLog.limit)
        #expect(list.first?.at == Double(ArtifactLog.limit + 4))
    }
}
