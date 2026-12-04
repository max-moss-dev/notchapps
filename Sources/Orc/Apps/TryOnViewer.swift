import AppKit
import SwiftUI

/// One picture in the Try-on viewer: a result, a product or a character.
struct TryOnViewerItem: Identifiable, Equatable {
    var id: URL { url }
    let title: String
    let subtitle: String
    let url: URL
}

/// A window for looking at Try-on pictures up close: large, zoomable, with Previous and Next. The island is too small
/// for this, so the viewer is its own window; there is only ever one.
@MainActor
final class TryOnViewer: ObservableObject {
    static let shared = TryOnViewer()

    @Published var items: [TryOnViewerItem] = []
    @Published var index = 0
    private var window: NSWindow?

    var current: TryOnViewerItem? { items.indices.contains(index) ? items[index] : nil }

    func show(_ items: [TryOnViewerItem], at index: Int = 0) {
        guard !items.isEmpty else { return }
        self.items = items
        self.index = min(max(index, 0), items.count - 1)
        if let window {
            Self.keepBelowTheNotch(window)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 880),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(red: 0.07, green: 0.06, blue: 0.08, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        // Above the island and everything else, so the notch never covers the picture.
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentMinSize = NSSize(width: 420, height: 460)
        window.contentView = NSHostingView(rootView: TryOnViewerView(viewer: self) { [weak self] in self?.close() })
        window.center()
        window.setFrameAutosaveName("ChubiTryOnViewer")
        Self.keepBelowTheNotch(window)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The window stays inside the screen's usable area: under the menu bar and the camera housing.
    private static func keepBelowTheNotch(_ window: NSWindow) {
        guard let area = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, area.width - 40)
        frame.size.height = min(frame.height, area.height - 40)
        frame.origin.x = min(max(frame.minX, area.minX + 20), area.maxX - frame.width - 20)
        frame.origin.y = min(max(frame.minY, area.minY + 20), area.maxY - frame.height - 20)
        window.setFrame(frame, display: true)
    }

    func close() {
        window?.orderOut(nil)
    }

    func step(_ delta: Int) {
        guard items.count > 1 else { return }
        index = min(max(index + delta, 0), items.count - 1)
    }
}

private struct TryOnViewerView: View {
    @ObservedObject var viewer: TryOnViewer
    let close: () -> Void
    @State private var image: NSImage?
    @State private var scale: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var drag: CGSize = .zero
    @State private var monitor: Any?

    private var zoom: CGFloat { min(max(scale * pinch, 1), 8) }

    var body: some View {
        ZStack {
            if let item = viewer.current {
                GeometryReader { proxy in
                    Group {
                        if let image {
                            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        } else { ProgressView().controlSize(.small) }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(zoom)
                    .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                    .gesture(MagnificationGesture().onChanged { pinch = $0 }.onEnded { value in
                        scale = min(max(scale * value, 1), 8); pinch = 1
                        if scale == 1 { offset = .zero }
                    })
                    .simultaneousGesture(DragGesture().onChanged { if zoom > 1 { drag = $0.translation } }.onEnded { value in
                        if zoom > 1 { offset.width += value.translation.width; offset.height += value.translation.height }
                        drag = .zero
                    })
                    .onTapGesture(count: 2) { toggle() }
                    .clipped()
                }
                .id(item.url)
                .task(id: item.url) { await load(item.url) }
                .padding(.top, 34).padding(.bottom, 64)

                VStack {
                    Spacer()
                    bar(item)
                }
                if viewer.items.count > 1 {
                    HStack {
                        side("chevron.left", enabled: viewer.index > 0, help: "Previous (←)") { viewer.step(-1) }
                        Spacer()
                        side("chevron.right", enabled: viewer.index < viewer.items.count - 1, help: "Next (→)") { viewer.step(1) }
                    }.padding(.horizontal, 14)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { install() }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        .onChange(of: viewer.index) { _ in reset() }
    }

    private func bar(_ item: TryOnViewerItem) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(IslandLamp.cream)
                Text(subtitle(item)).font(.system(size: 10.5)).foregroundStyle(IslandLamp.cream.opacity(0.5))
            }
            Spacer(minLength: 8)
            if viewer.items.count > 1 {
                Text("\(viewer.index + 1) / \(viewer.items.count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.55))
            }
            NativeAppButton(icon: "minus.magnifyingglass", help: "Zoom out (−)") { setZoom(zoom / 1.5) }
            NativeAppButton(icon: "plus.magnifyingglass", help: "Zoom in (+)") { setZoom(zoom * 1.5) }
            NativeAppButton(icon: "arrow.up.forward.app", help: "Open in its app") { NSWorkspace.shared.open(item.url) }
            NativeAppButton(icon: "folder", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            NativeAppButton(icon: "xmark", title: "Close", help: "Close (Esc)") { close() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Rectangle().fill(.black.opacity(0.45)))
    }

    private func subtitle(_ item: TryOnViewerItem) -> String {
        var parts = [item.subtitle]
        if let image { parts.append("\(Int(image.size.width)) × \(Int(image.size.height))") }
        if zoom > 1.01 { parts.append("\(Int((zoom * 100).rounded()))%") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func side(_ symbol: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 38, height: 38).background(Circle().fill(.black.opacity(0.5))).contentShape(Circle())
        }
        .buttonStyle(.plain).focusable(false).opacity(enabled ? 1 : 0.2).disabled(!enabled).help(help)
    }

    private func load(_ url: URL) async {
        image = nil
        let decoded = await Task.detached(priority: .userInitiated) { IslandPreview.load(url, longest: 4096) }.value
        image = decoded.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) } ?? NSImage(contentsOf: url)
    }

    private func reset() { scale = 1; pinch = 1; offset = .zero; drag = .zero }

    private func setZoom(_ value: CGFloat) {
        withAnimation(.easeOut(duration: 0.18)) {
            scale = min(max(value, 1), 8)
            if scale == 1 { offset = .zero }
        }
    }

    private func toggle() { setZoom(zoom > 1.05 ? 1 : 2.5) }

    /// Arrow keys, plus and minus, zero and Esc, while the viewer is the key window.
    private func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.keyWindow?.contentView is NSHostingView<TryOnViewerView> else { return event }
            switch event.keyCode {
            case 123: viewer.step(-1)
            case 124: viewer.step(1)
            case 53: close()
            case 24, 69: setZoom(zoom * 1.5)
            case 27, 78: setZoom(zoom / 1.5)
            case 29, 82: setZoom(1)
            default: return event
            }
            return nil
        }
    }
}
