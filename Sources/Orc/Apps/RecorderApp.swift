import AVFoundation
import ScreenCaptureKit
import SwiftUI

struct ScreenRecording: Identifiable, Equatable {
    var url: URL
    var date: Date
    var bytes: Int64
    var id: String { url.path }
}

/// The videos the recorder saved, newest first. The folder is the user's own (Movies), so files moved or removed there
/// simply leave the list.
@MainActor
final class RecordingLibrary: ObservableObject {
    static let shared = RecordingLibrary()

    @Published private(set) var recordings: [ScreenRecording] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var lengths: [String: TimeInterval] = [:]
    let folder: URL
    private var watcher: FolderWatcher?

    init(folder: URL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.folderName, isDirectory: true)) {
        self.folder = folder
        // Videos moved to the Trash or deleted in Finder used to stay listed until the page was opened again.
        watcher = FolderWatcher(folder: folder) { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    /// A new file's address, named after the moment.
    func newFile(now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return folder.appendingPathComponent("Screen \(format.string(from: now)).mov")
    }

    /// `skipping` is a file still being written: the recorder's own, unless another is named.
    func reload(skipping: URL? = nil) {
        let skipping = skipping ?? ScreenRecorder.shared.file
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        recordings = files.compactMap { url -> ScreenRecording? in
            guard ["mov", "mp4"].contains(url.pathExtension.lowercased()), url.lastPathComponent != skipping?.lastPathComponent,
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return ScreenRecording(url: url, date: values.creationDate ?? .distantPast, bytes: Int64(values.fileSize ?? 0))
        }
        .sorted { $0.date > $1.date }
        recordings.prefix(20).forEach(describe)
    }

    private var describing: Set<String> = []

    /// A frame and the length of a recording, read once.
    private func describe(_ recording: ScreenRecording) {
        guard thumbnails[recording.id] == nil, !describing.contains(recording.id) else { return }
        describing.insert(recording.id)
        let url = recording.url
        Task { @MainActor in
            let asset = AVURLAsset(url: url)
            if let length = try? await asset.load(.duration).seconds, length.isFinite { lengths[url.path] = length }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 320)
            if let frame = try? await generator.image(at: .zero).image {
                thumbnails[url.path] = NSImage(cgImage: frame, size: .zero)
            }
            describing.remove(url.path)
        }
    }

    func delete(_ recording: ScreenRecording) {
        try? FileManager.default.trashItem(at: recording.url, resultingItemURL: nil)
        reload()
    }
}

