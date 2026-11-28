import Foundation
import Testing
@testable import Orc

/// A miniapp in a temporary folder, remembering what its pages were told and what flew.
@MainActor
private final class Fixture {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var changes: [[String: Any]] = []
    var flights: [(options: [String: Any], title: String)] = []
    let id = UUID()
    /// The apps flights were for, and how many changes the pages had heard of when each took off.
    var flownFor: [UUID?] = []
    var heardBeforeFlight: [Int] = []

    var app: ClaudeNotchBridge.App {
        .init(id: id, name: "Timer", folder: folder, changed: { self.changes.append($0) })
    }
    var bridge: ClaudeNotchBridge {
        .init(app: { $0 == "claude-timer" ? self.app : nil },
              fly: {
                  self.flights.append(($0, $1))
                  self.flownFor.append($2)
                  self.heardBeforeFlight.append(self.changes.count)
                  return true
              })
    }
    func call(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        try bridge.call(method, params: params, app: app)
    }
    /// The reply to a message from the extension, decoded.
    func reply(_ message: [String: Any]) -> [String: Any]? {
        guard let line = bridge.reply(to: message) else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
    func cleanUp() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
struct ClaudeNotchBridgeTests {
    @Test func anAppliedWriteTellsThePagesAndFliesOnlyWhenAsked() throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }

        var result = try fixture.call("artifactSyncWrite", ["state": ["running": true, "ts": 1]])
        #expect(result["applied"] as? Bool == true)
        #expect(result["played"] == nil)
        // A running timer does not fly by itself: nothing is guessed from state.
        _ = try fixture.call("artifactSyncWrite",
                             ["state": ["running": true, "endsAt": 9_999_999_999_999, "ts": 2]])
        #expect(fixture.flights.isEmpty)
        #expect(fixture.changes.count == 2)

        result = try fixture.call("artifactSyncWrite", ["state": ["running": false, "ts": 3], "flight": ["title": "Paused"]])
        #expect(result["played"] as? Bool == true)
        #expect(fixture.flights.count == 1)
        #expect(fixture.flights.first?.options["title"] as? String == "Paused")
        #expect(fixture.flights.first?.title == "Timer")
        // The card takes off before the pages hear of the change, so their answer can wait for it.
        #expect(fixture.flownFor == [fixture.id])
        #expect(fixture.heardBeforeFlight == [2])
        #expect(fixture.changes.count == 3)
    }

    @Test func aRetriedOrLateWriteNeitherFliesNorTellsThePages() throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let write: [String: Any] = ["state": ["n": 1, "ts": 10], "flight": ["title": "Go"]]
        _ = try fixture.call("artifactSyncWrite", write)

        let retried = try fixture.call("artifactSyncWrite", write)
        let late = try fixture.call("artifactSyncWrite", ["state": ["n": 0, "ts": 5], "flight": ["title": "Old"]])

        #expect(retried["applied"] as? Bool == false)
        #expect(late["applied"] as? Bool == false)
        #expect(fixture.flights.count == 1)
        #expect(fixture.changes.count == 1)
        #expect((try fixture.call("artifactSyncRead")["state"] as? [String: Any])?["n"] as? Int == 1)
    }

    @Test func aWriteWithoutAStateAndAnUnknownMethodAreRefused() {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        #expect(throws: (any Error).self) { try fixture.call("artifactSyncWrite", ["state": "running"]) }
        #expect(throws: (any Error).self) { try fixture.call("getCPUUsage") }
        #expect(!FileManager.default.fileExists(atPath: fixture.folder.path))
    }

    @Test func theExtensionNeedsNoMiniappToFly() {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let reply = fixture.reply(["op": "notch-flight", "params": ["title": "Saved"]])
        #expect(reply?["ok"] as? Bool == true)
        #expect((reply?["result"] as? [String: Any])?["played"] as? Bool == true)
        #expect(fixture.flights.first?.title == "Claude")
        #expect(fixture.changes.isEmpty)
    }

    @Test func theExtensionReachesOnlyInstalledMiniappsAndOnlyTheirState() {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let refused: [[String: Any]] = [
            ["op": "notch-app", "id": "claude-other", "method": "artifactSyncRead"],
            ["op": "notch-app", "id": "claude-timer", "method": "getCPUUsage"],
            ["op": "notch-app", "id": "claude-timer", "method": "artifactFlight"],
            ["op": "notch-app", "method": "artifactSyncRead"],
        ]
        for message in refused { #expect(fixture.reply(message)?["ok"] as? Bool == false) }
        let read = fixture.reply(["op": "notch-app", "id": "claude-timer", "method": "artifactSyncRead"])
        #expect((read?["result"] as? [String: Any])?["revision"] as? String == "empty")
        let broken = fixture.reply(["op": "notch-app", "id": "claude-timer", "method": "artifactSyncWrite"])
        #expect(broken?["ok"] as? Bool == false)
        #expect(fixture.flights.isEmpty)
    }

    @Test func otherIslandMessagesAreLeftAlone() {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        #expect(fixture.reply(["op": "update", "source": "my-script", "title": "Building"]) == nil)
        #expect(fixture.reply(["source": "my-script"]) == nil)
    }
}

