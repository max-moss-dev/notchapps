import AppKit
import SwiftUI

/// Colours shared by Orc's own windows (Settings) and menus.
enum WorkspaceChrome {
    static let contentColor = dynamic(dark: 0.106, light: 1)
    static let stripColor = dynamic(dark: 0.141, light: 0.88)
    static let pinnedGroupColor = dynamic(dark: 0.227, light: 0.95)
    static let menuColor = dynamic(dark: 0.19, light: 0.98)
    /// A warm red for destructive menu items.
    static let destructiveColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.96, green: 0.45, blue: 0.33, alpha: 1) : NSColor(srgbRed: 0.80, green: 0.27, blue: 0.16, alpha: 1)
    })

    private static func dynamic(dark: CGFloat, light: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: value, green: value, blue: value, alpha: 1)
        })
    }
}

/// The page Settings shows, chosen from the sidebar or by `OrcSettings.open(_:)`.
@MainActor
final class SettingsNavigation: ObservableObject {
    static let shared = SettingsNavigation()
    @Published var section: SettingsSection = .integrations
}

/// Orc has no main window: Settings is the only window it opens, from the menu bar, ⌘, or the island's gear.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private static let frameName = "OrcSettingsWindow"

    private var window: NSWindow?

    func show(_ section: SettingsSection? = nil) {
        if let section { SettingsNavigation.shared.section = section }
        if window == nil { window = makeWindow() }
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if UserDefaults.standard.string(forKey: "NSWindow Frame \(Self.frameName)") == nil { window.center() }
        // Orc is an accessory app (no Dock icon); it takes the regular policy while Settings is open so the window
        // can come to the front and take ⌘-key shortcuts.
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(AppIdentity.name) Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 420)
        window.delegate = self
        window.contentView = NSHostingView(rootView: SettingsWindowView(store: .shared))
        window.setFrameAutosaveName(Self.frameName)
        return window
    }
}

private struct SettingsWindowView: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var navigation = SettingsNavigation.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsSection.allCases) { section in
                    Button { navigation.section = section } label: {
                        Label(section.title, systemImage: section.icon)
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(navigation.section == section ? Color.primary.opacity(0.1) : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 180)
            .background(WorkspaceChrome.stripColor)
            SettingsView(store: store, section: navigation.section).id(navigation.section)
        }
        .frame(minWidth: 620, minHeight: 420)
    }
}
