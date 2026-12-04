import AppKit
import Foundation
import Testing
@testable import Orc

/// A small red picture written to `url`.
func tryOnPNG(to url: URL) throws {
    let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in NSColor.red.setFill(); rect.fill(); return true }
    let tiff = try #require(image.tiffRepresentation)
    let rep = try #require(NSBitmapImageRep(data: tiff))
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try png.write(to: url)
}

@MainActor
@Suite struct CodexServiceTests {
    @Test func statusFollowsWhatIsOnTheMac() {
        #expect(CodexService.resolve(path: nil, version: nil, signedIn: true) == .missing)
        #expect(CodexService.resolve(path: "/bin/codex", version: "0.1", signedIn: false) == .needsLogin(path: "/bin/codex"))
        #expect(CodexService.resolve(path: "/bin/codex", version: "0.1", signedIn: true) == .ready(path: "/bin/codex", version: "0.1"))
    }

    @Test func theVersionIsTheLastWord() {
        #expect(CodexService.parseVersion("codex-cli 0.144.5\n") == "0.144.5")
        #expect(CodexService.parseVersion("") == nil)
    }

    @Test func findsThePictureCodexMade() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-find-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let started = Date().addingTimeInterval(-5)
        try Data([1]).write(to: folder.appendingPathComponent("character.png"))
        #expect(CodexImageRunner.findResult(in: folder, since: started, codexHome: folder) == nil)
        try Data([1]).write(to: folder.appendingPathComponent("other.png"))
        #expect(CodexImageRunner.findResult(in: folder, since: started, codexHome: folder)?.lastPathComponent == "other.png")
        try Data([1]).write(to: folder.appendingPathComponent("result.png"))
        #expect(CodexImageRunner.findResult(in: folder, since: started, codexHome: folder)?.lastPathComponent == "result.png")
    }

    @Test func theErrorIsASentence() throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: log) }
        let line = #"{"type":"error","message":"{\"type\":\"error\",\"status\":400,\"error\":{\"message\":\"Model not supported\"}}"}"#
        try line.write(to: log, atomically: true, encoding: .utf8)
        #expect(CodexImageRunner.failureMessage(from: log) == "Model not supported")
    }
}

@MainActor
@Suite struct TryOnStoreTests {
    private func picture(_ folder: URL, _ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try tryOnPNG(to: url)
        return url
    }

    @Test func aProductGoesOnACharacterAndTheResultIsKept() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = try picture(folder.appendingPathComponent("made"), "result.png")
        let store = TryOnStore(root: folder.appendingPathComponent("store"), codexPath: { "/bin/codex" }, generator: { _ in made })
        var told: [String] = []
        store.report = { if case .finished(_, let title, _, _, _, _) = $0 { told.append(title) } }

        let mia = try store.addCharacter(photo: try picture(folder, "mia.png"))
        #expect(mia.name == "mia" && store.characters.count == 1)
        let job = try store.submit(product: try picture(folder, "hat.png"), for: mia.id)
        #expect(store.results(for: mia.id).first?.state == .running)
        for _ in 0..<100 where store.results.first?.state == .running { try await Task.sleep(nanoseconds: 50_000_000) }
        let done = try #require(store.results.first { $0.id == job.id })
        #expect(done.state == .done && told == ["Try-on is ready"])
        let name = try #require(done.picture)
        #expect(FileManager.default.fileExists(atPath: store.url(name).path))

