import AppKit
import SwiftUI

/// Captures an area of the screen with macOS's own crosshair (`screencapture -i`), saves it to the shared storage the
/// Media app shows (see `CaptureStore`) and puts the image on the clipboard. The child process is attributed to Chubi,
/// so it uses Chubi's Screen Recording grant: without it macOS would capture only the wallpaper and the menu bar.
@MainActor
final class ScreenshotTaker: ObservableObject {
    static let shared = ScreenshotTaker()

    @Published private(set) var capturing = false
    @Published private(set) var problem: String?
    /// The last screenshot saved: its id in the shared storage.
    private var last: String?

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
            do { file = try CaptureStore.shared.newFile("Screenshot", "png") } catch {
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
        let item: ShelfItem
        do {
            guard let kept = try CaptureStore.shared.keep(file, as: .screenshot) else { return }
            item = kept
        } catch {
            problem = "The screenshot could not be saved to Media: \(error.localizedDescription)"
            return
        }
        last = item.id
        // The clipboard and its history point at the same file.
        ClipboardHistory.shared.copy(stored: item)
        announce(item.id)
    }

    static let activityKey = "screenshot"

    /// A short notice in the notch: saved and copied, with a way to the picture.
    private func announce(_ id: String) {
        let service = IslandService.shared
        guard let app = service.app(.screenshot, in: .shared) else { return }
        var content = IslandContent(icon: "camera.viewfinder", title: "Screenshot saved", subtitle: "In Media and on the clipboard",
                                    tint: "#3FB8B0")
        content.actions = [.init(id: "reveal", title: "Show", icon: "photo")]
        service.update(app, key: Self.activityKey, content: content)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.last == id { service.end(appID: app.id, key: Self.activityKey, announceStop: false) }
        }
    }

    func perform(_ action: String) {
        switch action {
        case "reveal": if let last { IslandService.shared.showOnShelf(last, store: .shared) }
        case "capture": captureArea()
        default: break
        }
    }
}

struct IslandScreenshotApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var taker = ScreenshotTaker.shared
    @ObservedObject private var shelf = ShelfStore.shared

    private static let teal = Color(red: 0.20, green: 0.66, blue: 0.68)

    var body: some View { page.islandPreviews(service, store) }

    private var page: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                NativeAppButton(icon: "camera.viewfinder", title: taker.capturing ? "Selecting…" : "Capture area", tint: Self.teal,
                                help: "Drag over an area to capture it; Space picks a window, Escape cancels") {
                    taker.captureArea { service.close(store: store) }
                }
                .disabled(taker.capturing)
                Spacer()
                IslandMediaLink(service: service, store: store)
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
            if shelf.captures(.screenshot).isEmpty {
                NativeAppNotice(icon: "camera.viewfinder", colors: [Self.teal, Self.teal], title: "No screenshots yet",
                                detail: "Screenshots are saved to Media, show here too and are copied to the clipboard.")
            } else {
                IslandCaptureStrip(capture: .screenshot, service: service, store: store)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .modifier(IslandHeightReporter { height in
            if let app = service.app(.screenshot, in: store) { service.resize(app, height: height) }
        })
    }
}
