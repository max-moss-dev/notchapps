import AppKit
import AVKit
import ImageIO
import SwiftUI

/// A kept picture or video opened large inside the open island. There is one preview for the whole app: Media,
/// Clipboard, Screenshot, Recorder and Player all show this one.
struct IslandPreview: Equatable {
    /// The item in the shared storage (`ShelfStore`).
    let id: String
    let url: URL
    /// Its size in pixels, as it is shown (turned the way the camera held it).
    let pixels: CGSize
    var isVideo = false

    private init(id: String, url: URL, pixels: CGSize, isVideo: Bool) {
        self.id = id
        self.url = url
        self.pixels = pixels
        self.isVideo = isVideo
    }

    /// Nil when the file is no picture macOS can read.
    static func picture(id: String, url: URL) -> IslandPreview? {
        pixels(ofPicture: url).map { IslandPreview(id: id, url: url, pixels: $0, isVideo: false) }
    }

    /// Nil when macOS cannot play the file.
    static func video(id: String, url: URL) async -> IslandPreview? {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let turned = CGRect(origin: .zero, size: size).applying(transform).size
        guard turned.width != 0, turned.height != 0 else { return nil }
        return IslandPreview(id: id, url: url, pixels: CGSize(width: abs(turned.width), height: abs(turned.height)), isVideo: true)
    }

    /// Read from the file's header, without decoding the picture.
    private static func pixels(ofPicture url: URL) -> CGSize? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
           width > 0, height > 0 {
            // Orientations 5 to 8 lie on their side.
            let turned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) > 4
            return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        }
        // Vector pictures (SVG) have no pixels to read: AppKit knows their size.
        guard let size = NSImage(contentsOf: url)?.size, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    /// The picture decoded for the screen: a very large one is brought down to what the island can show sharply.
    static func load(_ url: URL, longest: Int = 2400) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }
}

/// The page that shows one kept file: the way back, what it is, Copy, Open, Save, Show in Finder and Delete, and the
/// picture or video as large as the island.
struct IslandPreviewPage: View {
    let preview: IslandPreview
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var shelf = ShelfStore.shared
    @State private var problem: String?
    @State private var copied = false

    private var actions: IslandKeptActions { IslandKeptActions(service: service, store: store) }

    var body: some View {
        if let kept = shelf.items.first(where: { $0.id == preview.id }), let item = shelf.entry(for: kept) {
            VStack(spacing: IslandGeometry.previewGap) {
                bar(item)
                content(item)
            }
            .padding(.horizontal, IslandGeometry.previewMargin)
            .padding(.top, IslandGeometry.previewTop)
            .padding(.bottom, IslandGeometry.previewBottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            // Gone meanwhile (moved away in Finder): back to the page.
            Color.clear.onAppear { service.closePreview() }
        }
    }

    private func bar(_ item: IslandShelfItem) -> some View {
        HStack(spacing: 6) {
            NativeAppButton(icon: "chevron.left", title: "Back", help: "Back to the list (Esc)") {
                withAnimation(IslandMotion.zoom) { service.closePreview() }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(IslandLamp.cream)
                    .lineLimit(1).truncationMode(.middle)
                Text(problem ?? "\(Int(preview.pixels.width)) × \(Int(preview.pixels.height)) · \(ByteCountFormatter.string(fromByteCount: item.item.bytes, countStyle: .file))")
                    .font(.system(size: 9.5)).foregroundStyle(IslandLamp.cream.opacity(0.45)).lineLimit(1)
            }
            .padding(.leading, 4)
            Spacer(minLength: 6)
            NativeAppButton(icon: copied ? "checkmark" : "doc.on.doc", help: "Copy") { copy(item) }
            NativeAppButton(icon: "arrow.up.forward.app", help: "Open in its app") { actions.open(item) }
            NativeAppButton(icon: "square.and.arrow.down", help: "Save to Downloads") { problem = actions.saveToDownloads(item) }
            NativeAppButton(icon: "folder", help: "Show in Finder") { actions.reveal(item) }
            NativeAppButton(icon: "trash", title: "Delete", tint: Color(red: 0.82, green: 0.24, blue: 0.22), help: "Move to the Trash") {
                withAnimation(IslandMotion.zoom) {
                    // A failed removal stays on screen and says why.
                    problem = actions.remove(item)
                    if problem == nil { service.closePreview() }
                }
            }
        }
        .frame(height: IslandGeometry.previewBar)
    }

    @ViewBuilder private func content(_ item: IslandShelfItem) -> some View {
        let limit = IslandGeometry.previewLimit(for: preview.pixels)
        if preview.isVideo {
            IslandVideoPlayer(url: preview.url)
                .aspectRatio(preview.pixels.width / preview.pixels.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            IslandLargePicture(url: preview.url, limit: limit, name: item.name)
                .id(preview.url)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { actions.open(item) }
                .help("Double-click to open")
        }
    }

    private func copy(_ item: IslandShelfItem) {
        guard actions.copy(item) else { return }
        copied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            copied = false
        }
    }
}

private struct IslandLargePicture: View {
    let url: URL
    let limit: CGSize
    let name: String
    @State private var image: NSImage?
    @State private var unreadable = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: limit.width, maxHeight: limit.height)
                    .accessibilityLabel(name)
            } else if unreadable {
                Text("The picture could not be read").font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let url = url
            let decoded = await Task.detached(priority: .userInitiated) { IslandPreview.load(url) }.value
            image = decoded.map { NSImage(cgImage: $0, size: .zero) } ?? NSImage(contentsOf: url)
            unreadable = image == nil
        }
    }
}

/// AVKit's player with its own controls. It waits to be played and stops when the preview goes.
private struct IslandVideoPlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if (view.player?.currentItem?.asset as? AVURLAsset)?.url != url { view.player = AVPlayer(url: url) }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
