import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files, folders or links carried towards the notch (after Orc): the island slides out a landing pad that grows as the
/// pointer gets closer, swells when the pointer is over it, and keeps whatever lands on it on the shelf.
///
/// How it works (no Accessibility access needed): another app's drag writes to the drag pasteboard, so a global
/// `leftMouseDragged` monitor sees its `changeCount` move and reads the item descriptors once per drag. The island panel normally
/// ignores the mouse (clicks fall through to the menu bar); while a pad is out it takes the pointer over the pad only,
/// so AppKit hands the drop to the island's permanent hosting view.
struct IslandHelipad: Equatable {
    enum Stage: Equatable {
        /// Carried towards the notch: the pad follows the pointer.
        case approaching
        /// Dropped: copying onto the shelf.
        case landing
        /// On the shelf now; shown for a moment before the pad folds away.
        case parked(count: Int)
        case failed(String)
    }

    var items: [IslandDropItem]
    /// 0 far away, 1 at the pad.
    var proximity: CGFloat = 0
    /// The pointer is over the pad: letting go parks the files.
    var armed = false
    var stage: Stage = .approaching

    /// Drawn at all: something is near, or a landing is being shown.
    var isShown: Bool { proximity > 0.001 || armed || stage != .approaching }
}

enum IslandDropItem: Equatable {
    case file(URL)
    case link(URL, title: String?)
    case media(name: String, mime: String, kind: String, bytes: Data?)

    var fileURL: URL? {
        if case .file(let url) = self { return url }
        return nil
    }

    var name: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .link(let url, let title): title ?? url.host ?? url.absoluteString
        case .media(let name, _, _, _): name
        }
    }

    var symbol: String {
        switch self {
        case .file(let url): ShelfStore.kind(of: url) == "folder" ? "folder.fill" : "arrow.down.to.line"
        case .link: "link"
        case .media(_, _, let kind, _): kind == "image" ? "photo" : "arrow.down.to.line"
        }
    }

    var descriptor: Self {
        if case .media(let name, let mime, let kind, _) = self {
            return .media(name: name, mime: mime, kind: kind, bytes: nil)
        }
        return self
    }
}

@MainActor
enum IslandDropPasteboard {
    /// The most a dragged picture without a file of its own may weigh.
    static let maxDroppedBytes = 200 * 1024 * 1024
    private static let urlName = NSPasteboard.PasteboardType("public.url-name")
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]
        + (IslandDropZone.formats.map(\.type) + [.image, .movie, .audio]).map { NSPasteboard.PasteboardType($0.identifier) }

    /// AppKit's native drag types. Read media bytes only on a committed drop, while the source still owns the pasteboard.
    static func items(from board: NSPasteboard, includeBytes: Bool = false) -> [IslandDropItem] {
        items(from: board.pasteboardItems ?? [], includeBytes: includeBytes)
    }

    static func items(from entries: [NSPasteboardItem], includeBytes: Bool = false) -> [IslandDropItem] {
        var seen = Set<URL>()
        var results: [IslandDropItem] = []
        for item in entries.prefix(24) {
            if let address = item.string(forType: .fileURL), let file = URL(string: address),
               let path = (file as NSURL).filePathURL, path.isFileURL {
                if seen.insert(path).inserted { results.append(.file(path)) }
                continue
            }
            let address = item.string(forType: .URL) ?? item.string(forType: .string)
            let url = address.flatMap(webURL)
            if let media = media(from: item, url: url, includeBytes: includeBytes) {
                results.append(media)
                continue
            }

            guard let url, seen.insert(url).inserted else { continue }
            let title = item.string(forType: urlName)?.trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(.link(url, title: title?.isEmpty == false ? title : nil))
        }
        return results
    }

    /// A web address in dragged text; other text is not a link.
    static func webURL(_ address: String) -> URL? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 4_000, !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else { return nil }
        return url
    }

    private static func media(from item: NSPasteboardItem, url: URL?, includeBytes: Bool) -> IslandDropItem? {
        for format in item.types {
            guard let (mime, ext, kind) = IslandDropZone.mediaFormat(identifier: format.rawValue) else { continue }
            let stem = url.flatMap {
                ShelfStore.kind(ofExtension: $0.pathExtension) == kind
                    ? $0.deletingPathExtension().lastPathComponent : nil
            } ?? "Dropped \(kind)"
            let name = "\(stem).\(ext)"
            if !includeBytes { return .media(name: name, mime: mime, kind: kind, bytes: nil) }
            if let bytes = item.data(forType: format), !bytes.isEmpty, bytes.count <= maxDroppedBytes {
                return .media(name: name, mime: mime, kind: kind, bytes: bytes)
            }
        }
        return nil
    }
}