/// Records one display to a video, with the microphone when asked. While it runs the notch shows its time and a Stop.
@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    static let shared = ScreenRecorder()
    static let activityKey = "recording"

    @Published private(set) var since: Date?
    @Published private(set) var problem: String?
    @Published var microphone = UserDefaults.standard.bool(forKey: "recorderMicrophone") {
        didSet { UserDefaults.standard.set(microphone, forKey: "recorderMicrophone") }
    }
    @Published var target = RecordTarget(rawValue: UserDefaults.standard.string(forKey: "recorderTarget") ?? "") ?? .screen {
        didSet { UserDefaults.standard.set(target.rawValue, forKey: "recorderTarget") }
    }
    /// What the running recording shows, for the notch: "Screen", "Area" or the window's name.
    private var subject = "Screen"
    private var windowCapture: WindowCapture?

    private var session: AVCaptureSession?
    private var output: AVCaptureMovieFileOutput?
    /// The video being written now.
    private(set) var file: URL?
    private let queue = DispatchQueue(label: "app.notchapps.recorder")

    var recording: Bool { since != nil }

    /// Starts what `target` names; a window recording passes the window picked in the island.
    func start(window: RecordableWindow? = nil) {
        guard !recording else { return }
        problem = nil
        // The quick answer is cached per process; when it says no, ask the live source before giving up.
        guard CGPreflightScreenCaptureAccess() else {
            Task { @MainActor in
                if await ScreenCapturePermission.ensure() { begin(window: window) } else { problem = ScreenCapturePermission.deniedMessage }
            }
            return
        }
        begin(window: window)
    }

    private func begin(window: RecordableWindow?) {
        guard !recording else { return }
        if microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in Task { @MainActor in self?.begin(window: window) } }
            return
        }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main ?? NSScreen.screens[0]
        if let window {
            beginWindow(window)
        } else if target == .area {
            AreaSelector.shared.select(on: screen) { [weak self] area, screen in
                guard let self, let area else { return }
                self.beginDisplay(screen, crop: area)
            }
        } else {
            beginDisplay(screen, crop: nil)
        }
    }

    private func beginWindow(_ window: RecordableWindow) {
        let file: URL
        do { file = try RecordingLibrary.shared.newFile() } catch { problem = error.localizedDescription; return }
        let capture = WindowCapture(file: file)
        capture.failed = { [weak self] message in
            guard let self, self.windowCapture === capture else { return }
            self.problem = message
            self.stop()
        }
        windowCapture = capture
        self.file = file
        subject = window.window.owningApplication?.applicationName ?? "Window"
        since = Date()
        announce()
        let picked = window.window
        let sound = microphone
        Task { @MainActor in
            do { try await capture.start(picked, microphone: sound) } catch {
                guard self.windowCapture === capture else { return }
                self.windowCapture = nil
                self.file = nil
                self.since = nil
                self.problem = error.localizedDescription
                self.announce()
            }
        }
    }

    /// The whole display, or `crop` of it (points, origin at the display's bottom left).
    private func beginDisplay(_ screen: NSScreen, crop: CGRect?) {
        guard !recording else { return }
        let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let session = AVCaptureSession()
        let output = AVCaptureMovieFileOutput()
        guard let input = AVCaptureScreenInput(displayID: display), session.canAddInput(input) else {
            problem = "This display cannot be recorded."
            return
        }
        input.minFrameDuration = CMTime(value: 1, timescale: 30)
        input.capturesCursor = true
        input.capturesMouseClicks = true
        if let crop { input.cropRect = crop }
        session.addInput(input)
        if microphone {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, let device = AVCaptureDevice.default(for: .audio),
               let sound = try? AVCaptureDeviceInput(device: device), session.canAddInput(sound) {
                session.addInput(sound)
            } else {
                problem = "Recording without sound: the microphone is not allowed."
            }
        }
        guard session.canAddOutput(output) else { problem = "The recording could not be set up."; return }
        session.addOutput(output)
        let file: URL
        do { file = try RecordingLibrary.shared.newFile() } catch { problem = error.localizedDescription; return }
        self.session = session
        self.output = output
        self.file = file
        subject = crop == nil ? "Screen" : "Area"
        since = Date()
        announce()
        queue.async { [weak self] in
            session.startRunning()
            guard let self else { return }
            output.startRecording(to: file, recordingDelegate: self)
        }
    }

    func stop() {
        if let windowCapture, let file {
            windowCapture.stop { [weak self] error in
                MainActor.assumeIsolated { self?.finished(file, error: error) }
            }
            return
        }
        guard let output, let file else { return }
        queue.async { [weak self] in
            if output.isRecording { output.stopRecording(); return }
            // Stopped before the first frame: no callback would come.
            Task { @MainActor in self?.finished(file, error: nil) }
        }
    }

    /// For quitting: stops and gives the video a moment to be closed properly.
    func stopAndWait(_ seconds: TimeInterval = 3) {
        guard let file else { return }
        stop()
        let deadline = Date().addingTimeInterval(seconds)
        while self.file == file, Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }

    private func announce() {
        let service = IslandService.shared
        guard let app = service.app(.recorder, in: .shared) else { return }
        guard let since else { service.end(appID: app.id, key: Self.activityKey, announceStop: false); return }
        var content = IslandContent(icon: "record.circle.fill", title: "Recording", subtitle: subject, tint: "#FF4D5E")
        content.startedAt = since
        // No announcement or wave: they would be in the video, and the closed island shows the Stop at once.
        content.quiet = true
        content.actions = [.init(id: "stop", title: "Stop", icon: "stop.fill")]
        service.update(app, key: Self.activityKey, content: content)
    }

    func perform(_ action: String) { if action == "stop" { stop() } }

    private func finished(_ url: URL, error: String?) {
        // A late word about an earlier recording changes nothing now.
        guard url == file else { return }
        let session = session
        queue.async { session?.stopRunning() }
        self.session = nil
        output = nil
        windowCapture = nil
        file = nil
        since = nil
        if let error { problem = error }
        announce()
        RecordingLibrary.shared.reload()
    }
}

extension ScreenRecorder: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        // A recording ended by a limit still counts as finished.
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        let problem = finished == true ? nil : error?.localizedDescription
        Task { @MainActor in self.finished(outputFileURL, error: problem) }
    }
}

