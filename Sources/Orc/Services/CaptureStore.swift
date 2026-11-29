import Foundation

/// Where screenshots and screen recordings go: each is written in a staging folder beside the shelf and, once finished,
/// moved onto the shelf. That is the only copy: the capture app and Media both show it.
@MainActor
final class CaptureStore {
    static let shared = CaptureStore()

    let shelf: ShelfStore
    /// A capture still being written.
    var staging: URL { shelf.root.appendingPathComponent("incoming", isDirectory: true) }
    private let defaults: UserDefaults
    private static let movedKey = "capturesMovedToShelf"

    /// Where earlier versions saved screenshots and recordings.
    nonisolated static var earlierFolders: [URL] {
        [FileManager.SearchPathDirectory.picturesDirectory, .moviesDirectory].map {
            FileManager.default.urls(for: $0, in: .userDomainMask)[0].appendingPathComponent(AppIdentity.folderName, isDirectory: true)
        }
    }

    /// What a file of captures is, by its extension; nil for anything else.
    nonisolated static func kind(of file: URL) -> CaptureKind? {
        switch file.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic": .screenshot
        case "mov", "mp4": .recording
        default: nil
        }
    }

    init(shelf: ShelfStore = .shared, defaults: UserDefaults = .standard) {
        self.shelf = shelf
        self.defaults = defaults
    }

    /// A new capture's address, named after the moment: "Screenshot 2026-11-29 at 13.11.11.png".
    func newFile(_ kind: String, _ ext: String, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "\(kind) \(format.string(from: now))"
        var file = staging.appendingPathComponent("\(name).\(ext)")
        var number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = staging.appendingPathComponent("\(name) \(number).\(ext)")
            number += 1
        }
        return file
    }

    /// A finished capture moves onto the shelf. Nil when nothing was written. When the shelf cannot take it, the file
    /// stays where it is.
    @discardableResult
    func keep(_ file: URL, as capture: CaptureKind, added: Date = Date()) throws -> ShelfItem? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard ShelfStore.size(of: file) > 0 else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return try shelf.adopt(file: file, capture: capture, added: added)
    }

    /// What a quit or a crash left in staging joins the shelf. Only at launch, when nothing is being written.
    func keepLeftovers() {
        _ = move(from: staging)
    }

    /// Once: the captures of earlier versions move from Pictures and Movies onto the shelf.
    func moveEarlier(from folders: [URL] = CaptureStore.earlierFolders) {
        guard !defaults.bool(forKey: Self.movedKey) else { return }
        // Every folder is tried; one that fails is tried again at the next launch.
        let moved = folders.map { move(from: $0) }
        if !moved.contains(false) { defaults.set(true, forKey: Self.movedKey) }
    }

    /// Moves a folder's captures onto the shelf, under the dates they were made. False when something stayed behind.
    private func move(from folder: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: folder.path) else { return true }
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                       options: .skipsHiddenFiles) else { return false }
        var all = true
        for file in files {
            guard let capture = Self.kind(of: file), let values = try? file.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            do { try keep(file, as: capture, added: values.creationDate ?? Date()) } catch {
                all = false
                AppLog.error("\(file.lastPathComponent) was not moved to Media: \(error.localizedDescription)", source: "host")
            }
        }
        return all
    }
}
