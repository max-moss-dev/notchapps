import AppKit
import ImageIO
import SwiftUI

struct ScreenshotFile: Identifiable, Equatable {
    var url: URL
    var date: Date
    var id: String { url.path }
}

/// Captures an area of the screen with macOS's own crosshair (`screencapture -i`), saves it to Pictures → NotchApps and
/// puts the image on the clipboard. The child process is attributed to NotchApps, so it uses NotchApps' Screen
/// Recording grant: without it macOS would capture only the wallpaper and the menu bar.
@MainActor
final class ScreenshotTaker: ObservableObject {
    static let shared = ScreenshotTaker()

    @Published private(set) var capturing = false
    @Published private(set) var last: URL?
    @Published private(set) var lastImage: NSImage?
    @Published private(set) var problem: String?
    /// The screenshots in the folder, newest first; files removed in Finder leave the list at once.
    @Published private(set) var shots: [ScreenshotFile] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]

    let folder: URL
    private var watcher: FolderWatcher?

    init(folder: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.folderName, isDirectory: true)) {
        self.folder = folder
        watcher = FolderWatcher(folder: folder) { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    /// Reads the folder again: new files join, files moved to the Trash or deleted elsewhere drop out.
    func reload() {
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        shots = files.compactMap { url -> ScreenshotFile? in
            guard ["png", "jpg", "jpeg", "heic"].contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return ScreenshotFile(url: url, date: values.creationDate ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
        let present = Set(shots.map(\.id))
        thumbnails = thumbnails.filter { present.contains($0.key) }
        if let last, !present.contains(last.path) { self.last = nil; lastImage = nil }
        for shot in shots.prefix(30) where thumbnails[shot.id] == nil { describe(shot) }
    }

    private func describe(_ shot: ScreenshotFile) {
        let url = shot.url
        Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 320,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary) else { return }
            await MainActor.run {
                ScreenshotTaker.shared.thumbnails[url.path] = NSImage(cgImage: image, size: .zero)
            }
        }
    }

    func delete(_ shot: ScreenshotFile) {
        try? FileManager.default.trashItem(at: shot.url, resultingItemURL: nil)
        reload()
    }

    func newFile(now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return folder.appendingPathComponent("Screenshot \(format.string(from: now)).png")
    }

    /// `before` runs once permission is settled and right before the crosshair shows (the island gets out of the way).
    func captureArea(before: @escaping @MainActor () -> Void = {}) {
        guard !capturing else { return }
        problem = nil
        capturing = true
        Task { @MainActor in
            guard await ScreenCapturePermission.ensure() else {
                capturing = false
                problem = ScreenCapturePermission.deniedMessage
                return
            }
            let file: URL
            do { file = try newFile() } catch {
                capturing = false
                problem = error.localizedDescription
                return
            }
            before()
            // Let the island finish closing so it is not in the picture.
            try? await Task.sleep(nanoseconds: 250_000_000)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            // -i: drag an area (Space switches to a window), -x: no sound, Escape cancels and writes nothing.
            process.arguments = ["-i", "-x", file.path]
            process.terminationHandler = { _ in
                Task { @MainActor in ScreenshotTaker.shared.finished(file) }
            }
            do { try process.run() } catch {
                capturing = false
                problem = "The screenshot could not start: \(error.localizedDescription)"
            }
        }
    }

    private func finished(_ file: URL) {
        capturing = false
        // Escape: nothing was written, nothing to say.
        guard FileManager.default.fileExists(atPath: file.path), let image = NSImage(contentsOf: file) else { return }
        last = file
        lastImage = image
        copy(image)
        reload()
        announce(file)
    }

    func copyLast() {
        if let lastImage { copy(lastImage) }
    }

    func copy(_ image: NSImage) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([image])
    }

    func reveal(_ file: URL? = nil) {
        if let file, FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else if let last, FileManager.default.fileExists(atPath: last.path) {
            NSWorkspace.shared.activateFileViewerSelecting([last])
        } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }

    static let activityKey = "screenshot"

    /// A short notice in the notch: saved and copied, with a way to the file.
    private func announce(_ file: URL) {
        let service = IslandService.shared
        guard let app = service.app(.screenshot, in: .shared) else { return }
        var content = IslandContent(icon: "camera.viewfinder", title: "Screenshot saved", subtitle: "Copied to the clipboard",
                                    tint: "#3FB8B0")
        content.actions = [.init(id: "reveal", title: "Show", icon: "folder")]
        service.update(app, key: Self.activityKey, content: content)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.last == file { service.end(appID: app.id, key: Self.activityKey, announceStop: false) }
        }
    }

    func perform(_ action: String) {
        switch action {
        case "reveal": reveal()
        case "capture": captureArea()
        default: break
        }
    }
}

