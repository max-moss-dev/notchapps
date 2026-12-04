import AppKit
import SwiftUI

/// Chubi's extension for Claude Desktop, `Chubi.mcpb`, built into the app. Chubi is not in Claude's directory yet, so
/// the notch opens this file with Claude, which asks to install it.
enum ClaudeExtensionFile {
    /// Nil outside the built app (`swift run`, tests): there is nothing to install then.
    static var bundled: URL? { Bundle.main.url(forResource: AppIdentity.name, withExtension: "mcpb") }
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    /// Opens the file with Claude Desktop (its own install: "Install Extension?") and tucks the island away at once, so
    /// it does not cover the dialog that needs a click. Nothing closes when Claude cannot be opened.
    @MainActor
    static func install(_ file: URL, service: IslandService, store: AppStore, failed: @escaping (String) -> Void) {
        let workspace = NSWorkspace.shared
        guard let claude = workspace.urlForApplication(withBundleIdentifier: claudeBundleID) else {
            failed("Claude Desktop is not installed on this Mac.")
            return
        }
        failed("")
        workspace.open([file], withApplicationAt: claude, configuration: .init()) { _, error in
            if error != nil { Task { @MainActor in failed("Couldn't open the extension in Claude Desktop.") } }
        }
        ClaudeInstallWatcher.shared.watchUntilAdded()
        service.close(store: store)
    }
}

/// The Claude app's Install tab: the extension, with its one button, or that it is connected.
struct IslandClaudeInstallPage: View {
    let file: URL
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var watcher = ClaudeInstallWatcher.shared
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ClaudeExtensionRow(title: "Chubi extension", about: "Lets Claude build and update Chubi apps.",
                               connected: watcher.state.extensionAdded) {
                ClaudeExtensionFile.install(file, service: service, store: store) { problem = $0 }
            }
            if !problem.isEmpty {
                Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { watcher.refresh() }
    }
}

/// On the Sessions page, until the extension is in Claude.
struct ClaudeExtensionPromo: View {
    let file: URL
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClaudeExtensionRow(title: "Add Chubi to Claude", about: "Lets Claude build and update Chubi apps.", connected: false) {
                ClaudeExtensionFile.install(file, service: service, store: store) { problem = $0 }
            }
            if !problem.isEmpty {
                Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
            }
        }
    }
}

/// A title, one line about it, and the Install button; once connected, a check in its place.
private struct ClaudeExtensionRow: View {
    let title: String
    let about: String
    let connected: Bool
    let install: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [ClaudeLook.soft, ClaudeLook.deep], startPoint: .top, endPoint: .bottom)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(IslandLamp.title(13)).foregroundStyle(IslandLamp.cream)
                Text(connected ? "Connected" : about).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if connected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color(red: 0.45, green: 0.85, blue: 0.6))
                    .accessibilityLabel("Connected")
            } else {
                NativeAppButton(icon: "square.and.arrow.down", title: "Install", tint: ClaudeLook.tint,
                                help: "Open the extension with Claude Desktop, which asks to install it", action: install)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ClaudeLook.tint.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ClaudeLook.soft.opacity(0.22), lineWidth: 0.7))
    }
}
