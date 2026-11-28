import AppKit
import UniformTypeIdentifiers

/// One thing kept on the island's shelf.
struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    /// image, video, audio, pdf, folder, file or link.
    var kind: String
    var added: Date
    var bytes: Int64 = 0
    /// A link's address; files have none.
    var link: String?
}

/// The shelf on disk: `Files/items/<id>/<the file under its own name>` and `Files/index.json`. A file carried to the
/// notch is copied (on APFS a clone that takes no extra space), so the original stays where it was; removing an item
/// moves the copy to the Trash.
@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    @Published private(set) var items: [ShelfItem] = []
    let root: URL
    /// A larger file is refused: the shelf is for things on the move, not an archive.
    nonisolated static let maxBytes: Int64 = 4 * 1024 * 1024 * 1024

    enum ShelfError: LocalizedError {
        case tooLarge, unreadable, unwritable

        var errorDescription: String? {
            switch self {
            case .tooLarge: "Larger than 4 GB"
            case .unreadable: "The file could not be read"
            case .unwritable: "The shelf's list could not be saved"
            }
        }
    }

    init(root: URL = AppIdentity.supportFolder.appendingPathComponent("Files", isDirectory: true)) {
        self.root = root
        load()
    }

    private var index: URL { root.appendingPathComponent("index.json") }
    private var folder: URL { root.appendingPathComponent("items", isDirectory: true) }

    func load() {
        guard let data = try? Data(contentsOf: index) else { items = []; return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let saved = try? decoder.decode([ShelfItem].self, from: data) else {
            // An unreadable list is set aside, not overwritten: the files are still in `items`.
            try? FileManager.default.moveItem(at: index, to: root.appendingPathComponent("index-unreadable-\(UUID().uuidString).json"))
            items = []
            return
        }
        items = saved
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try encoder.encode(items).write(to: index, options: .atomic)
        } catch { throw ShelfError.unwritable }
    }

    /// The kept file; nil for a link or a file that is gone.
    func url(for item: ShelfItem) -> URL? {
        guard item.link == nil else { return nil }
        let url = folder.appendingPathComponent(item.id, isDirectory: true).appendingPathComponent(item.name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Copies a file or folder onto the shelf. The copy runs off the main thread.
    @discardableResult
    func add(file source: URL) async throws -> ShelfItem {
        let id = UUID().uuidString.lowercased()
        let name = Self.safeName(source.lastPathComponent)
        let target = folder.appendingPathComponent(id, isDirectory: true)
        let measured: Int64 = try await Task.detached(priority: .userInitiated) {
            let bytes = Self.size(of: source)
            guard bytes <= Self.maxBytes else { throw ShelfError.tooLarge }
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: target.appendingPathComponent(name))
            } catch {
                try? FileManager.default.removeItem(at: target)
                throw ShelfError.unreadable
            }
            return bytes
        }.value
        let item = ShelfItem(id: id, name: name, kind: Self.kind(of: source), added: Date(), bytes: measured)
        return try insert(item)
    }

    /// Keeps a picture or other media dragged out of a web page.
    @discardableResult
    func add(data: Data, name: String) throws -> ShelfItem {
        guard Int64(data.count) <= Self.maxBytes else { throw ShelfError.tooLarge }
        let id = UUID().uuidString.lowercased()
        let name = Self.safeName(name)
        let target = folder.appendingPathComponent(id, isDirectory: true)
        let file = target.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch { throw ShelfError.unwritable }
        return try insert(ShelfItem(id: id, name: name, kind: Self.kind(of: file), added: Date(), bytes: Int64(data.count)))
    }

    @discardableResult
    func add(link: URL, title: String?) throws -> ShelfItem {
        let address = link.absoluteString
        // The same link carried again moves to the front.
        items.removeAll { $0.link == address }
        return try insert(ShelfItem(id: UUID().uuidString.lowercased(), name: title ?? link.host ?? address, kind: "link",
                                    added: Date(), link: address))
    }

    private func insert(_ item: ShelfItem) throws -> ShelfItem {
        items.insert(item, at: 0)
        do { try save() } catch {
            items.removeAll { $0.id == item.id }
            throw error
        }
        return item
    }

    /// Takes an item off the shelf; its copy goes to the Trash, where it can be brought back.
    func remove(_ item: ShelfItem) throws {
        let kept = folder.appendingPathComponent(item.id, isDirectory: true)
        if item.link == nil, let file = url(for: item) {
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: kept.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: kept)
        }
        items.removeAll { $0.id == item.id }
        try save()
    }

    /// A name that stays inside the item's folder.
    nonisolated static func safeName(_ name: String) -> String {
        var clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\\0")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean.hasPrefix(".") { clean = "file" + clean }
        guard clean.utf8.count > 200 else { return clean }
        // Cut the stem, keep the extension.
        let ext = (clean as NSString).pathExtension
        var stem = (clean as NSString).deletingPathExtension
        while stem.utf8.count + ext.utf8.count > 180 { stem.removeLast() }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    nonisolated static func kind(of url: URL) -> String {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue,
           url.pathExtension.lowercased() != "app" { return "folder" }
        return kind(ofExtension: url.pathExtension)
    }

    nonisolated static func kind(ofExtension ext: String) -> String {
        let ext = ext.lowercased()
        if ["mkv", "webm", "m4v"].contains(ext) { return "video" }
        if ["opus", "flac", "ogg", "m4a"].contains(ext) { return "audio" }
        guard let type = UTType(filenameExtension: ext) else { return "file" }
        if type.conforms(to: .image) { return "image" }
        if type.conforms(to: .audio) { return "audio" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "video" }
        if type.conforms(to: .pdf) { return "pdf" }
        return "file"
    }

    /// The bytes of a file, or of everything in a folder (stopping once past the limit).
    nonisolated static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true { return Int64(values.fileSize ?? 0) }
        var total: Int64 = 0
        if let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            for case let file as URL in walker {
                total += Int64((try? file.resourceValues(forKeys: keys).fileSize) ?? 0)
                if total > maxBytes { break }
            }
        }
        return total
    }
}
