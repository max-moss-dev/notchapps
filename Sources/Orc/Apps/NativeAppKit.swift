import SwiftUI

/// What the bundled pages share: their controls, and how they keep their data.
struct NativeAppHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(IslandLamp.title(13)).foregroundStyle(IslandLamp.cream)
            if let detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.45)).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(height: 28)
    }
}

/// A small capsule button of a page; `tint` fills it for the page's main action.
struct NativeAppButton: View {
    var icon: String?
    var title: String?
    var tint: Color?
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10.5, weight: .bold)) }
                if let title { Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1) }
            }
            .foregroundStyle(tint == nil ? IslandLamp.cream.opacity(hovering ? 1 : 0.7) : Color.white)
            .padding(.horizontal, title == nil ? 0 : 12)
            .frame(minWidth: 26, minHeight: 26)
            .background(Capsule().fill(tint.map { $0.opacity(hovering ? 1 : 0.82) } ?? IslandLamp.warm.opacity(hovering ? 0.16 : 0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A page with nothing to show yet: its mark, one line, and the one thing to do.
struct NativeAppNotice: View {
    let icon: String
    let colors: [Color]
    let title: String
    let detail: String
    var action: String?
    var perform: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(title).font(IslandLamp.title(13)).foregroundStyle(IslandLamp.cream)
            Text(detail).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.5))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let action {
                NativeAppButton(title: action, tint: colors.last, help: action, action: perform).padding(.top, 2)
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, minHeight: 130)
    }
}

/// A page's saved data as one JSON file. A file that cannot be read is set aside, never overwritten.
struct NativeAppFile<Value: Codable> {
    let url: URL

    init(_ name: String, folder: URL = AppIdentity.supportFolder.appendingPathComponent("NativeApps", isDirectory: true)) {
        url = folder.appendingPathComponent(name)
    }

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let value = try? decoder.decode(Value.self, from: data) { return value }
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(UUID().uuidString).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        AppLog.error("\(url.lastPathComponent) could not be read and was set aside", source: "host")
        return nil
    }

    /// Readable by the user only: notes and copied text are private.
    func save(_ value: Value) {
        let manager = FileManager.default
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        do {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            try encoder.encode(value).write(to: url, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            AppLog.error("\(url.lastPathComponent) could not be saved: \(error.localizedDescription)", source: "host")
        }
    }
}
