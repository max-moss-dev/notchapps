import AppKit
import SwiftUI

// A kept file is one file in the shared storage (`ShelfStore`, shown by the Media app), listed wherever it belongs
// (Clipboard, Screenshot, Recorder, Player), and it behaves the same everywhere: its thumbnail and tile, its preview in
// the island, copying, opening, saving and moving it to the Trash. Those live here and in `IslandPreview` only.

extension ShelfStore {
    /// An item with where its content lives; nil for a file that is gone.
    func entry(for item: ShelfItem) -> IslandShelfItem? {
        let link = item.link.flatMap(URL.init(string:))
        let file = url(for: item)
        guard file != nil || link != nil else { return nil }
        return IslandShelfItem(item: item, fileURL: file, link: link)
    }
}

/// What can be done with a kept file.
@MainActor
struct IslandKeptActions {
    let service: IslandService
    let store: AppStore
    var shelf: ShelfStore = .shared
    var history: ClipboardHistory = .shared

    /// A picture or a video opens in the island; anything else, or one macOS cannot show, where it belongs.
    func show(_ item: IslandShelfItem) {
        guard let url = item.fileURL else { return open(item) }
        switch item.kind {
        case "image":
            guard let preview = IslandPreview.picture(id: item.id, url: url) else { return open(item) }
            withAnimation(IslandMotion.zoom) { service.showPreview(preview, store: store) }
        case "video":
            let page = service.displayedPage(in: store)
            Task { @MainActor in
                let preview = await IslandPreview.video(id: item.id, url: url)
                // The island moved on while the video was read.
                guard service.isOpen, service.displayedPage(in: store) == page else { return }
                guard let preview else { return open(item) }
                withAnimation(IslandMotion.zoom) { service.showPreview(preview, store: store) }
            }
        default:
            open(item)
        }
    }

    func open(_ item: IslandShelfItem) {
        guard let url = item.link ?? item.fileURL else { return }
        service.close(store: store)
        NSWorkspace.shared.open(url)
    }

    /// A picture is copied as a picture (to paste into a chat or a document), anything else as the file.
    @discardableResult
    func copy(_ item: IslandShelfItem) -> Bool {
        if item.kind == "image", history.copy(stored: item.item) { return true }
        guard let object: NSPasteboardWriting = (item.fileURL ?? item.link).map({ $0 as NSURL }) else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([object])
    }

    func reveal(_ item: IslandShelfItem) {
        guard let url = item.fileURL else { return }
        service.close(store: store)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// A copy in Downloads, shown in Finder. Returns why it could not be made, if it could not.
    func saveToDownloads(_ item: IslandShelfItem) -> String? {
        guard let source = item.fileURL else { return "The file is gone" }
        let manager = FileManager.default
        let downloads = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? manager.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let stem = (item.name as NSString).deletingPathExtension, ext = (item.name as NSString).pathExtension
        var target = downloads.appendingPathComponent(item.name)
        var number = 2
        while manager.fileExists(atPath: target.path) {
            target = downloads.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        do {
            try manager.copyItem(at: source, to: target)
            if item.kind != "folder" { try? manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path) }
        } catch { return error.localizedDescription }
        service.close(store: store)
        NSWorkspace.shared.activateFileViewerSelecting([target])
        return nil
    }

    /// To the Trash, so a slip of the hand can be undone in Finder. It leaves every app that listed it. Returns why it
    /// could not be removed, if it could not.
    @discardableResult
    func remove(_ item: IslandShelfItem) -> String? {
        do {
            try withAnimation(OrcMotion.snappy) { try shelf.remove(item.item) }
            return nil
        } catch { return error.localizedDescription }
    }
}

/// Puts the preview over an app's page while a kept file is open.
private struct IslandPreviewHost: ViewModifier {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    func body(content: Content) -> some View {
        if let preview = service.preview {
            IslandPreviewPage(preview: preview, service: service, store: store)
        } else {
            content
        }
    }
}

extension View {
    /// A page that lists kept files shows their preview in its place.
    func islandPreviews(_ service: IslandService, _ store: AppStore) -> some View {
        modifier(IslandPreviewHost(service: service, store: store))
    }
}

/// A kept file's tile, wired to those actions: a click shows it, a drag carries the file, hover offers the Trash.
struct IslandKeptTile: View {
    let item: IslandShelfItem
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    var failed: (String) -> Void
    @ObservedObject private var thumbnails = IslandThumbnails.shared
    @State private var closedForDrag = false

    private var actions: IslandKeptActions { IslandKeptActions(service: service, store: store) }

    var body: some View {
        IslandShelfTile(item: item, image: thumbnails.images[item.id],
                        onOpen: { actions.show(item) },
                        onOpenOutside: { actions.open(item) },
                        onCopy: { actions.copy(item) },
                        onDelete: { if let problem = actions.remove(item) { failed(problem) } },
                        onMoved: moved, onEnded: { closedForDrag = false })
            .onAppear { thumbnails.request(item) }
    }

    /// Carried out of the island: it tucks itself away so the place to drop is free (unless pinned).
    private func moved(_ point: NSPoint) {
        guard !closedForDrag, !service.pinned, service.isOpen else { return }
        guard !service.islandRect(in: store).insetBy(dx: -20, dy: -20).contains(point) else { return }
        closedForDrag = true
        service.close(store: store)
    }
}

/// The latest screenshots or recordings side by side, in the app that makes them. They are the files Media shows.
struct IslandCaptureStrip: View {
    let capture: CaptureKind
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var shelf = ShelfStore.shared
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shelf.captures(capture).prefix(30).compactMap(shelf.entry(for:))) { item in
                        IslandKeptTile(item: item, service: service, store: store) { problem = $0 }
                    }
                }
                .padding(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(OrcMotion.gentle, value: shelf.items)
    }
}

/// The way from a capture app to Media, where everything kept is.
struct IslandMediaLink: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    var body: some View {
        if let media = service.app(.files, in: store) {
            NativeAppButton(icon: media.icon, title: media.name, help: "Everything kept, in \(media.name)") {
                withAnimation(IslandMotion.swipe) { service.select(media.id, store: store) }
            }
        }
    }
}