        // It survives a restart, and deleting the character takes its results along.
        let again = TryOnStore(root: store.root, codexPath: { "/bin/codex" })
        #expect(again.characters.count == 1 && again.results.count == 1)
        again.removeCharacter(mia.id)
        #expect(again.characters.isEmpty && again.results.isEmpty)
    }

    @Test func moreJobsThanCodexRunsAtOnceWaitTheirTurn() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-queue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = folder.appendingPathComponent("made.png")
        try tryOnPNG(to: made)
        let store = TryOnStore(root: folder.appendingPathComponent("store"), codexPath: { "/bin/codex" },
                               generator: { _ in try await Task.sleep(nanoseconds: 300_000_000); return made })
        store.report = { _ in }
        let png = folder.appendingPathComponent("p.png")
        try tryOnPNG(to: png)
        let mia = try store.addCharacter(photo: png, name: "Mia")
        let ids = try (0..<4).map { _ in try store.submit(product: png, for: mia.id).id }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(store.waiting.count == 4 - TryOnStore.maxParallel)
        for _ in 0..<60 where store.results.contains(where: { $0.state == .running }) { try await Task.sleep(nanoseconds: 100_000_000) }
        #expect(ids.allSatisfy { id in store.results.first { $0.id == id }?.state == .done })
        #expect(store.waiting.isEmpty)
    }

    @Test func aFailedJobSaysWhy() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-fail-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TryOnStore(root: folder.appendingPathComponent("store"), codexPath: { "/bin/codex" },
                               generator: { _ in throw TryOnError.failed("Out of credits") })
        store.report = { _ in }
        let who = try store.addCharacter(photo: try picture(folder, "a.png"), name: "Ann")
        try store.submit(product: try picture(folder, "b.png"), for: who.id)
        for _ in 0..<100 where store.results.first?.state == .running { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(store.results.first?.state == .failed && store.results.first?.error == "Out of credits")
    }

    @Test func withoutCodexNothingStarts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-none-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TryOnStore(root: folder.appendingPathComponent("store"), codexPath: { nil })
        let who = try store.addCharacter(photo: try picture(folder, "a.png"))
        #expect(throws: TryOnError.noCodex) { try store.submit(product: try picture(folder, "b.png"), for: who.id) }
    }
}

@MainActor
@Suite struct DropTargetTests {
    @Test func tryOnTilesAppearForPicturesWithCodexReady() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-tiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TryOnStore(root: folder, codexPath: { "/bin/codex" })
        let png = folder.appendingPathComponent("p.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try tryOnPNG(to: png)
        _ = try store.addCharacter(photo: png, name: "Mia")
        _ = try store.addCharacter(photo: png, name: "Dan")

        var ready = true
        let provider = TryOnDropProvider(store: store, codexReady: { ready })
        let shirt = IslandDropItem.media(name: "shirt.png", mime: "image/png", kind: "image", bytes: nil)
        #expect(provider.dropTargets(for: [shirt]).map(\.title) == ["Mia", "Dan"])
        #expect(provider.dropTargets(for: [shirt, shirt]).map(\.title) == ["Mia", "Dan"])
        #expect(provider.dropTargets(for: [shirt, .file(URL(fileURLWithPath: "/tmp/notes.pdf"))]).isEmpty)
        #expect(provider.dropTargets(for: Array(repeating: shirt, count: TryOnImport.maxProducts + 1)).isEmpty)
        #expect(provider.dropTargets(for: [.file(URL(fileURLWithPath: "/tmp/notes.pdf"))]).isEmpty)
        ready = false
        #expect(provider.dropTargets(for: [shirt]).isEmpty)
    }

    @Test func theShelfIsAlwaysFirstAndTilesAreCounted() {
        let item = IslandDropItem.link(URL(string: "https://example.com")!, title: nil)
        #expect(ShelfDropProvider().dropTargets(for: [item]).map(\.id) == ["shelf"])
        let pad = CGRect(x: 0, y: 0, width: 300, height: 80)
        #expect(IslandDropZone.tileIndex(pointerX: 10, pad: pad, count: 3) == 0)
        #expect(IslandDropZone.tileIndex(pointerX: 150, pad: pad, count: 3) == 1)
        #expect(IslandDropZone.tileIndex(pointerX: 999, pad: pad, count: 3) == 2)
        #expect(IslandDropZone.fullWidth(notch: CGSize(width: 200, height: 32), tiles: 5) > IslandDropZone.fullWidth(notch: CGSize(width: 200, height: 32)))
    }
}

