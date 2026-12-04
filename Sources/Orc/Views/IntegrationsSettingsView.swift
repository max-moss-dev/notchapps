import AppKit
import SwiftUI

/// Settings → Integrations: switch each one on, give it the permission or token it needs.
struct IntegrationsSettingsView: View {
    @ObservedObject var store: AppStore
    /// Inside the notch: each category is a collapsed group, each integration a slim row (the window shows cards).
    var island = false
    @State private var openCategories: Set<String> = []
    @ObservedObject private var registry = IntegrationRegistry.shared
    @State private var tokens: [String: String] = [:]
    @State private var extras: [String: String] = [:]
    @State private var busyIDs: Set<String> = []
    @State private var tokenOpen: Set<String> = []
    @ObservedObject private var oauth = OAuthSignIn.shared
    /// Bumped after a permission or token changes, so the card redraws (those live outside SwiftUI state).
    @State private var refresh = 0

    var body: some View {
        Group {
            if island { islandBody } else { windowBody }
        }
        .id(refresh)
        .onReceive(oauth.$waiting) { _ in refresh += 1 }
    }

    private var islandBody: some View {
        VStack(spacing: 8) {
            ForEach(IntegrationCategory.allCases, id: \.self) { category in
                let items = registry.all.filter { $0.category == category }
                if !items.isEmpty {
                    let on = items.filter { registry.isEnabled($0.id, in: store) }.count
                    // A group that has one needing a token or a permission opens by itself, so the need is not hidden.
                    let needs = items.contains { registry.isEnabled($0.id, in: store) && !$0.isAuthorized }
                    IslandSettingsDisclosure(title: category.rawValue,
                                             badge: on == 0 ? nil : "\(on) on",
                                             open: Binding(
                                                get: { openCategories.contains(category.rawValue) || needs },
                                                set: { if $0 { openCategories.insert(category.rawValue) } else { openCategories.remove(category.rawValue) } })) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, integration in
                                if index > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5).padding(.vertical, 9) }
                                card(integration)
                            }
                        }
                    }
                }
            }
        }
    }

    private var windowBody: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let extensionURL = Bundle.main.url(forResource: AppIdentity.name, withExtension: "mcpb") {
                ClaudeDesktopExtensionCard(extensionURL: extensionURL)
            }
            ForEach(IntegrationCategory.allCases, id: \.self) { category in
                let items = registry.all.filter { $0.category == category }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        OrcSectionTitle(category.rawValue).padding(.leading, 4)
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, integration in
                                if index > 0 { Divider().opacity(0.6) }
                                card(integration)
                            }
                        }
                        .modifier(OrcCard())
                    }
                }
            }
        }
    }

    @ViewBuilder private func card(_ integration: any Integration) -> some View {
        let enabled = registry.isEnabled(integration.id, in: store)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: integration.icon).frame(width: 22).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(integration.name).font(.system(size: 13, weight: .medium))
                    Text(integration.summary).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if island {
                    IslandMiniSwitch(isOn: Binding(get: { enabled }, set: { store.setIntegration(integration.id, enabled: $0) }),
                                     label: integration.name)
                } else {
                    Toggle("", isOn: Binding(get: { enabled }, set: { store.setIntegration(integration.id, enabled: $0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }
            if enabled && !integration.isAuthorized { connect(integration) }
            if enabled, let setup = integration.setup {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(setup.note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let title = setup.button, let run = setup.run {
                        Button(title) { run(); refresh += 1 }.buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            if enabled && integration.isAuthorized, case .token = integration.auth {
                Button("Disconnect") {
                    integration.disconnect()
                    store.setIntegration(integration.id, enabled: false)
                    refresh += 1
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            if let error = registry.errors[integration.id] {
                Text(error).font(.system(size: 12)).foregroundStyle(WorkspaceChrome.destructiveColor)
            }
        }
    }

    @ViewBuilder private func connect(_ integration: any Integration) -> some View {
        switch integration.auth {
        case .none:
            EmptyView()
        case .permission:
            Button("Allow access…") {
                Task {
                    do { try await integration.authorize(); registry.setError(nil, for: integration.id) }
                    catch { registry.setError("Access was not granted. Allow \(integration.name) for Chubi in System Settings → Privacy & Security.", for: integration.id) }
                    refresh += 1
                    IntegrationRunner.shared.refreshAll()
                }
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
        case .token(let help, let url, let extra):
            let busy = busyIDs.contains(integration.id)
            if let provider = integration.oauthProvider, OAuthSignIn.isConfigured {
                signIn(integration, provider: provider)
                DisclosureGroup("Use an API token instead", isExpanded: Binding(get: { tokenOpen.contains(integration.id) },
                    set: { if $0 { tokenOpen.insert(integration.id) } else { tokenOpen.remove(integration.id) } })) {
                    tokenFields(integration, help: help, url: url, extra: extra, busy: busy).padding(.top, 6)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                tokenFields(integration, help: help, url: url, extra: extra, busy: busy)
            }
        }
    }

    @ViewBuilder private func signIn(_ integration: any Integration, provider: String) -> some View {
        let waiting = oauth.waiting.contains(integration.id)
        HStack(spacing: 10) {
            Button(waiting ? "Waiting for the browser…" : "Sign in with \(integration.name)") {
                OAuthSignIn.shared.begin(integrationID: integration.id, provider: provider)
            }
            .buttonStyle(PrimaryButtonStyle(compact: true)).disabled(waiting)
            if waiting { Button("Cancel") { oauth.cancel(integration.id) }.buttonStyle(SecondaryButtonStyle()) }
        }
    }

    @ViewBuilder private func tokenFields(_ integration: any Integration, help: String, url: URL?, extra: String?, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SecureField("API token", text: Binding(get: { tokens[integration.id] ?? "" }, set: { tokens[integration.id] = $0 }))
                    .modifier(OrcInsetField())
                Button("Paste") {
                    if let text = NSPasteboard.general.string(forType: .string) { tokens[integration.id] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            HStack(spacing: 10) {
                if let extra {
                    TextField(extra, text: Binding(get: { extras[integration.id] ?? "" }, set: { extras[integration.id] = $0 }))
                        .modifier(OrcInsetField())
                }
                Button(busy ? "Connecting…" : "Connect") {
                    busyIDs.insert(integration.id)
                    Task {
                        do {
                            try await integration.connect(token: tokens[integration.id] ?? "", extra: extras[integration.id])
                            tokens[integration.id] = nil; extras[integration.id] = nil
                            registry.setError(nil, for: integration.id)
                        } catch { registry.setError(error.localizedDescription, for: integration.id) }
                        busyIDs.remove(integration.id)
                        refresh += 1
                        IntegrationRunner.shared.refreshAll()
                    }
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(busy || (tokens[integration.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                          || (extra != nil && (extras[integration.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty))
            }
            HStack(spacing: 6) {
                Text(help).font(.system(size: 12)).foregroundStyle(.secondary)
                if let url { Link("Open", destination: url).font(.system(size: 12)) }
            }
        }
    }
}

private struct ClaudeDesktopExtensionCard: View {
    let extensionURL: URL
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OrcSectionTitle("Claude Desktop").padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) {
                Label(extensionURL.lastPathComponent, systemImage: "doc")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                    .onDrag { NSItemProvider(object: extensionURL as NSURL) }
                    .accessibilityHint("Drag to the extension drop zone in Claude Desktop")
                Text("Drag this file into Claude Desktop’s extension settings.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Open in Claude…", action: openInClaude)
                        .buttonStyle(SecondaryButtonStyle())
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([extensionURL])
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                if let error {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(WorkspaceChrome.destructiveColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(OrcCard())
        }
    }

    private func openInClaude() {
        let workspace = NSWorkspace.shared
        guard let claude = workspace.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else {
            error = "Install Claude Desktop to open the extension."
            return
        }
        error = nil
        workspace.open([extensionURL], withApplicationAt: claude, configuration: .init()) { _, launchError in
            if launchError != nil {
                Task { @MainActor in error = "Couldn’t open the extension. Reveal it in Finder and drag it into Claude Desktop." }
            }
        }
    }
}
