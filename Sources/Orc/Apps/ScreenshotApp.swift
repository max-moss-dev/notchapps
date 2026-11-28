import AppKit
import SwiftUI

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

    let folder: URL

    init(folder: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.folderName, isDirectory: true)) {
        self.folder = folder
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
        announce(file)
    }

    func copyLast() {
        if let lastImage { copy(lastImage) }
    }

    private func copy(_ image: NSImage) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([image])
    }

    func reveal() {
        if let last, FileManager.default.fileExists(atPath: last.path) {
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
            if let image = taker.lastImage, let file = taker.last {
                HStack(alignment: .center, spacing: 12) {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(maxWidth: 150, maxHeight: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
                        .help("Drag the screenshot anywhere")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Saved and copied").font(.system(size: 12, weight: .semibold)).foregroundStyle(IslandLamp.cream)
                        Text(file.lastPathComponent).font(.system(size: 10)).foregroundStyle(IslandLamp.cream.opacity(0.55))
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            NativeAppButton(icon: "doc.on.doc", title: "Copy", help: "Copy the screenshot again") { taker.copyLast() }
                            NativeAppButton(icon: "folder", title: "Show", help: "Show the file in Finder") {
                                service.close(store: store)
                                taker.reveal()
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                NativeAppNotice(icon: "camera.viewfinder", colors: [Self.teal, Self.teal], title: "No screenshots yet",
                                detail: "Screenshots are saved in Pictures → NotchApps and copied to the clipboard.")
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .modifier(IslandHeightReporter { height in
            if let app = service.app(.screenshot, in: store) { service.resize(app, height: height) }
        })
    }
}