@MainActor
@Suite struct TryOnGenerateTests {
    @Test func aCharacterCanBeMadeFromWords() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-gen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = folder.appendingPathComponent("made.png")
        try tryOnPNG(to: made)
        let prompts = PromptLog()
        let store = TryOnStore(root: folder.appendingPathComponent("store"), codexPath: { "/bin/codex" },
                               generator: { job in prompts.add(job.prompt, images: job.images.count); return made })
        store.report = { _ in }
        try store.generateCharacter("a tall woman with red hair", name: "Ruby")
        for _ in 0..<100 where store.characters.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(store.characters.map(\.name) == ["Ruby"] && store.generations.isEmpty)
        #expect(prompts.entries.first?.0.contains("a tall woman with red hair") == true && prompts.entries.first?.1 == 0)

        // A product made from words is put on the character straight away: two runs, the second with both pictures.
        try store.generateProduct("a red hoodie", for: store.characters[0].id)
        for _ in 0..<100 where store.results.first?.state != .done { try await Task.sleep(nanoseconds: 50_000_000) }
        let result = try #require(store.results.first)
        #expect(result.state == .done && result.product != nil && result.picture != nil)
        #expect(prompts.entries.map(\.1) == [0, 0, 2])
    }

    @Test func aFailedCharacterStaysUntilDismissed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-genfail-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TryOnStore(root: folder, codexPath: { "/bin/codex" }, generator: { _ in throw TryOnError.noImage })
        store.report = { _ in }
        let item = try store.generateCharacter("x")
        for _ in 0..<100 where store.generations.first?.error == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(store.generations.first?.error == TryOnError.noImage.errorDescription)
        store.dismiss(item)
        #expect(store.generations.isEmpty)
    }
}

final class PromptLog: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var entries: [(String, Int)] = []
    func add(_ prompt: String, images: Int) { lock.lock(); entries.append((prompt, images)); lock.unlock() }
}

@MainActor
@Suite struct ArtifactsStoreTests {
    @Test func linksAreRecognisedWhateverTheyCarry() {
        #expect(ArtifactsStore.artifactID(from: " https://claude.ai/artifact/JtsRwFfK5Vqr1apq7KeLwx ") == "JtsRwFfK5Vqr1apq7KeLwx")
        #expect(ArtifactsStore.artifactID(from: "https://claude.ai/code/artifact/a1838028-750f-4bc1-a87c-fa9fb66f2cbd?x=1") == "a1838028-750f-4bc1-a87c-fa9fb66f2cbd")
        #expect(ArtifactsStore.artifactID(from: "https://example.com/artifact/JtsRwFfK5Vqr1apq7KeLwx") == nil)
        #expect(ArtifactsStore.artifactID(from: "http://claude.ai/artifact/JtsRwFfK5Vqr1apq7KeLwx") == nil)
        #expect(ArtifactsStore.artifactID(from: "https://claude.ai/chat/123") == nil)
    }

    @Test func linksAreKeptOnceAndSurviveARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("artifacts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NativeAppFile<[SavedArtifact]>("artifacts.json", folder: folder)
        let store = ArtifactsStore(file: file, home: folder)
        #expect(store.add(link: "https://claude.ai/artifact/JtsRwFfK5Vqr1apq7KeLwx", title: "Cave"))
        #expect(store.add(link: "https://claude.ai/artifact/JtsRwFfK5Vqr1apq7KeLwx", title: "Cave world"))
        #expect(!store.add(link: "nonsense", title: nil))
        #expect(store.saved.map(\.title) == ["Cave world"])
        #expect(ArtifactsStore(file: file, home: folder).saved.count == 1)
        store.remove("JtsRwFfK5Vqr1apq7KeLwx")
        #expect(ArtifactsStore(file: file, home: folder).saved.isEmpty)
    }

