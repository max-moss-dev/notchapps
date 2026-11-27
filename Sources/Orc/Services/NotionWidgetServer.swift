import AppKit
import Foundation
import Network

/// A tiny web server on this Mac's loopback address only (127.0.0.1), for the Notion widget: a page the user adds to Notion
/// as an Embed block. It lists the open tasks of the connected Notion database with a play button on each; a click starts
/// a timer in the notch.
///
///     GET  /notion/widget?k=<token>   the page
///     GET  /notion/tasks?k=<token>    {connected, tasks: [{id, title, due, url}], running: [{id, title, startedAt}]}
///     POST /notion/start?k=<token>    {id, title, url?, x, y}  starts a timer flying from the click (screen points)
///     POST /notion/stop?k=<token>     stops the widget's timer
///
/// The token is made once and kept in the user defaults; it stops other web pages from reading the tasks or starting timers
/// (they would have to know it). With the browser extension the page also asks the Notion tab to fly the card from the
/// task's exact row (`notion.js`); this server's own start is the fallback for the Notion app and for browsers without it.
@MainActor
final class NotionWidgetServer {
    static let shared = NotionWidgetServer()
    static let preferredPort: UInt16 = 7421

    private var listener: NWListener?
    private(set) var port: UInt16?

    private static let tokenKey = "notionWidgetToken"
    var token: String {
        if let known = UserDefaults.standard.string(forKey: Self.tokenKey), known.count >= 32 { return known }
        let made = (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        UserDefaults.standard.set(made, forKey: Self.tokenKey)
        return made
    }

    /// The address to paste into Notion's Embed block.
    var widgetURL: String { "http://127.0.0.1:\(port ?? Self.preferredPort)/notion/widget?k=\(token)" }

    private init() {}

    func start() {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Loopback only: nothing on the network can reach it.
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.preferredPort)!)
        do {
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready: self?.port = listener.port?.rawValue
                    case let .failed(error):
                        AppLog.error("Notion widget server failed: \(error.localizedDescription)", source: "integration")
                        self?.stop()
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
            port = Self.preferredPort
        } catch {
            AppLog.error("Notion widget server could not start: \(error.localizedDescription)", source: "integration")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = nil
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buffer = buffer
                if let data { buffer.append(data) }
                do {
                    if let (request, _) = try DeliveryRequest.parse(buffer, remoteHost: "127.0.0.1") {
                        Task { @MainActor in
                            let response = await self.route(request)
                            connection.send(content: response.serialized(), completion: .contentProcessed { _ in connection.cancel() })
                        }
                    } else if complete || error != nil {
                        connection.cancel()
                    } else {
                        self.receive(connection, buffer: buffer)
                    }
                } catch {
                    connection.send(content: DeliveryResponse.error("bad_request", "Malformed request", status: 400).serialized(),
                                    completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
    }

    // MARK: Routes

    private func route(_ request: DeliveryRequest) async -> DeliveryResponse {
        guard request.path.hasPrefix("/notion/") else { return .error("not_found", "Not found", status: 404) }
        // The page is public (it holds nothing); everything it reads or does needs the token.
        if request.path == "/notion/widget", request.method == "GET" {
            var response = DeliveryResponse.html(NotionWidgetPage.html)
            response.headers["Cache-Control"] = "no-store"
            return response
        }
        guard request.query["k"] == token else { return .error("forbidden", "Wrong or missing key", status: 403) }
        let timer = IntegrationRegistry.shared.integration("notion-timer") as? NotionTimerIntegration
        switch (request.method, request.path) {
        case ("GET", "/notion/tasks"):
            guard let notion = IntegrationRegistry.shared.integration("notion") as? NotionIntegration, notion.isAuthorized else {
                return .json(["connected": false, "tasks": [], "running": timer?.runningList() ?? []])
            }
            do {
                let tasks = try await notion.tasksForWidget().map { task -> [String: Any] in
                    var item: [String: Any] = ["id": task.id, "title": task.title]
                    if let due = task.due { item["due"] = due.timeIntervalSince1970 * 1000; item["hasTime"] = task.hasTime }
                    if let url = task.url { item["url"] = url.absoluteString }
                    return item
                }
                return .json(["connected": true, "tasks": tasks, "running": timer?.runningList() ?? []])
            } catch {
                return .json(["connected": true, "tasks": [], "error": error.localizedDescription, "running": timer?.runningList() ?? []])
            }
        case ("POST", "/notion/start"):
            let body = request.jsonBody
            guard let id = body["id"] as? String, let title = (body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, let timer else { return .error("bad_request", "Needs id and title", status: 400) }
            let point = (body["x"] as? NSNumber).flatMap { x in (body["y"] as? NSNumber).map { CGPoint(x: x.doubleValue, y: $0.doubleValue) } }
            timer.startFromWidget(id: id, title: String(title.prefix(200)), url: (body["url"] as? String).flatMap(URL.init(string:)), screenPoint: point)
            return .json(["ok": true])
        case ("POST", "/notion/stop"):
            timer?.stopWidgetTimer()
            return .json(["ok": true])
        default:
            return .error("not_found", "Not found", status: 404)
        }
    }
}

/// The widget's page. Self-contained; reads the key from its own address.
enum NotionWidgetPage {
    static let html = #"""
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Notion tasks</title>
    <style>
      :root { color-scheme: light dark; --fg:#37352f; --dim:#9b9a97; --line:rgba(55,53,47,.09); --hover:rgba(55,53,47,.06); --accent:#7B6CF6; }
      @media (prefers-color-scheme: dark) { :root { --fg:#e6e6e4; --dim:#7d7c78; --line:rgba(255,255,255,.09); --hover:rgba(255,255,255,.06); } }
      html,body { margin:0; background:transparent; color:var(--fg); font:14px/1.4 ui-sans-serif,-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif; }
      #list { padding:2px 0; }
      .row { display:flex; align-items:center; gap:10px; min-height:34px; padding:3px 8px; border-radius:6px; border-bottom:1px solid var(--line); }
      .row:hover { background:var(--hover); }
      .row.running { background:rgba(123,108,246,.14); box-shadow:inset 3px 0 0 var(--accent); }
      .title { flex:1; min-width:0; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
      .due { color:var(--dim); font-size:12px; flex:none; }
      .clock { flex:none; font:600 12px ui-monospace,SFMono-Regular,Menlo,monospace; color:var(--accent); font-variant-numeric:tabular-nums; }
      button { flex:none; width:26px; height:26px; border:0; border-radius:7px; background:transparent; color:var(--dim); cursor:pointer; display:flex; align-items:center; justify-content:center; padding:0; }
      button:hover { background:var(--hover); color:var(--fg); }
      .running button { color:var(--accent); }
      .note { color:var(--dim); padding:14px 8px; font-size:13px; }
    </style></head>
    <body><div id="list"><div class="note">Loading…</div></div>
    <script>
    const key = new URLSearchParams(location.search).get('k') || '';
    const PLAY = '<svg viewBox="0 0 16 16" width="14" height="14"><path d="M5 3.2v9.6a.6.6 0 0 0 .92.5l7.4-4.8a.6.6 0 0 0 0-1L5.92 2.7A.6.6 0 0 0 5 3.2z" fill="currentColor"/></svg>';
    const STOP = '<svg viewBox="0 0 16 16" width="12" height="12"><rect x="3" y="3" width="10" height="10" rx="2" fill="currentColor"/></svg>';
    let data = { tasks: [], running: [], connected: true };
    let acked = false;

    const api = (path, body) => fetch(path + '?k=' + encodeURIComponent(key), body ? { method: 'POST', body: JSON.stringify(body) } : {}).then(r => r.json());
    window.addEventListener('message', (e) => { if (e.data && e.data.__notchapps === 'widgetAck') acked = true; });

    const clock = (ms) => { const s = Math.max(0, Math.floor(ms / 1000)), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), x = s % 60, t = n => String(n).padStart(2, '0'); return h ? h + ':' + t(m) + ':' + t(x) : m + ':' + t(x); };
    const due = (t) => { if (!t.due) return ''; const d = new Date(t.due), today = new Date(); const same = d.toDateString() === today.toDateString(); return same ? (t.hasTime ? d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : 'Today') : d.toLocaleDateString([], { month: 'short', day: 'numeric' }); };
    const runningFor = (t) => data.running.find(r => r.id === t.id || r.title === t.title);

    function render() {
      const list = document.getElementById('list');
      if (!data.connected) { list.innerHTML = '<div class="note">Connect Notion in NotchApps: Settings → Integrations → Notion.</div>'; return; }
      if (data.error) { list.innerHTML = '<div class="note"></div>'; list.firstChild.textContent = data.error; return; }
      if (!data.tasks.length) { list.innerHTML = '<div class="note">No open tasks.</div>'; return; }
      list.innerHTML = '';
      for (const t of data.tasks) {
        const run = runningFor(t);
        const row = document.createElement('div'); row.className = 'row' + (run ? ' running' : ''); row.dataset.id = t.id;
        const title = document.createElement('div'); title.className = 'title'; title.textContent = t.title; title.title = t.title;
        const meta = document.createElement(run ? 'div' : 'div'); meta.className = run ? 'clock' : 'due';
        if (run) { meta.dataset.at = run.startedAt; meta.textContent = clock(Date.now() - run.startedAt); } else meta.textContent = due(t);
        const b = document.createElement('button'); b.innerHTML = run ? STOP : PLAY; b.title = run ? 'Stop the timer' : 'Start a timer in the notch';
        b.addEventListener('click', (e) => { e.preventDefault(); run ? stop() : start(t, row, e); });
        row.append(b, title, meta);
        if (t.url) title.style.cursor = 'pointer', title.addEventListener('click', () => window.open(t.url, '_blank'));
        list.appendChild(row);
      }
    }

    function start(t, row, e) {
      const r = row.getBoundingClientRect();
      acked = false;
      // With the browser extension the Notion tab flies the card from this exact row; without it the app flies it from the click.
      try { parent.postMessage({ __notchappsWidget: 'start', id: t.id, title: t.title, url: t.url || '', rect: { x: r.x, y: r.y, w: r.width, h: r.height }, inner: { w: innerWidth, h: innerHeight } }, '*'); } catch (_) {}
      setTimeout(() => { if (!acked) api('/notion/start', { id: t.id, title: t.title, url: t.url || '', x: e.screenX, y: e.screenY }).then(refresh); else setTimeout(refresh, 400); }, 350);
    }

    function stop() {
      try { parent.postMessage({ __notchappsWidget: 'stop' }, '*'); } catch (_) {}
      api('/notion/stop', {}).then(() => setTimeout(refresh, 300));
    }

    function refresh() { api('/notion/tasks').then(d => { data = d; render(); }).catch(() => { data = { connected: true, tasks: [], running: [], error: 'NotchApps is not running.' }; render(); }); }
    setInterval(() => { for (const c of document.querySelectorAll('.clock')) c.textContent = clock(Date.now() - Number(c.dataset.at)); }, 1000);
    setInterval(refresh, 5000);
    refresh();
    </script></body></html>
    """#
}
