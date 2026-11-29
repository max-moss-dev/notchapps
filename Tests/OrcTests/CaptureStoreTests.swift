import Foundation
import Testing
@testable import Orc

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("captures-\(UUID().uuidString)", isDirectory: true)
}

@MainActor
@Suite struct CaptureStoreTests {
    private func store(_ root: URL) -> CaptureStore {
        CaptureStore(shelf: ShelfStore(root: root), defaults: UserDefaults(suiteName: "capture-test-\(UUID().uuidString)")!)
    }

    @Test func aFinishedCaptureMovesToTheSharedStorageAsOneFile() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let captures = store(root)
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try captures.newFile("Screenshot", "png", now: moment)
        try Data([1, 2, 3]).write(to: first)
        // The same second again gets its own name.
        let second = try captures.newFile("Screenshot", "png", now: moment)
        #expect(second != first && second.lastPathComponent.hasSuffix(" 2.png"))
        let item = try #require(try captures.keep(first, as: .screenshot))
        #expect(item.kind == "image" && item.capture == .screenshot && item.bytes == 3)
        let kept = try #require(captures.shelf.url(for: item))
        #expect(!FileManager.default.fileExists(atPath: first.path) && kept.lastPathComponent == first.lastPathComponent)
        // Both the capture app and Media list it, also after a restart.
        let again = ShelfStore(root: root)
        #expect(again.captures(.screenshot).map(\.id) == [item.id] && again.items.map(\.id) == [item.id])
        #expect(again.captures(.recording).isEmpty)
    }

    @Test func nothingWrittenKeepsNothing() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let captures = store(root)
        let missing = try captures.newFile("Screen", "mov")
        #expect(try captures.keep(missing, as: .recording) == nil)
        try Data().write(to: missing)
        #expect(try captures.keep(missing, as: .recording) == nil)
        #expect(captures.shelf.items.isEmpty && !FileManager.default.fileExists(atPath: missing.path))
    }

    @Test func whatWasLeftInStagingJoinsAtLaunch() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let captures = store(root)
        try Data([0]).write(to: try captures.newFile("Screen", "mov"))
        captures.keepLeftovers()
        #expect(captures.shelf.captures(.recording).count == 1)
    }

    @Test func earlierCapturesMoveOnceUnderTheirOwnDates() async throws {
        let root = temporaryFolder(), pictures = temporaryFolder(), movies = temporaryFolder(), notes = temporaryFolder()
        defer { [root, pictures, movies, notes].forEach { try? FileManager.default.removeItem(at: $0) } }
        for folder in [pictures, movies, notes] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func file(_ folder: URL, _ name: String, made: TimeInterval) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data([0]).write(to: url)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: made)], ofItemAtPath: url.path)
            return url
        }
        let old = try file(pictures, "old.png", made: 1_000_000)
        let video = try file(movies, "video.mov", made: 2_000_000)
        let other = try file(pictures, "notes.txt", made: 3_000_000)
        let captures = store(root)
        // Something carried to the notch today stays in front of older captures.
        let dropped = try await captures.shelf.add(file: file(notes, "dropped.txt", made: 4_000_000))
        captures.moveEarlier(from: [pictures, movies, temporaryFolder()])
        #expect(captures.shelf.items.map(\.name) == [dropped.name, "video.mov", "old.png"])
        #expect(captures.shelf.captures(.screenshot).map(\.name) == ["old.png"])
        #expect(!FileManager.default.fileExists(atPath: old.path) && !FileManager.default.fileExists(atPath: video.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        // Only once: a file put there later is the user's own.
        let later = try file(pictures, "later.png", made: 5_000_000)
        captures.moveEarlier(from: [pictures, movies])
        #expect(FileManager.default.fileExists(atPath: later.path) && captures.shelf.items.count == 3)
    }

    @Test func deletingItAnywhereRemovesTheOneFile() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let captures = store(root)
        let file = try captures.newFile("Screenshot", "png")
        try Data([0]).write(to: file)
        let item = try #require(try captures.keep(file, as: .screenshot))
        let kept = try #require(captures.shelf.url(for: item))
        try captures.shelf.remove(item)
        #expect(!FileManager.default.fileExists(atPath: kept.path))
        #expect(captures.shelf.captures(.screenshot).isEmpty && captures.shelf.items.isEmpty)
    }

    @Test func aListSavedBeforeCapturesStillLoads() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"[{"added":"2026-11-28T10:00:00Z","bytes":1,"id":"a","kind":"image","name":"a.png"}]"#.utf8)
            .write(to: root.appendingPathComponent("index.json"))
        #expect(ShelfStore(root: root).items.map(\.capture) == [nil])
    }
}
