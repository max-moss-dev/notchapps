import AppKit
import SwiftUI
import WebKit

/// An artifact page Chubi carries itself: it opens in a window of its own, and can be installed as a Chubi app.
struct LocalArtifact: Identifiable, Equatable {
    /// A Chubi app id: `claude-` and lowercase words.
    let id: String
    let name: String
    let summary: String
    let html: String
}

enum LocalArtifacts {
    static let all = [test]

    static let test = LocalArtifact(
        id: "claude-test-artifact", name: "Test artifact", summary: "A counter and stopwatch that fly a card into the notch.",
        html: """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Test artifact</title>
        <style>
          :root { color-scheme: dark; }
          * { box-sizing: border-box; }
          body { margin: 0; min-height: 100vh; display: grid; place-items: center; font: 15px -apple-system, system-ui, sans-serif;
                 color: #f4ece4; background: radial-gradient(120% 120% at 50% 0%, #4a2a22 0%, #150f0d 70%); }
          main { width: min(420px, 92vw); text-align: center; }
          h1 { font-size: 15px; letter-spacing: .08em; text-transform: uppercase; opacity: .6; margin: 0 0 18px; }
          .time { font: 600 64px ui-monospace, SF Mono, monospace; letter-spacing: -.02em; }
          .count { font-size: 120px; font-weight: 700; line-height: 1; margin: 14px 0; }
          .row { display: flex; gap: 10px; justify-content: center; margin-top: 14px; }
          button { border: 0; border-radius: 999px; padding: 11px 22px; font: inherit; font-weight: 600; color: #1b110d;
                   background: #f9b96a; cursor: pointer; }
          button.quiet { background: rgba(255,255,255,.12); color: #f4ece4; }
          button:active { transform: scale(.96); }
        </style>
        </head>
        <body>
        <main>
          <h1>Test artifact</h1>
          <div class="time" id="time">0:00.0</div>
          <div class="row"><button id="go">Start</button><button class="quiet" id="reset">Reset</button></div>
          <div class="row"><button class="quiet" id="fly">Fly to notch</button></div>
          <div class="count" id="count">0</div>
          <div class="row"><button class="quiet" id="minus">-1</button><button id="plus">+1</button></div>
        </main>
        <script>
          // Sends a card flying from the pointer into the notch. In Chubi's viewer it goes through the app;
          // in Claude it uses the Chubi connector (host:Chubi, tool fly_to_notch).
          async function fly(card) {
            try {
              const bridge = window.webkit && webkit.messageHandlers && webkit.messageHandlers.chubi;
              if (bridge) { bridge.postMessage(card); return true; }
              const mcp = window.claude && claude.use ? await claude.use('mcp') : null;
              if (!mcp) return false;
              const result = (await mcp.callTool('host:Chubi', 'fly_to_notch', card, { cache: false })).payload;
              return Boolean(result && result.played);
            } catch (e) { return false; }
          }
          let n = 0, t0 = 0, acc = 0, timer = null;
          const $ = id => document.getElementById(id);
          const draw = () => {
            const ms = acc + (timer ? Date.now() - t0 : 0);
            const s = Math.floor(ms / 1000);
            $('time').textContent = Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0') + '.' + Math.floor(ms % 1000 / 100);
          };
          $('go').onclick = () => {
            if (timer) { acc += Date.now() - t0; clearInterval(timer); timer = null; $('go').textContent = 'Start'; }
            else {
              t0 = Date.now(); timer = setInterval(draw, 100); $('go').textContent = 'Pause';
              fly({ title: 'Stopwatch started', subtitle: 'Test artifact', icon: 'stopwatch', tint: '#F9B96A' });
            }
            draw();
          };
          $('reset').onclick = () => { clearInterval(timer); timer = null; acc = 0; $('go').textContent = 'Start'; draw(); };
          $('fly').onclick = () => fly({ title: 'Hello from the artifact', subtitle: 'Count is ' + n, icon: 'sparkles', tint: '#B58CFF' });
          $('plus').onclick = () => { $('count').textContent = ++n; };
          $('minus').onclick = () => { $('count').textContent = --n; };
        </script>
        </body>
        </html>
        """)
}

/// Writes an artifact into Chubi's `ClaudeApps` folder in the format the Chubi extension for Claude uses, so it shows
/// in the launcher and Claude (Desktop or Code) can update it later with `save_chubi_app`.
enum ArtifactInstaller {
    static let marker = "<!-- chubi-name "

    static var root: URL { AppIdentity.supportFolder.appendingPathComponent(ClaudeMiniApps.directoryName, isDirectory: true) }

