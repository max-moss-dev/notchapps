import AppKit
import SwiftUI

/// The right-click menu of a launcher tile, drawn as a small piece of the notch (`IslandMenuView`) instead of the system
/// menu. One panel at a time: it sits at the pointer, closes on a click elsewhere, Esc or an item.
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

/// A small piece of the notch: the same black warming to ember at the bottom, a warm hairline and lamp glow, cream
/// rounded type, and each row's symbol on a round plate like the island's own controls.
private struct IslandMenuView: View {
    let items: [IslandAppMenu.Item]
    let finish: (() -> Void) -> Void
    @State private var appeared = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items, id: \.title) { item in
                IslandMenuRow(item: item) { finish(item.run) }
            }
        }
        .padding(6)
        .frame(width: 138)
        .background {
            shape.fill(Color.black)
                .overlay(shape.fill(LinearGradient(stops: [.init(color: .clear, location: 0.3),
                                                           .init(color: IslandLamp.ember.opacity(0.7), location: 1)],
                                                   startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(IslandLamp.warm.opacity(0.14), lineWidth: 0.8))
        }
        .shadow(color: .black.opacity(0.5), radius: 12, y: 5)
        .shadow(color: IslandLamp.glow.opacity(0.14), radius: 12, y: 4)
        // Grows out of the pointer, as the island grows out of the notch.
        .scaleEffect(appeared ? 1 : 0.86, anchor: .topLeading)
        .onAppear { withAnimation(IslandMotion.open) { appeared = true } }
        .padding(14)
        .environment(\.colorScheme, .dark)
    }
}

private struct IslandMenuRow: View {
    let item: IslandAppMenu.Item
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        // What takes something away lights up red, like the island's close button.
        let lit = item.destructive ? IslandHeaderButton.Kind.close.lit : IslandLamp.cream
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: item.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(hovering ? lit : IslandLamp.cream.opacity(0.7))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(lit.opacity(hovering ? 0.18 : 0.08)))
                Text(item.title).font(IslandLamp.title(12.5)).foregroundColor(hovering ? lit : IslandLamp.cream.opacity(0.85))
                Spacer(minLength: 0)
            }
            .padding(.leading, 5).frame(height: 34)
            .background(Capsule().fill(lit.opacity(hovering ? 0.1 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }
}
