import AppKit
import SwiftUI

/// The island's right-click menu, drawn in the island's own look (black, rounded, icons, hover) instead of the system
/// menu, which showed a disabled title, hairlines between single items and the system's spacing over a black island.
/// One panel at a time: it sits at the pointer, closes on a click elsewhere, Esc or an item.
@MainActor
final class IslandMenuPanel {
    static let shared = IslandMenuPanel()
    private var panel: NSPanel?
    private var monitors: [Any] = []

    /// The menu of an app's launcher tile (`IslandAppMenu`).
    static func show(appID: UUID, store: AppStore = .shared) {
        shared.present(IslandAppMenu.items(for: appID, store: store), at: NSEvent.mouseLocation)
    }

    var isShown: Bool { panel != nil }

    /// Whether the point is on the open menu: a click there is not a click away from the island.
    func contains(_ point: NSPoint) -> Bool { panel?.frame.contains(point) == true }

    private func present(_ items: [IslandAppMenu.Item], at point: NSPoint) {
        close()
        guard !items.isEmpty else { return }
        let view = IslandMenuView(items: items) { [weak self] run in
            self?.close()
            run()
        }
        // The first press on a row acts, also while another window has the keyboard.
        let host = IslandHostingView(rootView: view)
        host.setFrameSize(host.fittingSize)
        let size = host.fittingSize
        let panel = MenuPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 6)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.onEscape = { [weak self] in self?.close() }

        // At the pointer, kept on the screen it is on.
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: point.x + 4, y: point.y - size.height - 4)
        origin.x = min(max(bounds.minX + 6, origin.x), bounds.maxX - size.width - 6)
        origin.y = min(max(bounds.minY + 6, origin.y), bounds.maxY - size.height - 6)
        panel.setFrameOrigin(origin)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        let outside: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.closeIfOutside() } }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: outside) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.closeIfOutside() }
            return event
        }) { monitors.append(local) }
    }

    private func closeIfOutside() {
        guard let panel, !panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) else { return }
        close()
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.orderOut(nil)
        panel = nil
    }
}

private final class MenuPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private struct IslandMenuView: View {
    let items: [IslandAppMenu.Item]
    let finish: (() -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.title) { item in
                IslandMenuRow(item: item) { finish(item.run) }
            }
        }
        .padding(6)
        .frame(width: 150)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.07))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.5), radius: 12, y: 5)
        .padding(14)
        .environment(\.colorScheme, .dark)
    }
}

private struct IslandMenuRow: View {
    let item: IslandAppMenu.Item
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: item.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.6))
                    .frame(width: 16)
                Text(item.title).font(.system(size: 13)).foregroundStyle(.white.opacity(hovering ? 1 : 0.88))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hovering ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}
