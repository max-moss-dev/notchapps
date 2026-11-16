import AppKit
import SwiftUI

/// The island's settings in a window of their own: a dark rounded panel that drops under the notch. It stays while the
/// pointer goes elsewhere (the island itself closes when the pointer leaves, which made settings inside it hard to
/// use), can be dragged by its background, and closes with its ✕ button or Esc.
@MainActor
final class IslandSettingsPopup: NSObject, NSWindowDelegate {
    static let shared = IslandSettingsPopup()
    static let width: CGFloat = 520
    static let maxHeight: CGFloat = 680

    private var panel: NSPanel?
    var isShown: Bool { panel?.isVisible == true }

    func toggle() { isShown ? close() : show() }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        place(panel)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        // Drops a little from the notch as it fades in.
        let target = panel.frame
        panel.setFrame(target.offsetBy(dx: 0, dy: 14), display: false)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    private func makePanel() -> NSPanel {
        let panel = SettingsPopupPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 560),
                                       styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: IslandSettingsPopupView(store: .shared, service: .shared) { [weak self] in self?.close() })
        panel.contentView = host
        return panel
    }

    /// Centred under the notch of the island's screen, as tall as its content up to what the screen has room for.
    private func place(_ panel: NSPanel) {
        let geometry = IslandService.shared.geometry
        let screen = geometry.screenFrame
        let fitting = panel.contentView?.fittingSize.height ?? 560
        let room = screen.height - geometry.notch.height - 40
        let height = min(fitting, Self.maxHeight, room)
        let top = screen.maxY - geometry.notch.height - 14
        panel.setFrame(NSRect(x: (screen.midX - Self.width / 2).rounded(), y: top - height, width: Self.width, height: height), display: true)
    }
}

/// Borderless panels refuse the keyboard by default; this one takes it so Esc closes it.
private final class SettingsPopupPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private struct IslandSettingsPopupView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    let close: () -> Void
    @State private var closeHover = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                IslandSettingsView(store: store, service: service, roomy: true)
            }
            footer
        }
        .frame(width: IslandSettingsPopup.width)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.1)))
            VStack(alignment: .leading, spacing: 1) {
                Text("Settings").font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                Text("What the notch shows and how it opens").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(closeHover ? 1 : 0.6))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(closeHover ? 0.2 : 0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { closeHover = $0 }
            .help("Close (Esc)")
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 14)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            ForEach([SettingsSection.integrations, .apps, .updates]) { section in
                Button {
                    close()
                    OrcSettings.open(section)
                } label: {
                    Label(section.title, systemImage: section.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }
}