/// The extension's own client (Node) against the app's socket server and bridge, in a temporary home folder.
@MainActor
struct ClaudeExtensionSocketTests {
    nonisolated static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    nonisolated static let node: String? = (ProcessInfo.processInfo.environment["PATH"] ?? "")
        .split(separator: ":").map { "\($0)/node" }
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    @Test(.enabled(if: node != nil, "Node.js is not on PATH"))
    func theExtensionSavesReadsAndFliesThroughTheSocket() async throws {
        // A short path: a Unix socket's path is limited to about 100 bytes.
        let home = URL(fileURLWithPath: "/tmp/na-\(UUID().uuidString.prefix(8))")
        let support = home.appendingPathComponent("Library/Application Support/NotchApps")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let server = IslandSocketServer(path: support.appendingPathComponent("island.sock").path) { message in
            let box = UncheckedMessage(value: message)
            return await MainActor.run { fixture.bridge.reply(to: box.value) ?? IslandIngress.reply(error: "unknown op") }
        }
        try server.start()

        let script = """
        const { notchBridge } = require(process.argv[1]);
        const notch = notchBridge(process.argv[2]), id = 'claude-timer';
        (async () => {
          const empty = await notch.read({ id });
          const saved = await notch.write({ id, state: { name: 'Фокус 🍅', ts: 1 }, flight: { title: 'Go' } });
          const read = await notch.read({ id });
          const flown = await notch.fly({ title: 'Only a flight' });
          const refused = await notch.read({ id: 'claude-other' }).catch(error => error.message);
          console.log(JSON.stringify({ empty, saved, read, flown, refused }));
        })();
        """
        let output = try await run(Self.node!, ["-e", script,
                                                Self.repository.appendingPathComponent("claude-desktop/server/notch.js").path,
                                                home.path])
        let result = try #require(try JSONSerialization.jsonObject(with: output) as? [String: Any])
        func part(_ key: String) -> [String: Any]? { result[key] as? [String: Any] }

        #expect(part("empty")?["revision"] as? String == "empty")
        #expect(part("saved")?["applied"] as? Bool == true)
        #expect(part("saved")?["played"] as? Bool == true)
        #expect((part("read")?["state"] as? [String: Any])?["name"] as? String == "Фокус 🍅")
        #expect(part("read")?["revision"] as? String == part("saved")?["revision"] as? String)
        #expect(part("flown")?["played"] as? Bool == true)
        #expect(result["refused"] as? String == "Unknown Claude miniapp or operation")
        #expect(fixture.flights.map { $0.options["title"] as? String } == ["Go", "Only a flight"])
        #expect(fixture.changes.count == 1)
        withExtendedLifetime(server) {}
    }

    private func run(_ executable: String, _ arguments: [String]) async throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        #expect(status == 0)
        return pipe.fileHandleForReading.readDataToEndOfFile()
    }
}

/// A decoded socket message handed to the main actor.
private struct UncheckedMessage: @unchecked Sendable { let value: [String: Any] }

struct SystemAudioStartTests {
    /// A stuck `coreaudiod` must not freeze the caller, and sound is set up only once audio answered.
    @Test func aProbeThatDoesNotAnswerBlocksNobody() async {
        let release = DispatchSemaphore(value: 0)
        let answered = Flag()
        let started = Date()
        SystemHUD.whenAnswered(by: { release.wait() }, then: { answered.set() })
        #expect(Date().timeIntervalSince(started) < 0.5)
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(!answered.value)

        release.signal()
        for _ in 0..<100 where !answered.value { try? await Task.sleep(nanoseconds: 20_000_000) }
        #expect(answered.value)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false
        var value: Bool { lock.lock(); defer { lock.unlock() }; return isSet }
        func set() { lock.lock(); defer { lock.unlock() }; isSet = true }
    }
}
