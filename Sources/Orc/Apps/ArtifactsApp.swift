import AppKit
import SwiftUI

/// The Artifacts app: Claude artifacts to open from the notch. Pinned ones sit on top as icons (and on the launcher),
/// then what is installed as an app by Claude Desktop, Chubi apps made with Claude, and the artifact links.
struct IslandArtifactsApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var artifacts = ArtifactsStore.shared

    @State private var query = ""
    @State private var adding = false
    @State private var link = ""
    @State private var name = ""
    @State private var problem = ""
    @State private var renaming: String?
    @State private var draftName = ""

    private static let colors = [Color(red: 0.98, green: 0.74, blue: 0.40), Color(red: 0.90, green: 0.40, blue: 0.30)]
    private var accent: Color { Self.colors[1] }

    private var claudeApps: [MiniAppDefinition] {
        store.allMiniApps.filter { ($0.runtimeID ?? "").hasPrefix("claude-") && $0.nativeApp == nil }
    }

    private func matches(_ text: String) -> Bool {
        query.isEmpty || text.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NativeAppHeader(title: "Artifacts", detail: "\(artifacts.saved.count + artifacts.installed.count + claudeApps.count)") {
                NativeAppButton(icon: "doc.on.clipboard", help: "Add the artifact link that is on the clipboard") { addFromClipboard() }
                NativeAppButton(icon: "plus", title: "Link", tint: nil, help: "Add an artifact by its link") {
                    withAnimation(OrcMotion.snappy) { adding.toggle(); problem = "" }
                }
            }
            if adding { form }
            if !artifacts.pinned.isEmpty { pinnedRow }
            TextField("Search", text: $query).textFieldStyle(.roundedBorder).font(.system(size: 12))
            if !problem.isEmpty {
                Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    let local = LocalArtifacts.all.filter { matches($0.name) }
                    if !local.isEmpty {
                        section("Try the viewer")
                        ForEach(local) { item in
                            ArtifactRow(icon: ArtifactIcon(title: item.name, id: item.id, image: nil, side: 28), title: item.name,
                                        detail: item.summary, pinned: false, accent: accent) {
                                service.close(store: store)
                                ArtifactViewerWindow.shared.show(item)
                            }
                        }
                    }
                    let installed = artifacts.installed.filter { matches($0.name) }
                    if !installed.isEmpty {
                        section("Installed on this Mac")
                        ForEach(installed) { app in
                            ArtifactRow(icon: ArtifactIcon(title: app.name, id: app.id, image: NSWorkspace.shared.icon(forFile: app.bundle.path), side: 28),
                                        title: app.name, detail: "App from Claude", pinned: false, accent: accent) { open(app.bundle) }
                        }
                    }
                    let chubi = claudeApps.filter { matches($0.name) }
                    if !chubi.isEmpty {
                        section("In Chubi")
                        ForEach(chubi, id: \.id) { app in
                            ArtifactRow(icon: ArtifactIcon(title: app.name, id: app.id.uuidString, image: nil, side: 28, symbol: app.icon.isEmpty ? "sparkles" : app.icon),
                                        title: app.name, detail: "Chubi app made with Claude", pinned: false, accent: accent) {
                                withAnimation(IslandMotion.swipe) { service.launch(app.id, store: store) }
                            }
                        }
                    }
                    let saved = artifacts.saved.filter { matches($0.title) }
                    section(artifacts.saved.isEmpty ? "Your artifacts" : "Your artifacts (\(saved.count))")
                    if artifacts.saved.isEmpty {
                        Text("No links yet. Paste an artifact link with +, or ask Claude to add your artifacts to Chubi.")
                            .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                    }
                    ForEach(saved) { item in
                        ArtifactRow(icon: icon(for: item, side: 28), title: item.title, detail: Self.detail(item),
                                    pinned: item.pinned == true, accent: accent) {
                            ArtifactOpener.open(item, service: service, store: store)
                        }
                        .contextMenu {
                            Button(item.pinned == true ? "Unpin" : "Pin") { artifacts.togglePin(item.id) }
                            Button("Copy link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.url, forType: .string) }
                            Button("Open in browser") { service.close(store: store); if let url = item.link { NSWorkspace.shared.open(url) } }
                            Button("Rename…") { draftName = item.title; renaming = item.id }
                            Button("Remove from list", role: .destructive) { artifacts.remove(item.id) }
                        }
                        .popover(isPresented: Binding(get: { renaming == item.id }, set: { if !$0 { renaming = nil } })) {
                            HStack {
                                TextField("Name", text: $draftName).textFieldStyle(.roundedBorder).frame(width: 160)
                                    .onSubmit { artifacts.rename(item.id, to: draftName); renaming = nil }
                                Button("Save") { artifacts.rename(item.id, to: draftName); renaming = nil }
                            }.padding(10)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
            // The file may be written by Claude while the page is open.
            while !Task.isCancelled {
                artifacts.reload()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private func icon(for item: SavedArtifact, side: CGFloat) -> ArtifactIcon {
        let image = artifacts.installedApp(named: item.title).map { NSWorkspace.shared.icon(forFile: $0.bundle.path) }
        return ArtifactIcon(title: item.title, id: item.id, image: image, side: side, symbol: item.kind == "doc" ? "doc.text.fill" : item.kind == "design" ? "paintpalette.fill" : nil)
    }

    /// Pinned artifacts as a row of icons; a press opens one, the menu unpins it.
    private var pinnedRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(artifacts.pinned) { item in
                    Button { ArtifactOpener.open(item, service: service, store: store) } label: {
                        VStack(spacing: 3) {
                            icon(for: item, side: 40)
                            Text(item.title).font(.system(size: 9.5, weight: .medium)).lineLimit(1).frame(maxWidth: 54)
                                .foregroundStyle(IslandLamp.cream.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain).focusable(false)
                    .help(item.title)
                    .contextMenu { Button("Unpin") { artifacts.togglePin(item.id) } }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("https://claude.ai/artifact/…", text: $link).textFieldStyle(.roundedBorder).font(.system(size: 12))
            HStack(spacing: 6) {
                TextField("Name (optional)", text: $name).textFieldStyle(.roundedBorder).font(.system(size: 12))
                NativeAppButton(icon: "plus", title: "Add", tint: accent, help: "Add it to the list") { add() }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.12)))
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.42)).padding(.top, 6)
    }

    private static func detail(_ item: SavedArtifact) -> String {
        guard let date = item.updated else { return "claude.ai" }
        return "Updated " + date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// The notch tucks away first, so it does not cover what opens.
    private func open(_ url: URL) {
        service.close(store: store)
        NSWorkspace.shared.open(url)
    }

    private func add() {
        if artifacts.add(link: link, title: name) {
            link = ""; name = ""; problem = ""
            withAnimation(OrcMotion.snappy) { adding = false }
        } else {
            problem = "That is not an artifact link (claude.ai/artifact/…)."
        }
    }

    private func addFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        if artifacts.add(link: text, title: nil) { problem = "" } else { problem = "The clipboard has no artifact link." }
    }
}

/// An artifact's icon: the installed app's own icon when Claude installed it as an app, else an SF Symbol or a letter
/// on a colour taken from its id (Claude gives no pictures of artifacts without a signed-in request).
struct ArtifactIcon: View {
    let title: String
    let id: String
    let image: NSImage?
    var side: CGFloat = 28
    var symbol: String?

    private var hue: Double { Double(id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360 }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.95), Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.72)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        if let symbol {
                            Image(systemName: symbol).font(.system(size: side * 0.46, weight: .semibold)).foregroundStyle(.white)
                        } else {
                            Text(String(title.first(where: { $0.isLetter || $0.isNumber }) ?? "A").uppercased())
                                .font(.system(size: side * 0.5, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        }
                    }
            }
        }
        .frame(width: side, height: side)
    }
}