/// Pure geometry and file rules for the pad, kept apart so they can be tested without a screen.
enum IslandDropZone {
    // Concrete types the drop target registers. Their common extensions and MIME types also work
    // when Launch Services is unavailable to the calling process.
    static let formats: [(type: UTType, ext: String, mime: String)] = [
        (.png, "png", "image/png"), (.jpeg, "jpg", "image/jpeg"), (.gif, "gif", "image/gif"),
        (.tiff, "tiff", "image/tiff"), (.webP, "webp", "image/webp"), (.heic, "heic", "image/heic"),
        (.bmp, "bmp", "image/bmp"), (.mpeg4Movie, "mp4", "video/mp4"), (.quickTimeMovie, "mov", "video/quicktime"),
        (.mp3, "mp3", "audio/mpeg"), (.pdf, "pdf", "application/pdf")
    ]
    /// How far from the full pad (points) the notch starts to react.
    static let reach: CGFloat = 240
    /// The pad fully out: its width, and how far it hangs below the notch.
    static let padWidth: CGFloat = 340
    static let padBody: CGFloat = 86
    /// The extra size when the pointer is over the pad, so it feels like it reaches for the file.
    static let swell = CGSize(width: 18, height: 10)
    /// The pad catches a drop a little outside its edge.
    static let catchMargin: CGFloat = 16

    /// Distance from a point to a rectangle; 0 inside it.
    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// 0 beyond `reach` of the full pad, rising smoothly (smoothstep) to 1 at its edge and inside it. Measured to the
    /// full pad, not the growing shape, so the pad never chases or shrinks away from the pointer.
    static func proximity(pointer: CGPoint, fullPad: CGRect) -> CGFloat {
        let gap = distance(from: pointer, to: fullPad)
        guard gap < reach else { return 0 }
        let t = 1 - gap / reach
        return t * t * (3 - 2 * t)
    }

    /// The island's size for a proximity: its idle size at 0, the full pad at 1, a little more while armed.
    static func size(proximity: CGFloat, armed: Bool, notch: CGSize) -> CGSize {
        let p = min(max(proximity, 0), 1)
        let full = fullWidth(notch: notch)
        return CGSize(width: notch.width + (full - notch.width) * p + (armed ? swell.width : 0),
                      height: notch.height + padBody * p + (armed ? swell.height : 0))
    }

    static func fullWidth(notch: CGSize) -> CGFloat { max(padWidth, notch.width + 120) }

    /// Whether a drop at `pointer` lands on the pad.
    static func catches(pointer: CGPoint, fullPad: CGRect) -> Bool {
        fullPad.insetBy(dx: -catchMargin, dy: -catchMargin).contains(pointer)
    }

    static func mediaFormat(identifier: String) -> (mime: String, ext: String, kind: String)? {
        if let format = formats.first(where: { $0.type.identifier == identifier }) {
            return (format.mime, format.ext, kind(ofMIME: format.mime))
        }
        guard let type = UTType(identifier), let mime = type.preferredMIMEType,
              let ext = type.preferredFilenameExtension, let kind = kind(of: type) else { return nil }
        return (mime, ext, kind)
    }

    private static func kind(ofMIME mime: String) -> String {
        mime == "application/pdf" ? "pdf" : String(mime.prefix(while: { $0 != "/" }))
    }

