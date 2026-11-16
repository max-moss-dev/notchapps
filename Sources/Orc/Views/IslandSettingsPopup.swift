import AppKit
import Combine
import SwiftUI

/// The tabs of the settings popup.
enum IslandSettingsTab: String, CaseIterable, Identifiable {
    case notch, integrations, apps, updates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: "Notch"
        case .integrations: "Integrations"
        case .apps: "Apps"
        case .updates: "About"
        }
    }

    var icon: String {
        switch self {
        case .notch: "capsule.tophalf.filled"
        case .integrations: "puzzlepiece.extension"
        case .apps: "square.grid.2x2"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }

    init(_ section: SettingsSection) {
        switch section {
        case .island: self = .notch
        case .integrations: self = .integrations
        case .apps: self = .apps
        case .updates: self = .updates
        }
    }

    var section: SettingsSection? {
        switch self {
        case .notch: nil
        case .integrations: .integrations
        case .apps: .apps
        case .updates: .updates
        }
    }
}

@MainActor
final class IslandSettingsNavigation: ObservableObject {
    static let shared = IslandSettingsNavigation()
    @Published var tab: IslandSettingsTab = .notch
    /// The Notch tab's rarely used rows are open.
    @Published var showMore = false

    /// How tall the popup is for what it shows: the Notch tab is short until "More settings" opens.
    var height: CGFloat { tab == .notch && !showMore ? 350 : IslandSettingsPopup.height }
}

/// All settings, in one window of their own: a dark rounded panel that drops under the notch, with the notch's own
/// settings, the integrations, the apps and the version as tabs. It stays while the pointer goes elsewhere (the island
/// closes when the pointer leaves, which made settings inside it hard to use), can be dragged by its background, and
/// closes with its ✕ button or Esc.
@MainActor
final class IslandSettingsPopup: NSObject, NSWindowDelegate {
    static let shared = IslandSettingsPopup()
    static let width: CGFloat = 560
    static let height: CGFloat = 640

    private var panel: NSPanel?
    private var observers: [Any] = []
    var isShown: Bool { panel?.isVisible == true }

    func toggle() { isShown ? close() : show() }

    func show(tab: IslandSettingsTab? = nil) {
        if let tab { IslandSettingsNavigation.shared.tab = tab }
        let panel = panel ?? makePanel()
        self.panel = panel
        guard !panel.isVisible else { panel.makeKeyAndOrderFront(nil); return }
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
        let panel = SettingsPopupPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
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
        panel.contentView = NSHostingView(rootView: IslandSettingsPopupView(store: .shared, service: .shared) { [weak self] in self?.close() })
        // Taller or shorter with the tab, keeping the top where it is.
        let nav = IslandSettingsNavigation.shared
        observers = [nav.$tab.map { _ in () }.eraseToAnyPublisher(), nav.$showMore.map { _ in () }.eraseToAnyPublisher()].map { publisher in
            publisher.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.fit(animated: true) } } as AnyCancellable
        }
        return panel
    }

    /// Centred under the notch of the island's screen, as tall as the screen has room for.
    private func fit(animated: Bool) {
        guard let panel, panel.isVisible else { return }
        let geometry = IslandService.shared.geometry
        let room = geometry.screenFrame.height - geometry.notch.height - 40
        let height = min(IslandSettingsNavigation.shared.height, room)
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        if animated { panel.animator().setFrame(frame, display: true) } else { panel.setFrame(frame, display: true) }
    }

    private func place(_ panel: NSPanel) {
        let geometry = IslandService.shared.geometry
        let screen = geometry.screenFrame
        let room = screen.height - geometry.notch.height - 40
        let height = min(IslandSettingsNavigation.shared.height, room)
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
    @ObservedObject private var navigation = IslandSettingsNavigation.shared
    let close: () -> Void
    @State private var closeHover = false

    var body: some View {
        VStack(spacing: 0) {
            header
            tabs
            Group {
                if let section = navigation.tab.section {
                    SettingsView(store: store, section: section, embedded: true).id(navigation.tab)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        IslandSettingsView(store: store, service: service, roomy: true)
                    }
                }
            }
            .frame(maxHeight: .infinity)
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
            Text("Settings").font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(.white)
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
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 12)
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(IslandSettingsTab.allCases) { tab in
                let on = navigation.tab == tab
                Button {
                    withAnimation(OrcMotion.snappy) { navigation.tab = tab }
                } label: {
                    Label(tab.title, systemImage: tab.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(on ? 1 : 0.55))
                        .padding(.horizontal, 11).frame(height: 28)
                        .background(Capsule().fill(Color.white.opacity(on ? 0.16 : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }
}
