import AppKit
import Foundation
import UniformTypeIdentifiers

/// One place a carried file can be dropped: a tile on the notch's landing pad. Apps add their own, so a single drag
/// can end in the Media shelf, in Try-on, or on one character inside Try-on.
struct IslandDropTarget: Identifiable, Equatable {
    /// Unique: "shelf", "tryon:<character id>".
    let id: String
    let title: String
    /// The app it belongs to ("Media", "Try-on").
    let app: String
    let symbol: String
    /// A picture for the tile (a character's photo).
    var image: URL?
    /// The pad's words: what letting go does, while it works, and when it is done.
    let armedTitle: String
    let workingTitle: String
    let doneTitle: String
    /// Takes the dropped items; returns a line for the pad when done, or throws what went wrong.
    let perform: @MainActor ([IslandDropItem]) async throws -> String

    static func == (a: IslandDropTarget, b: IslandDropTarget) -> Bool {
        a.id == b.id && a.title == b.title && a.app == b.app && a.symbol == b.symbol && a.image == b.image
    }
}

struct IslandDropFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// What an app implements to appear on the pad. `items` are the carried items' descriptors (bytes may be missing), so
/// a provider decides from names and kinds only.
@MainActor
protocol IslandDropProvider {
    func dropTargets(for items: [IslandDropItem]) -> [IslandDropTarget]
}

@MainActor
enum IslandDropRegistry {
    /// In the order the tiles appear.
    static var providers: [IslandDropProvider] = [ShelfDropProvider(), TryOnDropProvider()]

    static func targets(for items: [IslandDropItem]) -> [IslandDropTarget] {
        providers.flatMap { $0.dropTargets(for: items) }
    }

    /// The most tiles on the pad.
    static let maxTiles = 5
}

/// The Media shelf: takes anything.
struct ShelfDropProvider: IslandDropProvider {
    func dropTargets(for items: [IslandDropItem]) -> [IslandDropTarget] {
        guard !items.isEmpty else { return [] }
        return [IslandDropTarget(id: "shelf", title: "Media", app: "Media", symbol: "tray.and.arrow.down.fill", image: nil,
                                 armedTitle: "Let go to keep", workingTitle: "Keeping…", doneTitle: "On the shelf") { items in
            var parked = 0
            var failure: String?
            let shelf = ShelfStore.shared
            for item in items {
                do {
                    switch item {
                    case .file(let url): _ = try await shelf.add(file: url)
                    case .link(let url, let title): try shelf.add(link: url, title: title)
                    case .media(let name, _, _, let bytes):
                        guard let bytes else { continue }
                        try shelf.add(data: bytes, name: name)
                    }
                    parked += 1
                } catch {
                    failure = error.localizedDescription
                }
            }
            guard parked > 0 else { throw IslandDropFailure(message: failure ?? "Could not keep that") }
            return parked == 1 ? "Drag it out from the notch any time" : "\(parked) items, ready to drag out"
        }]
    }
}

/// Try-on: one tile per character, for pictures, when Codex is ready.
@MainActor
struct TryOnDropProvider: IslandDropProvider {
    var store: TryOnStore = .shared
    var codexReady: @MainActor () -> Bool = { CodexService.shared.isReady }

    func dropTargets(for items: [IslandDropItem]) -> [IslandDropTarget] {
        guard codexReady(), !items.isEmpty, items.count <= TryOnImport.maxProducts, items.allSatisfy(TryOnImport.isPicture) else { return [] }
        return store.characters.suffix(IslandDropRegistry.maxTiles - 1).map { character in
            IslandDropTarget(id: "tryon:\(character.id)", title: character.name, app: "Try-on", symbol: "tshirt.fill",
                             image: store.url(character.photo),
                             armedTitle: "Let go to try on \(character.name)", workingTitle: "Sending to Codex…",
                             doneTitle: "Trying it on") { items in
                guard !items.isEmpty else { throw IslandDropFailure(message: "Nothing to try on") }
                var started = 0
                var failure: Error?
                for item in items {
                    do {
                        let file = try await TryOnImport.file(from: item)
                        defer { if TryOnImport.isTemporary(file) { try? FileManager.default.removeItem(at: file) } }
                        try store.submit(product: file, for: character.id)
                        started += 1
                    } catch { failure = error }
                }
                guard started > 0 else { throw failure ?? IslandDropFailure(message: "Nothing to try on") }
                return started == 1 ? "\(character.name) is trying it on. Takes a couple of minutes."
                                    : "\(started) pictures queued for \(character.name). Open Try-on to follow them."
            }
        }
    }
}

/// Turns what was dropped (a file, picture bytes, a link to a picture) into a picture file.
enum TryOnImport {
    /// The most products one drop sends.
    static let maxProducts = 6
    static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "gif", "tiff", "tif", "bmp", "avif"]
    private static let tempFolder = FileManager.default.temporaryDirectory.appendingPathComponent("chubi-tryon", isDirectory: true)

    static func isPicture(_ item: IslandDropItem) -> Bool {
        switch item {
        case .file(let url): ShelfStore.kind(of: url) == "image" || pictureExtensions.contains(url.pathExtension.lowercased())
        case .media(_, _, let kind, _): kind == "image"
        case .link(let url, _): pictureExtensions.contains(url.pathExtension.lowercased())
        }
    }

    static func isTemporary(_ url: URL) -> Bool { url.path.hasPrefix(tempFolder.path) }

    static func file(from item: IslandDropItem) async throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        switch item {
        case .file(let url):
            return url
        case .media(let name, _, _, let bytes):
            guard let bytes else { throw TryOnError.unreadable }
            let target = tempFolder.appendingPathComponent("\(UUID().uuidString)-\(ShelfStore.safeName(name))")
            try bytes.write(to: target)
            return target
        case .link(let url, _):
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true, data.count < 60_000_000 else {
                throw IslandDropFailure(message: "That picture could not be downloaded.")
            }
            let ext = pictureExtensions.contains(url.pathExtension.lowercased()) ? url.pathExtension.lowercased() : "png"
            let target = tempFolder.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try data.write(to: target)
            return target
        }
    }

    /// Every picture in a drop onto one of Chubi's own pages (several products at once).
    static func files(from providers: [NSItemProvider]) async -> [URL] {
        var found: [URL] = []
        for provider in providers.prefix(maxProducts) {
            if let url = await file(from: [provider]) { found.append(url) }
        }
        return found
    }

    /// A picture file from something dragged inside Chubi's own pages (a drop on a tile).
    static func file(from providers: [NSItemProvider]) async -> URL? {
        let manager = FileManager.default
        try? manager.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in
                   provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { value, _ in
                       if let data = value as? Data { c.resume(returning: URL(dataRepresentation: data, relativeTo: nil)) }
                       else { c.resume(returning: (value as? URL)) }
                   }
               }), pictureExtensions.contains(url.pathExtension.lowercased()) {
                return url
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               let data = await withCheckedContinuation({ (c: CheckedContinuation<Data?, Never>) in
                   provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in c.resume(returning: data) }
               }), !data.isEmpty {
                let target = tempFolder.appendingPathComponent("\(UUID().uuidString).png")
                if let image = NSImage(data: data), let tiff = image.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
                   (try? png.write(to: target)) != nil { return target }
            }
        }
        return nil
    }
}