struct ArtifactRow: View {
    let icon: ArtifactIcon
    let title: String
    let detail: String
    let pinned: Bool
    let accent: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(IslandLamp.cream.opacity(0.45)).lineLimit(1)
                }
                Spacer(minLength: 6)
                if pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(accent) }
                Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(IslandLamp.cream.opacity(hovering ? 0.8 : 0.25))
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.12 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { hovering = $0 }
        .help(title)
    }
}

/// A pinned artifact on the launcher, next to the apps.
struct IslandPinnedArtifactTile: View {
    let artifact: SavedArtifact
    let image: NSImage?
    let perform: () -> Void
    let unpin: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            VStack(spacing: 6) {
                ArtifactIcon(title: artifact.title, id: artifact.id, image: image, side: 32,
                             symbol: artifact.kind == "doc" ? "doc.text.fill" : artifact.kind == "design" ? "paintpalette.fill" : nil)
                    .frame(width: 38, height: 38)
                    .scaleEffect(hovering ? 1.16 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
                Text(artifact.title).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(hovering ? 1 : 0.5)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: IslandGeometry.launcherTile)
            .opacity(hovering ? 1 : 0.8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { hovering = $0 }
        .help("Open \(artifact.title) in Claude")
        .contextMenu { Button("Unpin from the launcher", action: unpin) }
    }
}