struct IslandRecorderApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var recorder = ScreenRecorder.shared
    @ObservedObject private var library = RecordingLibrary.shared
    @State private var windows: [RecordableWindow] = []
    @State private var loadingWindows = false

    private static let red = Color(red: 0.98, green: 0.30, blue: 0.38)

    private var recordTitle: String {
        if recorder.recording { return "Stop" }
        switch recorder.target {
        case .screen: return "Record screen"
        case .window: return "Pick a window"
        case .area: return "Select area"
        }
    }

    private var recordHelp: String {
        if recorder.recording { return "Stop and save" }
        switch recorder.target {
        case .screen: return "Record the display under the pointer"
        case .window: return "Choose the window to record from the list below"
        case .area: return "Drag over the part of the screen to record"
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    NativeAppButton(icon: recorder.recording ? "stop.fill" : recorder.target == .area ? "rectangle.dashed" : "record.circle",
                                    title: recordTitle, tint: Self.red, help: recordHelp) {
                        if recorder.recording {
                            recorder.stop()
                        } else if recorder.target == .window {
                            reloadWindows()
                        } else {
                            // Out of the way first, so neither the area picker nor the recording has the island in it.
                            if recorder.target == .area { service.close(store: store) }
                            recorder.start()
                            if recorder.recording { service.close(store: store) }
                        }
                    }
                    if let since = recorder.since {
                        TimelineView(.periodic(from: since, by: 1)) { context in
                            Text(TasksStore.clock(context.date.timeIntervalSince(since)))
                                .font(IslandLamp.title(15, .bold).monospacedDigit()).foregroundStyle(Self.red)
                        }
                    }
                    Spacer()
                    NativeAppButton(icon: recorder.microphone ? "mic.fill" : "mic.slash",
                                    title: recorder.microphone ? "Mic on" : "Mic off",
                                    help: "Record your voice with the screen") { recorder.microphone.toggle() }
                        .disabled(recorder.recording)
                    NativeAppButton(icon: "folder", help: "Show the recordings in Finder") {
                        try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
                        service.close(store: store)
                        NSWorkspace.shared.open(library.folder)
                    }
                }
                if !recorder.recording {
                    HStack(spacing: 6) {
                        ForEach(RecordTarget.allCases) { target in
                            RecordTargetChip(target: target, selected: recorder.target == target, tint: Self.red) {
                                recorder.target = target
                                if target == .window { reloadWindows() }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    if recorder.target == .window {
                        windowList
                    }
                }
                if let problem = recorder.problem {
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
                if library.recordings.isEmpty {
                    NativeAppNotice(icon: "film", colors: [Self.red, Self.red], title: "No recordings yet",
                                    detail: "Videos are saved in Movies → \(AppIdentity.folderName) and show here and in Media.")
                } else {
                    IslandRecordingsStrip(service: service, store: store)
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            .modifier(IslandHeightReporter { height in
                if let app = service.app(.recorder, in: store) { service.resize(app, height: height) }
            })
        }
        .onAppear {
            library.reload()
            if recorder.target == .window { reloadWindows() }
        }
    }

    @ViewBuilder private var windowList: some View {
        if windows.isEmpty {
            Text(loadingWindows ? "Looking for windows…" : "No windows to record.")
                .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 2) {
                ForEach(windows.prefix(8)) { window in
                    RecordWindowRow(window: window) {
                        service.close(store: store)
                        recorder.start(window: window)
                    }
                }
            }
        }
    }

    private func reloadWindows() {
        loadingWindows = true
        Task { @MainActor in
            windows = await RecordableWindow.list()
            loadingWindows = false
        }
    }
}

/// Screen, Window or Area: what the next recording captures.
private struct RecordTargetChip: View {
    let target: RecordTarget
    let selected: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: target.icon).font(.system(size: 9.5, weight: .bold))
                Text(target.title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : IslandLamp.cream.opacity(hovering ? 0.95 : 0.6))
            .padding(.horizontal, 10).frame(height: 22)
            .background(Capsule().fill(selected ? tint.opacity(0.55) : IslandLamp.warm.opacity(hovering ? 0.14 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .help("Record \(target.title.lowercased())")
    }
}

/// A window to record: its app's icon and its title; a click starts.
private struct RecordWindowRow: View {
    let window: RecordableWindow
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let pid = window.window.owningApplication?.processID,
                   let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: "macwindow").font(.system(size: 11)).frame(width: 16, height: 16)
                }
                Text(window.label).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if hovering { Image(systemName: "record.circle").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : 0.75))
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.14 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .help("Record \(window.label)")
    }
}

/// The latest recordings side by side: a click plays one, a drag carries its file anywhere.
struct IslandRecordingsStrip: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var library = RecordingLibrary.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(library.recordings.prefix(20)) { recording in
                    IslandRecordingTile(recording: recording, thumbnail: library.thumbnails[recording.id],
                                        length: library.lengths[recording.id],
                                        play: {
                                            service.close(store: store)
                                            NSWorkspace.shared.open(recording.url)
                                        },
                                        reveal: {
                                            service.close(store: store)
                                            NSWorkspace.shared.activateFileViewerSelecting([recording.url])
                                        },
                                        delete: { withAnimation(OrcMotion.snappy) { library.delete(recording) } })
                }
            }
        }
    }
}

private struct IslandRecordingTile: View {
    let recording: ScreenRecording
    let thumbnail: NSImage?
    let length: TimeInterval?
    let play: () -> Void
    let reveal: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandLamp.warm.opacity(0.08))
                if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFill() }
                Image(systemName: "play.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .shadow(radius: 3).opacity(hovering ? 1 : 0.6)
            }
            .frame(width: 116, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let length {
                    Text(TasksStore.clock(length)).font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.65))).padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                if hovering {
                    HStack(spacing: 3) {
                        small("folder", "Show in Finder", reveal)
                        small("trash", "Move to the Trash", delete)
                    }
                    .padding(4)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: play)
            .onDrag { NSItemProvider(contentsOf: recording.url) ?? NSItemProvider() }
            Text(recording.date.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 9.5)).foregroundStyle(IslandLamp.cream.opacity(0.5)).lineLimit(1)
        }
        .frame(width: 116)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help("Play \(recording.url.lastPathComponent)")
        .accessibilityElement(children: .combine)
        .accessibilityAction(.default, play)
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
