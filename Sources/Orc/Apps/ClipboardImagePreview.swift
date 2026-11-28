import AppKit
import SwiftUI

/// A copied picture shown large, from a click on its thumbnail in the Clipboard page: fitted to the screen with its
/// proportions kept, with Copy, Open in Preview and Save to Downloads. Esc, the close button or a click outside closes it.
/// The island stays open underneath while it is up (see `IslandController`).
@MainActor
final class ClipboardImagePreview {
    static let shared = ClipboardImagePreview()

    private var panel: PreviewPanel?
    private var monitors: [Any] = []

    var isShown: Bool { panel != nil }

    /// Whether the point is on the preview: a click there is not a click away from the island.
    func contains(_ point: NSPoint) -> Bool { panel?.frame.contains(point) == true }

    func show(_ item: ClipItem, history: ClipboardHistory) {
        close()
        guard let url = history.imageURL(item), let picture = NSImage(contentsOf: url) else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let backing = screen?.backingScaleFactor ?? 2

        // The picture's own size in points (pixels over the screen's scale), fitted inside the screen with room for the bar.
        let pixels = picture.representations.first.map { NSSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? picture.size
        let natural = NSSize(width: max(1, pixels.width / backing), height: max(1, pixels.height / backing))
        let maxSize = NSSize(width: bounds.width * 0.86, height: bounds.height * 0.86 - PreviewView.barHeight)
        let longest = max(natural.width, natural.height)
        // Small pictures are enlarged up to a readable size; large ones shrink to fit.
        let grow = longest < 360 ? 360 / longest : 1
        let scale = min(maxSize.width / natural.width, maxSize.height / natural.height, grow)
        let imageSize = NSSize(width: (natural.width * scale).rounded(), height: (natural.height * scale).rounded())
        let size = NSSize(width: max(imageSize.width, 340) + PreviewView.padding * 2,
                          height: imageSize.height + PreviewView.barHeight + PreviewView.padding * 2)

        let view = PreviewView(picture: picture, imageSize: imageSize, detail: [item.text, item.source].compactMap { $0 }.joined(separator: " · "),
                               copy: { [weak self] in _ = history.copy(item); self?.close() },
                               openInPreview: { [weak self] in Self.openInPreview(url); self?.close() },
                               save: { [weak self] in Self.saveToDownloads(url); self?.close() },
                               close: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: view)
        let panel = PreviewPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 5)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.onEscape = { [weak self] in self?.close() }
        panel.setFrameOrigin(NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        let outside: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.closeIfOutside() } }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: outside) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.closeIfOutside() }
            return event
        }) { monitors.append(local) }
        // Esc while the island (also this app's window) has the keyboard instead of the preview.
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let closed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isShown else { return false }
                self.close()
                return true
            }
            return closed ? nil : event
        }) { monitors.append(keys) }
    }

    private func closeIfOutside() {
        guard let panel, !panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) else { return }
        close()
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    /// Preview edits its own copy: the history's file stays as it was copied.
    private static func openInPreview(_ url: URL) {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Clipboard \(stamp()).png")
        try? FileManager.default.removeItem(at: copy)
        guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
        if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([copy], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(copy)
        }
    }

    private static func saveToDownloads(_ url: URL) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        var target = downloads.appendingPathComponent("Clipboard \(stamp()).png")
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = downloads.appendingPathComponent("Clipboard \(stamp()) \(number).png")
            number += 1
        }
        guard (try? FileManager.default.copyItem(at: url, to: target)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: Date())
    }
}

private final class PreviewPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private struct PreviewView: View {
    static let barHeight: CGFloat = 40
    static let padding: CGFloat = 10

    let picture: NSImage
    let imageSize: NSSize
    let detail: String
    let copy: () -> Void
    let openInPreview: () -> Void
    let save: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: picture)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: imageSize.width, height: imageSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(maxWidth: .infinity)
                .onTapGesture(count: 2, perform: openInPreview)
            HStack(spacing: 6) {
                Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                Spacer(minLength: 8)
                button("doc.on.doc", "Copy", copy)
                button("eye", "Open in Preview", openInPreview)
                button("square.and.arrow.down", "Save", save)
                button("xmark", nil, close)
            }
            .frame(height: Self.barHeight)
        }
        .padding(Self.padding)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.08).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8))
    }

    private func button(_ icon: String, _ title: String?, _ action: @escaping () -> Void) -> some View {
        PreviewButton(icon: icon, title: title, action: action)
    }
}

private struct PreviewButton: View {
    let icon: String
    let title: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                if let title { Text(title).font(.system(size: 11.5, weight: .medium)) }
            }
            .foregroundStyle(.white.opacity(hovering ? 1 : 0.8))
            .padding(.horizontal, title == nil ? 8 : 10).frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(hovering ? 0.16 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title ?? "Close (Esc)")
        .accessibilityLabel(title ?? "Close")
    }
}
