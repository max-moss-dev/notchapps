import AVFoundation
import SwiftUI

/// The camera, only while the mirror is on screen: leaving the page, or closing the island, switches it off.
final class MirrorCamera: ObservableObject, @unchecked Sendable {
    let session = AVCaptureSession()
    @Published private(set) var failed = false
    /// The session blocks while it starts and stops: both happen here, in order.
    private let queue = DispatchQueue(label: "app.notchapps.mirror")

    func start(_ deviceID: String?) {
        queue.async { [self] in
            let device = deviceID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .video)
            guard let device, let input = try? AVCaptureDeviceInput(device: device) else {
                DispatchQueue.main.async { self.failed = true }
                return
            }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            let added = session.canAddInput(input)
            if added { session.addInput(input) }
            session.commitConfiguration()
            if added, !session.isRunning { session.startRunning() }
            DispatchQueue.main.async { self.failed = !added }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.inputs.forEach(session.removeInput)
        }
    }

    static var cameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .externalUnknown], mediaType: .video,
                                         position: .unspecified).devices
    }
}

struct IslandMirrorApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @StateObject private var camera = MirrorCamera()
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)
    @AppStorage("mirrorFlipped") private var flipped = true
    @AppStorage("mirrorCamera") private var deviceID = ""

    private static let colors = [Color(red: 0.70, green: 0.76, blue: 1.0), Color(red: 0.44, green: 0.44, blue: 0.92)]

    var body: some View {
        Group {
            switch status {
            case .authorized:
                if camera.failed {
                    NativeAppNotice(icon: "video.slash.fill", colors: Self.colors, title: "No camera",
                                    detail: "The camera did not answer. Another app may be holding it.",
                                    action: "Try again") { camera.start(deviceID) }
                } else {
                    picture
                }
            case .notDetermined:
                NativeAppNotice(icon: "web.camera.fill", colors: Self.colors, title: "Check how you look",
                                detail: "The camera runs only while this page is open. Nothing is recorded.",
                                action: "Allow the camera") {
                    NSApp.activate(ignoringOtherApps: true)
                    AVCaptureDevice.requestAccess(for: .video) { _ in
                        DispatchQueue.main.async {
                            status = AVCaptureDevice.authorizationStatus(for: .video)
                            if status == .authorized { camera.start(deviceID) }
                        }
                    }
                }
            default:
                NativeAppNotice(icon: "video.slash.fill", colors: Self.colors, title: "No access to the camera",
                                detail: "Switch NotchApps on in System Settings → Privacy & Security → Camera.",
                                action: "Open System Settings") {
                    service.close(store: store)
                    PrivacyPane.open("Privacy_Camera")
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .authorized { camera.start(deviceID) }
        }
        .onDisappear { camera.stop() }
    }

    private var picture: some View {
        CameraPreview(session: camera.session, flipped: flipped)
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color(white: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 6) {
                    let cameras = MirrorCamera.cameras
                    if cameras.count > 1 {
                        NativeAppButton(icon: "arrow.triangle.2.circlepath.camera", tint: .black.opacity(0.6), help: "Next camera") {
                            let index = cameras.firstIndex { $0.uniqueID == deviceID } ?? 0
                            deviceID = cameras[(index + 1) % cameras.count].uniqueID
                            camera.start(deviceID)
                        }
                    }
                    NativeAppButton(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", tint: .black.opacity(0.6),
                                    help: flipped ? "Show as others see you" : "Show as a mirror") { flipped.toggle() }
                }
                .padding(10)
            }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    let flipped: Bool

    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }
    func updateNSView(_ view: PreviewView, context: Context) { view.mirrored = flipped }

    final class PreviewView: NSView {
        private let preview: AVCaptureVideoPreviewLayer
        var mirrored = true { didSet { needsLayout = true } }

        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            preview.videoGravity = .resizeAspectFill
            wantsLayer = true
            layer?.addSublayer(preview)
        }
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // The layer is flipped as a whole: the camera's connection appears only after the session has its input.
            preview.setAffineTransform(.identity)
            preview.frame = bounds
            preview.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
            CATransaction.commit()
        }
    }
}