    @Test func installedAppsAreThoseWhoseBundleIsStillThere() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("artifacts-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support/Claude")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Applications/Claude Apps/xpomodoro.app"), withIntermediateDirectories: true)
        let json = #"{"apps":[{"installId":"a","bundle":"xpomodoro.app"},{"installId":"b","bundle":"gone.app"},{"installId":"c","bundle":"../evil.app"}]}"#
        try json.write(to: support.appendingPathComponent("artifact-apps-installed.json"), atomically: true, encoding: .utf8)
        #expect(ArtifactsStore.installedApps(home: home).map(\.name) == ["xpomodoro"])
    }
}

@MainActor
@Suite struct ArtifactOpenTests {
    @Test func theClaudeAppIsAskedForTheArtifactByItsOwnLink() {
        #expect(ArtifactOpener.deepLink(id: "JtsRwFfK5Vqr1apq7KeLwx", org: nil)?.absoluteString == "claude://claude.ai/artifact/JtsRwFfK5Vqr1apq7KeLwx")
        #expect(ArtifactOpener.deepLink(id: "abc12345", org: "org-1")?.absoluteString == "claude://claude.ai/artifact/abc12345?org=org-1")
    }

    @Test func pinningKeepsAndSurvives() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("artifacts-pin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NativeAppFile<[SavedArtifact]>("artifacts.json", folder: folder)
        let store = ArtifactsStore(file: file, home: folder)
        store.add(link: "https://claude.ai/artifact/JtsRwFfK5Vqr1apq7KeLwx", title: "Cave")
        store.add(link: "https://claude.ai/artifact/LwmxCfzpcxPyW2Cy5kVyHn", title: "Xpomodoro")
        store.togglePin("JtsRwFfK5Vqr1apq7KeLwx")
        #expect(ArtifactsStore(file: file, home: folder).pinned.map(\.title) == ["Cave"])
        store.togglePin("JtsRwFfK5Vqr1apq7KeLwx")
        #expect(store.pinned.isEmpty)
    }

    @Test func theTestArtifactInstallsAsAChubiApp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("claude-apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let artifact = LocalArtifacts.test
        #expect(!ArtifactInstaller.isInstalled(artifact, root: root))
        #expect(try ArtifactInstaller.install(artifact, root: root))
        #expect(ArtifactInstaller.isInstalled(artifact, root: root))
        // Same format the Chubi extension writes: a name line, then a complete page.
        let text = try String(contentsOf: root.appendingPathComponent(artifact.id).appendingPathComponent("island.html"), encoding: .utf8)
        #expect(text.hasPrefix(ArtifactInstaller.marker) && text.contains("<!doctype html>") && text.hasSuffix("</html>"))
        #expect(try !ArtifactInstaller.install(artifact, root: root))
    }
}

@Suite("Batch 4 notch and Claude hand-off")
struct GenerationNoticeTests {
    @Test func progressFillsAndWaitsNearTheEnd() {
        #expect(GenerationStatus.progress(elapsed: 0) == 0.04)
        #expect(abs(GenerationStatus.progress(elapsed: 75) - 0.5) < 0.001)
        #expect(GenerationStatus.progress(elapsed: 900) == 0.94)
    }

    @Test @MainActor func focusIsSetForTheApp() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tryon-focus-\(UUID().uuidString)")
        let store = TryOnStore(root: root, codexPath: { nil })
        store.show(characterID: "a", resultID: "b")
        #expect(store.focus?.characterID == "a" && store.focus?.resultID == "b")
    }

    @Test func testArtifactFliesAndInstallsInClaude() throws {
        let artifact = LocalArtifacts.test
        #expect(artifact.html.contains("fly_to_notch") && artifact.html.contains("messageHandlers.chubi"))
        let prompt = ArtifactToClaude.prompt(artifact)
        #expect(prompt.contains("host:Chubi") && prompt.contains(artifact.html))
        let link = try #require(ArtifactToClaude.link(artifact))
        #expect(link.scheme == "claude" && link.absoluteString.hasPrefix("claude://claude.ai/new?q="))
    }
}