    static func isInstalled(_ artifact: LocalArtifact, root: URL = ArtifactInstaller.root) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(artifact.id).appendingPathComponent(ClaudeMiniApps.entryName).path)
    }

    /// The page as stored: a name line, then the html.
    static func page(_ artifact: LocalArtifact) -> String {
        "\(marker)\(Data(artifact.name.utf8).base64EncodedString()) -->\n\(artifact.html)"
    }

    @discardableResult
    static func install(_ artifact: LocalArtifact, root: URL = ArtifactInstaller.root) throws -> Bool {
        let manager = FileManager.default
        guard artifact.id.range(of: #"\Aclaude-[a-z0-9]+(?:-[a-z0-9]+)*\z"#, options: .regularExpression) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = root.appendingPathComponent(artifact.id, isDirectory: true)
        let existed = manager.fileExists(atPath: folder.path)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = Data(page(artifact).utf8)
        guard data.count <= ClaudeMiniApps.maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        let file = folder.appendingPathComponent(ClaudeMiniApps.entryName)
        try data.write(to: file, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return !existed
    }
}

/// Hands an artifact to Claude to publish as an artifact of its own (not an app in Chubi).
enum ArtifactToClaude {
    static let connector = #"{"mcp":{"servers":[{"server":"host:Chubi","tools":["fly_to_notch"]}]}}"#

    /// What Claude is asked: publish this page as an artifact, with the Chubi connector so the page can fly into the notch.
    static func prompt(_ artifact: LocalArtifact) -> String {
        """
        Publish this HTML as a Claude artifact named "\(artifact.name)". Keep the page exactly as it is. \
        When you publish, declare the capability \(connector) so the page can call the Chubi tool fly_to_notch.

        ```html
        \(artifact.html)
        ```
        """
    }

    /// A claude:// link that opens a new chat with the prompt filled in.
    static func link(_ artifact: LocalArtifact) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let text = prompt(artifact).addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "claude://claude.ai/new?q=\(text)")
    }

    /// Opens Claude on the prompt, and keeps a copy on the clipboard in case Claude opens without it.
    @MainActor @discardableResult
    static func send(_ artifact: LocalArtifact) -> Bool {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt(artifact), forType: .string)
        guard let url = link(artifact) else { return false }
        return NSWorkspace.shared.open(url)
    }
}

/// The artifact in a full-screen window, with the one button to install it.
@MainActor
final class ArtifactViewerWindow: NSObject, NSWindowDelegate {
    static let shared = ArtifactViewerWindow()
    private var window: NSWindow?

    func show(_ artifact: LocalArtifact) {
        window?.close()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = artifact.name
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: ArtifactViewerView(artifact: artifact) { [weak window] in window?.close() })
        window.center()
        self.window = window
        // Chubi has no Dock icon; it takes the regular policy while the window is open, so the window can come forward.
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.toggleFullScreen(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
}

struct ArtifactViewerView: View {
    let artifact: LocalArtifact
    let close: () -> Void
    @State private var sent = false
    @State private var problem = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(artifact.name).font(.system(size: 14, weight: .semibold))
                Text(artifact.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if !problem.isEmpty { Text(problem).font(.system(size: 12)).foregroundStyle(.red) }
                Button(action: install) {
                    Label(sent ? "Sent to Claude" : "Install in Claude",
                          systemImage: sent ? "checkmark.circle.fill" : "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .help("Opens Claude and asks it to publish this page as an artifact. A copy of the request is on your clipboard.")
                Button("Close", action: close)
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 10)
            ArtifactWebView(html: artifact.html, fly: Self.fly)
        }
    }

    @MainActor private func install() {
        if ArtifactToClaude.send(artifact) { sent = true; problem = "" } else { problem = "Claude could not be opened." }
    }
}

extension ArtifactViewerView {
    /// A card the page asks to fly into the notch; a macOS-style notice when nothing can fly.
    @MainActor static func fly(_ options: [String: Any]) {
        if ClaudeArtifactFlight.play(options: options, fallbackTitle: "Test artifact") { return }
        AppNotices.shared.post(title: options["title"] as? String ?? "Test artifact", body: options["subtitle"] as? String ?? "")
    }
}

private struct ArtifactWebView: NSViewRepresentable {
    let html: String
    let fly: @MainActor ([String: Any]) -> Void

    /// Receives `webkit.messageHandlers.chubi.postMessage(card)` from the page.
    final class Bridge: NSObject, WKScriptMessageHandler {
        let fly: @MainActor ([String: Any]) -> Void
        init(fly: @escaping @MainActor ([String: Any]) -> Void) { self.fly = fly }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let card = message.body as? [String: Any] else { return }
            Task { @MainActor in fly(card) }
        }
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(Bridge(fly: fly), name: "chubi")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