struct IslandScreenshotApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var taker = ScreenshotTaker.shared

    private static let teal = Color(red: 0.20, green: 0.66, blue: 0.68)

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                NativeAppButton(icon: "camera.viewfinder", title: taker.capturing ? "Selecting…" : "Capture area", tint: Self.teal,
                                help: "Drag over an area to capture it; Space picks a window, Escape cancels") {
                    taker.captureArea { service.close(store: store) }
                }
                .disabled(taker.capturing)
                Spacer()
                NativeAppButton(icon: "folder", help: "Show the screenshots in Finder") {
                    service.close(store: store)
                    taker.reveal()
                }
            }
            if let problem = taker.problem {
                HStack(spacing: 8) {
                    Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    NativeAppButton(title: "Settings", help: "Open Screen Recording in System Settings") {
                        service.close(store: store)
                        ScreenCapturePermission.openSettings()
                    }
                }
            }
            if !taker.shots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(taker.shots.prefix(30)) { shot in
                            IslandScreenshotTile(shot: shot, thumbnail: taker.thumbnails[shot.id],
                                                 open: {
                                                     service.close(store: store)
                                                     NSWorkspace.shared.open(shot.url)
                                                 },
                                                 copy: { if let image = NSImage(contentsOf: shot.url) { taker.copy(image) } },
                                                 reveal: {
                                                     service.close(store: store)
                                                     taker.reveal(shot.url)
                                                 },
                                                 delete: { withAnimation(OrcMotion.snappy) { taker.delete(shot) } })
                        }
                    }
                }
            } else {
                NativeAppNotice(icon: "camera.viewfinder", colors: [Self.teal, Self.teal], title: "No screenshots yet",
                                detail: "Screenshots are saved in Pictures → \(AppIdentity.folderName) and copied to the clipboard.")
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .modifier(IslandHeightReporter { height in
            if let app = service.app(.screenshot, in: store) { service.resize(app, height: height) }
        })
        .onAppear { taker.reload() }
    }
}

/// One screenshot: a click opens it, a drag carries the file, and on hover Copy, Show in Finder and Trash (as the
/// recordings do). The right-click menu has the same.
private struct IslandScreenshotTile: View {
    let shot: ScreenshotFile
    let thumbnail: NSImage?
    let open: () -> Void
    let copy: () -> Void
    let reveal: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandLamp.warm.opacity(0.08))
                if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFill() }
            }
            .frame(width: 116, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if hovering {
                    HStack(spacing: 3) {
                        small("doc.on.doc", "Copy", copy)
                        small("folder", "Show in Finder", reveal)
                        small("trash", "Move to the Trash", delete)
                    }
                    .padding(4)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .onDrag { NSItemProvider(contentsOf: shot.url) ?? NSItemProvider() }
            Text(shot.date.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 9.5)).foregroundStyle(IslandLamp.cream.opacity(0.5)).lineLimit(1)
        }
        .frame(width: 116)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help("Open \(shot.url.lastPathComponent)")
        .contextMenu {
            Button("Open", action: open)
            Button("Copy", action: copy)
            Button("Show in Finder", action: reveal)
            Divider()
            Button("Move to Trash", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(.default, open)
    }

    private func small(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(Circle().fill(Color.black.opacity(0.7))).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(title)
    }
}
