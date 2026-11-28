import Foundation

/// What Claude artifacts and miniapps ask of the app: shared state and flights. Miniapp pages come through
/// `RuntimeBridgeDispatcher`, the Claude Desktop extension through the island socket (claude-desktop/server/notch.js).
/// See docs/claude-artifacts.md. The store and the screen are passed in, so tests run it without either.
@MainActor
struct ClaudeNotchBridge {
    /// An installed Claude miniapp: its name, its data folder, and how its open pages hear about a change.
    struct App {
        /// The miniapp in the island, so a flight can wait for what it publishes.
        var id: UUID? = nil
        var name: String
        var folder: URL
        var changed: @MainActor ([String: Any]) -> Void
    }

    /// The installed Claude miniapp with this ID.
    var app: @MainActor (String) -> App?
    /// Plays a flight, for one miniapp or none; false when nothing flew.
    var fly: @MainActor (_ options: [String: Any], _ fallbackTitle: String, _ appID: UUID?) -> Bool

    static func live(store: AppStore) -> ClaudeNotchBridge {
        ClaudeNotchBridge(
            app: { id in
                guard ClaudeMiniApps.owns(id), let found = store.runtimeWebApps.first(where: { $0.runtimeID == id }) else { return nil }
                return live(app: found, store: store)
            },
            fly: { ClaudeArtifactFlight.play(options: $0, fallbackTitle: $1, appID: $2) })
    }

    static func live(app: MiniAppDefinition, store: AppStore) -> App {
        App(id: app.id, name: app.name, folder: store.backendDataDirectory(for: app),
            changed: { SurfacePages.emit(appID: app.id, type: "artifactSync", data: $0) })
    }

    /// `artifactSyncRead`, `artifactSyncWrite` and `artifactFlight` for one miniapp.
    func call(_ method: String, params: [String: Any], app: App) throws -> [String: Any] {
        switch method {
        case "artifactSyncRead":
            return try ClaudeMiniApps.readSync(in: app.folder)
        case "artifactFlight":
            return ["played": fly(params, app.name, app.id)]
        case "artifactSyncWrite":
            guard let state = params["state"] as? [String: Any] else {
                throw RuntimeBridgeDispatcher.BridgeError(code: "invalid_parameters", message: "Send a JSON object")
            }
            var result = try ClaudeMiniApps.writeSync(state, in: app.folder, expectedRevision: params["expectedRevision"] as? String)
            if result["applied"] as? Bool == true {
                // Only a flight the page asked for, and only with the write that changed something: a repeated write
                // (a retry after a lost reply) does not fly twice. It takes off before the pages hear of the change, so
                // that what they publish in answer waits for the card to land.
                let written = result
                if let options = params["flight"] as? [String: Any] { result["played"] = fly(options, app.name, app.id) }
                app.changed(written)
            }
            return result
        default:
            throw RuntimeBridgeDispatcher.BridgeError(code: "unsupported", message: "Unknown method \(method)")
        }
    }

    /// The reply line for a message of the Claude Desktop extension; nil for any other message. Claude asks the user
    /// before an artifact may use the extension, so these need no island source of their own.
    func reply(to message: [String: Any]) -> String? {
        let params = message["params"] as? [String: Any] ?? [:]
        switch message["op"] as? String {
        case "notch-flight":
            return IslandIngress.reply(["result": ["played": fly(params, "Claude", nil)]])
        case "notch-app":
            // A flight without a miniapp is `notch-flight`; here only the shared state.
            guard let id = message["id"] as? String, let method = message["method"] as? String,
                  ["artifactSyncRead", "artifactSyncWrite"].contains(method), let target = app(id) else {
                return IslandIngress.reply(error: "Unknown Claude miniapp or operation")
            }
            do { return IslandIngress.reply(["result": try call(method, params: params, app: target)]) }
            catch { return IslandIngress.reply(error: error.localizedDescription) }
        default:
            return nil
        }
    }
}