    private static func kind(of type: UTType) -> String? {
        if type.conforms(to: .image) { return "image" }
        if type.conforms(to: .audio) { return "audio" }
        if type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) { return "video" }
        if type.conforms(to: .pdf) { return "pdf" }
        return nil
    }
}

// MARK: Service

@MainActor
extension IslandService {
    /// Whether files carried to the notch are taken: the File shelf switch, with the Media app (id `files`) in the island.
    func shelfEnabled(in store: AppStore) -> Bool {
        (store.settings.islandShelf ?? true) && app(.files, in: store) != nil
    }

    /// The full pad on screen, hanging from the notch.
    var fullPadRect: NSRect {
        let size = IslandDropZone.size(proximity: 1, armed: false, notch: geometry.idleSize)
        return geometry.screenRect(for: size)
    }

    func acceptsShelfDrop(at point: NSPoint) -> Bool {
        guard !isRevealing, shelfEnabled(in: .shared), helipad == nil || helipad?.stage == .approaching else { return false }
        // Up to the screen's top edge, above a floating pill.
        var pad = fullPadRect
        pad.size.height += geometry.topInset
        return IslandDropZone.catches(pointer: point, fullPad: pad)
    }

    /// The pad's size now.
    var helipadSize: CGSize {
        guard let helipad else { return geometry.idleSize }
        if helipad.stage != .approaching {
            return IslandDropZone.size(proximity: 1, armed: helipad.stage == .landing, notch: geometry.idleSize)
        }
        return IslandDropZone.size(proximity: helipad.proximity, armed: helipad.armed, notch: geometry.idleSize)
    }

    func carry(_ items: [IslandDropItem], to pointer: CGPoint) {
        var next = helipad ?? IslandHelipad(items: items)
        guard next.stage == .approaching else { return }
        next.items = items
        let armed = acceptsShelfDrop(at: pointer)
        next.proximity = armed ? 1 : IslandDropZone.proximity(pointer: pointer, fullPad: fullPadRect)
        if armed, !next.armed { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        next.armed = armed
        if next != helipad { helipad = next }
    }

    /// The drag ended somewhere else: the pad folds back into the notch.
    func endCarry() {
        guard let helipad, helipad.stage == .approaching else { return }
        withAnimation(IslandMotion.close) { self.helipad = nil }
    }

    /// Save the drop, show the result for a moment, and fold the pad away.
    func park(_ items: [IslandDropItem]) {
        guard !items.isEmpty, helipad == nil || helipad?.stage == .approaching else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        // An open island gives way to the pad.
        if isOpen { close(store: .shared) }
        withAnimation(IslandMotion.open) {
            helipad = IslandHelipad(items: items.map(\.descriptor), proximity: 1, armed: true, stage: .landing)
        }
        // The files are read from the drag's sources before anything else runs.
        Task { @MainActor in
            var parked = 0
            var failure: String?
            let shelf = ShelfStore.shared
            for item in items {
                do {
                    switch item {
                    case .file(let url):
                        _ = try await shelf.add(file: url)
                    case .link(let url, let title):
                        try shelf.add(link: url, title: title)
                    case .media(let name, _, _, let bytes):
                        guard let bytes else { continue }
                        try shelf.add(data: bytes, name: name)
                    }
                    parked += 1
                } catch {
                    failure = error.localizedDescription
                }
            }
            if parked > 0 { IslandController.shared.playWaveChime() }
            NSHapticFeedbackManager.defaultPerformer.perform(parked > 0 ? .levelChange : .generic, performanceTime: .now)
            withAnimation(IslandMotion.open) {
                helipad?.stage = parked > 0 ? .parked(count: parked) : .failed(failure ?? "Could not keep that")
            }
            try? await Task.sleep(nanoseconds: parked > 0 ? 1_500_000_000 : 2_400_000_000)
            withAnimation(IslandMotion.close) { helipad = nil }
        }
    }
}
