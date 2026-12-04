import AppKit
import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()
    @Published var requestedMiniAppID: UUID?
    /// Apps whose files changed on disk after their page was loaded (the chat or the editor changed them).
    /// The page is not reloaded on its own, so a change never throws away what the user is doing in it.
    @Published private(set) var staleApps: Set<UUID> = []
    @Published private(set) var reloadCounts: [UUID: Int] = [:]

    func markStale(_ id: UUID) {
        if !staleApps.contains(id) { staleApps.insert(id) }
    }

    /// Reloads one app's page, when the user asks or after an action that is meant to change what it shows (restore, discard, pull).
    func reloadPage(of app: MiniAppDefinition) {
        reloadCounts[app.id, default: 0] += 1
        staleApps.remove(app.id)
    }

    @Published private(set) var tasks: [PMTask] = []
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var activeApps: [ActiveAppSnapshot] = []
    @Published private(set) var orchestratorMemory: [TaskMemoryEntry] = []
    @Published private(set) var runtimeWebApps: [MiniAppDefinition] = [] {
        didSet { appsRevision &+= 1 }
    }
    /// Changes whenever the apps or the settings do, so lists built from them can be kept until then.
    private(set) var appsRevision = 0
    @Published private(set) var runtimeMiniAppIssues: [RuntimeMiniAppLoadIssue] = []
    @Published private(set) var runtimeMiniAppsStatus: String?
    @Published var settings: AppSettings {
        didSet {
            appsRevision &+= 1
            persist()
        }
    }


    private let persistence = PersistenceStore()
    private let activeAppsService = ActiveAppsService()
    private var activeAppsTimer: Timer?
    private var runtimeMiniAppsWatcher: DispatchSourceFileSystemObject?
    private var runtimeMiniAppsWatcherDescriptor: Int32 = -1
    private var runtimeMiniAppsReloadWorkItem: DispatchWorkItem?
    private var runtimeMiniAppsPoll: Timer?
    private var loadedClaudeFolders: [URL] = []
    /// Claude apps on their way to the Trash, by folder path: a reload meanwhile does not bring them back.
    private var appFoldersBeingDeleted: Set<String> = []

    var runtimeMiniAppsPath: String {
        appsRootURL.path
    }

    private init() {
        let loadedSettings: AppSettings
        if let state = persistence.load() {
            tasks = state.tasks.map { task in
                var recovered = task
                if recovered.status == .running || recovered.status == .blocked {
                    recovered.status = .failed
                    recovered.errorMessage = "Interrupted when \(AppIdentity.name) last quit."
                    recovered.processID = nil
                }
                recovered = Self.normalizedTaskModel(recovered)
                return recovered
            }
            messages = state.messages
            orchestratorMemory = state.orchestratorMemory ?? state.tasks.map(TaskMemoryEntry.init)
            loadedSettings = state.settings
        } else {
            loadedSettings = .defaults
            messages = [
                ChatMessage(
                    role: .assistant,
                    text: "Tell me what needs doing. I will answer quick questions in chat or queue local Codex or Claude workers."
                )
            ]
        }
        let normalizedSettings = loadedSettings.normalized
        settings = normalizedSettings
        ensureMiniAppDirectories()
        AppTrash.shared.purgeExpired()
        reloadRuntimeMiniApps(announceInChat: false)
        startRuntimeMiniAppsWatcher()
    }

    var allMiniApps: [MiniAppDefinition] {
        (settings.miniApps ?? []) + runtimeWebApps
    }

    func deleteMiniApp(_ app: MiniAppDefinition) {
        guard app.kind != "chat", app.source != .builtIn else { return }
        if let runtimeID = app.runtimeID { MiniAppBackendService.shared.stop(runtimeID: runtimeID) }
        WebSurfaceService.shared.closeAll(appID: app.id)
        var targets = [backendDataDirectory(for: app)]
        if let path = app.runtimeFolderPath { targets.append(URL(fileURLWithPath: path, isDirectory: true)) }
        AppTrash.shared.move(name: app.name, icon: app.icon, runtimeID: app.runtimeID, paths: targets)
        reloadRuntimeMiniApps(announceInChat: false)
    }

    /// Whether the user may delete the app: one made with Claude. The bundled apps can only be hidden.
    func isDeletable(_ app: MiniAppDefinition) -> Bool {
        guard ClaudeMiniApps.owns(app.runtimeID), let path = app.runtimeFolderPath else { return false }
        return URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path == claudeAppsRootURL.standardizedFileURL.path
    }

    /// Takes a Claude-made app off every list at once, then moves it and what it saved to the macOS Trash in the
    /// background, where both can be taken back. If it cannot be moved it comes back and the task throws. Nil when
    /// there is nothing to delete. `trash` is replaced in tests.
    @discardableResult
    func deleteClaudeApp(
        _ app: MiniAppDefinition,
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> Task<Void, Error>? {
        guard isDeletable(app), let path = app.runtimeFolderPath, !appFoldersBeingDeleted.contains(path) else { return nil }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let data = backendDataDirectory(for: app)
        appFoldersBeingDeleted.insert(path)
        WebSurfaceService.shared.closeAll(appID: app.id)
        IslandService.shared.end(appID: app.id, announceStop: false)
        runtimeWebApps.removeAll { $0.id == app.id }
        return Task {
            defer {
                appFoldersBeingDeleted.remove(path)
                reloadRuntimeMiniApps(announceInChat: false)
            }
            try await Task.detached(priority: .userInitiated) {
                try trash(folder)
                if FileManager.default.fileExists(atPath: data.path) { try trash(data) }
            }.value
            forgetIslandSettings(of: app)
        }
    }

    private func forgetIslandSettings(of app: MiniAppDefinition) {
        var updated = settings
        func without(_ list: [String]?) -> [String]? {
            let rest = (list ?? []).filter { $0 != app.id.uuidString && $0 != app.runtimeID }
            return rest.isEmpty ? nil : rest
        }
        updated.islandHiddenApps = without(updated.islandHiddenApps)
        updated.islandTrackedApps = without(updated.islandTrackedApps)
        updated.islandQuietApps = without(updated.islandQuietApps)
        // Installed again later, it is on the launcher again.
        updated.launcherHiddenApps = without(updated.launcherHiddenApps)
        if updated != settings { settings = updated }
    }

    /// Sends an app folder that failed to load, and its data folder, to the trash.
    func trashBrokenApp(_ issue: RuntimeMiniAppLoadIssue) {
        AppTrash.shared.move(name: issue.folderName, paths: [issue.folderURL, dataDirectoryURL(forFolder: issue.folderName)])
        reloadRuntimeMiniApps(announceInChat: false)
    }

    func miniApp(with id: UUID?) -> MiniAppDefinition? {
        guard let id else { return nil }
        return allMiniApps.first { $0.id == id }
    }

    func setIslandOpenMode(_ mode: IslandOpenMode) {
        var updated = settings
        updated.islandOpenMode = mode == .delayed ? nil : mode.rawValue
        if updated != settings { settings = updated }
    }

    func setIslandOpenDelay(_ seconds: Double) {
        var updated = settings
        let clamped = min(max(seconds, 0.1), 2)
        updated.islandOpenDelay = abs(clamped - IslandOpenMode.defaultPause) < 0.001 ? nil : clamped
        if updated != settings { settings = updated }
    }

    /// Shows or hides an app in the island; its status and island page go with it.
    /// Any app can be taken off the launcher and brought back from its "Hidden" tile.
    func canHideFromLauncher(_ app: MiniAppDefinition) -> Bool {
        app.runtimeID != nil
    }

    func isHiddenFromLauncher(_ app: MiniAppDefinition) -> Bool {
        app.runtimeID.map { (settings.launcherHiddenApps ?? []).contains($0) } ?? false
    }

    func setHiddenFromLauncher(_ app: MiniAppDefinition, hidden: Bool) {
        guard let id = app.runtimeID, !hidden || canHideFromLauncher(app) else { return }
        var updated = settings
        var ids = Set(updated.launcherHiddenApps ?? [])
        if hidden { ids.insert(id) } else { ids.remove(id) }
        updated.launcherHiddenApps = ids.isEmpty ? nil : ids.sorted()
        if updated != settings { settings = updated }
    }

    func setIslandApp(_ id: UUID, shown: Bool) {
        var updated = settings
        var hidden = Set(updated.islandHiddenApps ?? [])
        if shown { hidden.remove(id.uuidString) } else { hidden.insert(id.uuidString) }
        updated.islandHiddenApps = hidden.isEmpty ? nil : hidden.sorted()
        if updated != settings { settings = updated }
        if !shown { IslandService.shared.prune(in: self) }
    }

    func setIntegration(_ id: String, enabled: Bool) {
        var updated = settings
        var off = Set(updated.integrationsDisabled ?? [])
        var on = Set(updated.integrationsEnabled ?? [])
        if enabled { off.remove(id); on.insert(id) } else { off.insert(id); on.remove(id) }
        updated.integrationsDisabled = off.isEmpty ? nil : off.sorted()
        updated.integrationsEnabled = on.isEmpty ? nil : on.sorted()
        if updated != settings { settings = updated }
        if !enabled { IslandService.shared.end(appID: IntegrationRegistry.sourceID(for: id)) }
    }

    func setIslandHUD(_ kind: IslandHUD.Kind, on: Bool) {
        var updated = settings
        var off = Set(updated.islandHUDOff ?? [])
        if on { off.remove(kind.rawValue) } else { off.insert(kind.rawValue) }
        updated.islandHUDOff = off.isEmpty ? nil : off.sorted()
        if updated != settings { settings = updated }
    }

    func setIslandNotificationsAlsoMacOS(_ also: Bool) {
        var updated = settings
        updated.islandNotificationsAlsoMacOS = also ? true : nil
        if updated != settings { settings = updated }
    }

    func setIslandSystemNotices(_ mode: IslandSystemNoticeMode) {
        var updated = settings
        updated.islandSystemNotices = mode == .island ? nil : mode.rawValue
        if updated != settings { settings = updated }
    }

    func setIslandTracked(_ id: UUID, tracked: Bool) {
        var updated = settings
        var list = Set(updated.islandTrackedApps ?? [])
        if tracked { list.insert(id.uuidString) } else { list.remove(id.uuidString) }
        updated.islandTrackedApps = list.isEmpty ? nil : list.sorted()
        if updated != settings { settings = updated }
        SurfacePages.emit(appID: id, zone: .island, type: "track", data: ["zone": SurfaceZone.island.rawValue, "tracked": tracked])
        SurfacePages.emit(appID: id, zone: .main, type: "track", data: ["zone": SurfaceZone.island.rawValue, "tracked": tracked])
    }

    func setIslandCloseDelay(_ seconds: Double) {
        var updated = settings
        updated.islandCloseDelay = seconds == IslandService.defaultCloseDelay ? nil : seconds
        if updated != settings { settings = updated }
    }

    func setIslandAnnounceSeconds(_ seconds: Double) {
        var updated = settings
        updated.islandAnnounceSeconds = seconds == IslandService.defaultAnnounceSeconds ? nil : seconds
        if updated != settings { settings = updated }
    }

    func setIslandKeepPausedMedia(_ keep: Bool) {
        var updated = settings
        updated.islandKeepPausedMedia = keep ? nil : false
        if updated != settings { settings = updated }
    }

    /// One of the island's on/off switches that is on unless switched off (waves, sounds, hero, media, shelf).
    func setIslandSwitch(_ key: WritableKeyPath<AppSettings, Bool?>, on: Bool) {
        var updated = settings
        updated[keyPath: key] = on ? nil : false
        if updated != settings { settings = updated }
    }

    func setHotKeyEnabled(_ on: Bool) {
        var updated = settings
        updated.hotKeyEnabled = on
        if updated != settings { settings = updated; HotKeyService.shared.apply(settings) }
    }

    /// Sets a global shortcut; nil brings the default back, `.cleared` switches it off.
    func setHotKey(_ action: HotKeyAction, to combo: HotKeyCombo?) {
        var updated = settings
        var all = updated.hotKeyBindings ?? [:]
        all[action.rawValue] = combo
        updated.hotKeyBindings = all.isEmpty ? nil : all
        if updated != settings { settings = updated; HotKeyService.shared.apply(settings) }
    }

    func setIslandSeveralTimers(_ several: Bool) {
        var updated = settings
        updated.islandSeveralTimers = several ? true : nil
        if updated != settings { settings = updated }
    }

    func setIslandMiniFollowsOpened(_ follows: Bool) {
        var updated = settings
        updated.islandMiniFollowsOpened = follows ? nil : false
        if updated != settings { settings = updated }
    }

    /// Lets an app announce its processes in the island when something of it starts waiting, or keeps it quiet.
    func setIslandAnnounces(_ id: UUID, allowed: Bool) {
        var updated = settings
        var quiet = Set(updated.islandQuietApps ?? [])
        if allowed { quiet.remove(id.uuidString) } else { quiet.insert(id.uuidString) }
        updated.islandQuietApps = quiet.isEmpty ? nil : quiet.sorted()
        if updated != settings { settings = updated }
    }

    func setIslandTitleMode(_ mode: IslandTitleMode) {
        var updated = settings
        updated.islandTitleMode = mode.rawValue
        if updated != settings { settings = updated }
    }

    func setIslandDisplay(_ display: String?) {
        var updated = settings
        updated.islandDisplay = display
        if updated != settings { settings = updated }
    }

    func setIslandOffsetX(_ offset: Double) {
        var updated = settings
        updated.islandOffsetX = offset == 0 ? nil : offset
        if updated != settings { settings = updated }
    }

    // MARK: App settings

    private func settingsKey(_ app: MiniAppDefinition) -> String { app.runtimeID ?? app.id.uuidString }

    /// Every declared setting of the app with its saved value, else its default.
    func appSettingValues(_ app: MiniAppDefinition) -> [String: AppSettingValue] {
        let saved = settings.appSettingValues?[settingsKey(app)] ?? [:]
        var values: [String: AppSettingValue] = [:]
        for spec in app.runtimeWebManifest?.settings ?? [] {
            values[spec.id] = saved[spec.id].flatMap(spec.coerced) ?? spec.defaultValue
        }
        return values
    }

    /// Saves one setting (made valid for its type) and tells the app's pages. Returns false for an unknown id or a bad value.
    @discardableResult
    func setAppSetting(_ app: MiniAppDefinition, id: String, value: AppSettingValue) -> Bool {
        guard let spec = app.runtimeWebManifest?.settings?.first(where: { $0.id == id }), let valid = spec.coerced(value) else { return false }
        var updated = settings
        var all = updated.appSettingValues ?? [:]
        var mine = all[settingsKey(app)] ?? [:]
        if valid == spec.defaultValue { mine[id] = nil } else { mine[id] = valid }
        all[settingsKey(app)] = mine.isEmpty ? nil : mine
        updated.appSettingValues = all.isEmpty ? nil : all
        if updated != settings { settings = updated }
        SurfacePages.emit(appID: app.id, type: "settings", data: ["id": id, "value": valid.json])
        return true
    }

    func setIslandEnabled(_ enabled: Bool) {
        var updated = settings
        updated.islandEnabled = enabled
        if updated != settings {
            settings = updated
        }
    }

    func startActiveAppsMonitoring() {
        activeAppsTimer?.invalidate()
        refreshActiveAppsInBackground()
        activeAppsTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // The process list is read only while an app that shows it can be seen.
                let watched = self.runtimeWebApps.contains { app in
                    app.runtimeWebManifest?.permissions.contains(.activeAppsRead) == true
                        && IslandService.shared.isWatched(app.id, in: self)
                }
                if watched { self.refreshActiveAppsInBackground() }
            }
        }
    }

    func refreshActiveApps() {
        activeApps = activeAppsService.snapshots()
    }

    private var activeAppsRefreshing = false

    /// The timer's refresh: `ps` and the window list take long enough to freeze the window, so they run in the background.
    private func refreshActiveAppsInBackground() {
        guard !activeAppsRefreshing else { return }
        activeAppsRefreshing = true
        let service = activeAppsService
        let suspended = service.suspendedRootPIDs
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snapshots = service.snapshots(suspended: suspended)
            DispatchQueue.main.async {
                self?.activeApps = snapshots
                self?.activeAppsRefreshing = false
            }
        }
    }

    func resumeAllActiveApps() {
        activeAppsService.resumeAllApplications()
        refreshActiveApps()
    }

    func reloadRuntimeMiniApps(announceInChat: Bool = true) {
        ensureMiniAppDirectories()

        let reservedIDs = Self.reservedRuntimeIDs

        var loadedWebApps: [MiniAppDefinition] = []
        var issues: [RuntimeMiniAppLoadIssue] = []
        var seenIDs = Set<String>()

        loadedClaudeFolders = Self.miniAppFolders(in: claudeAppsRootURL, allowSymlinks: false)
        let appFolders = Self.miniAppFolders(in: appsRootURL).map { ($0, false) }
            + loadedClaudeFolders.filter { !appFoldersBeingDeleted.contains($0.path) }.map { ($0, true) }
        for (folderURL, fromClaude) in appFolders {
            let manifestURL = folderURL.appendingPathComponent("manifest.json")
            do {
                guard fromClaude || FileManager.default.fileExists(atPath: manifestURL.path) else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Missing manifest.json",
                        folderURL: folderURL
                    ))
                    continue
                }

                let manifest = try fromClaude
                    ? ClaudeMiniApps.manifest(in: folderURL)
                    : runtimeJSONDecoder().decode(RuntimeWebAppManifest.self, from: Data(contentsOf: manifestURL))
                let runtimeID = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let entryPath = manifest.entry.trimmingCharacters(in: .whitespacesAndNewlines)
                let entryURL = folderURL.appendingPathComponent(entryPath.isEmpty ? "index.html" : entryPath)

                guard manifest.schemaVersion == 1 else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Unsupported web app schemaVersion \(manifest.schemaVersion).",
                        folderURL: folderURL
                    ))
                    continue
                }

                guard !runtimeID.isEmpty else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Web app manifest id must not be empty.",
                        folderURL: folderURL
                    ))
                    continue
                }

                guard !reservedIDs.contains(runtimeID), fromClaude || !ClaudeMiniApps.owns(runtimeID) else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Web runtime app id '\(runtimeID)' conflicts with a built-in app.",
                        folderURL: folderURL
                    ))
                    continue
                }

                guard seenIDs.insert(runtimeID).inserted else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Duplicate dynamic app id '\(runtimeID)'.",
                        folderURL: folderURL
                    ))
                    continue
                }

                guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Web app manifest name must not be empty.",
                        folderURL: folderURL
                    ))
                    continue
                }

                guard FileManager.default.fileExists(atPath: entryURL.path) else {
                    issues.append(RuntimeMiniAppLoadIssue(
                        folderName: folderURL.lastPathComponent,
                        message: "Missing entry file '\(entryURL.lastPathComponent)'.",
                        folderURL: folderURL
                    ))
                    continue
                }

                loadedWebApps.append(MiniAppDefinition(
                    id: Self.runtimeMiniAppUUID(for: runtimeID),
                    kind: manifest.kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "runtimeWeb" : manifest.kind,
                    name: manifest.name,
                    details: manifest.details,
                    source: .runtimeWeb,
                    icon: manifest.icon,
                    promptTemplate: "",
                    worker: settings.taskWorker ?? settings.preferredWorker,
                    model: "",
                    provider: "",
                    projectPath: manifest.projectPath,
                    runtimeID: runtimeID,
                    runtimeWebManifest: manifest,
                    runtimeFolderPath: folderURL.path,
                    runtimeVersionToken: runtimeFolderVersionToken(at: folderURL)
                ))
            } catch {
                issues.append(RuntimeMiniAppLoadIssue(
                    folderName: folderURL.lastPathComponent,
                    message: error.localizedDescription,
                    folderURL: folderURL
                ))
            }
        }

        runtimeWebApps = loadedWebApps
        runtimeMiniAppIssues = issues
        runtimeMiniAppsStatus = runtimeMiniAppsSummary(appsCount: loadedWebApps.count, issuesCount: issues.count)

        if announceInChat, let runtimeMiniAppsStatus {
            messages.append(ChatMessage(role: .system, text: runtimeMiniAppsStatus))
            persist()
        }
    }

    private nonisolated static func miniAppFolders(in root: URL, allowSymlinks: Bool = true) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter {
            guard let values = try? $0.resourceValues(forKeys: keys) else { return false }
            return values.isDirectory == true && (allowSymlinks || values.isSymbolicLink != true)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func performRuntimeWebBridgeCall(
        method: String,
        params: [String: Any],
        miniApp: MiniAppDefinition
    ) throws -> [String: Any] {
        guard let manifest = miniApp.runtimeWebManifest else {
            throw RuntimeWebBridgeError.appUnavailable
        }

        switch method {
        case "getCapabilities":
            return runtimeWebSuccessPayload(message: "Native capabilities", extra: ["permissions": manifest.permissions.map(\.rawValue)])
        case "getLargeContainerUsage", "getContainerUsage", "getContainerDiskUsage", "performContainerAction":
            try ensureRuntimeWebPermission(.containerTools, in: manifest)
            return runtimeWebSuccessPayload(message: "Container capability authorized")
        case "getCPUUsage":
            try ensureRuntimeWebPermission(.activeAppsRead, in: manifest)
            return runtimeWebSuccessPayload(message: "Live CPU usage", extra: try CPUSnapshotService.snapshot())
        case "getStorageUsage", "scanStorageFolders":
            try ensureRuntimeWebPermission(.storageRead, in: manifest)
            return runtimeWebSuccessPayload(message: "Live SSD storage", extra: try StorageSnapshotService.snapshot())
        case "getMemoryUsage":
            try ensureRuntimeWebPermission(.activeAppsRead, in: manifest)
            return runtimeWebSuccessPayload(message: "Live macOS memory", extra: try MemorySnapshotService.snapshot())
        case "getActiveApps":
            try ensureRuntimeWebPermission(.activeAppsRead, in: manifest)
            if params["refresh"] as? Bool == true { refreshActiveApps() }
            return runtimeWebSuccessPayload(message: "Live macOS applications", extra: ["apps": activeApps.map { app -> [String: Any] in
                ["id": app.processID, "pid": app.processID, "name": app.name,
                 "bundleIdentifier": app.bundleIdentifier ?? "", "memoryMB": app.residentMemoryMB as Any? ?? NSNull(),
                 "cpuPercent": app.cpuPercent as Any? ?? NSNull(), "isSuspended": app.isSuspended,
                 "isActive": app.isActive, "isHost": app.processID == ProcessInfo.processInfo.processIdentifier, "windowCount": app.windowCount, "helperProcessCount": app.helperProcessCount]
            }])
        case "getAppIcon":
            try ensureRuntimeWebPermission(.activeAppsRead, in: manifest)
            guard let url = AppIconService.dataURL(pid: params["pid"] as? Int, bundleIdentifier: params["bundleIdentifier"] as? String,
                                                   path: params["path"] as? String, size: params["size"] as? Int ?? 64) else {
                return runtimeWebSuccessPayload(message: "No icon for this app", extra: ["dataURL": NSNull()])
            }
            return runtimeWebSuccessPayload(message: "App icon", extra: ["dataURL": url])
        case "performActiveAppAction":
            try ensureRuntimeWebPermission(.activeAppsControl, in: manifest)
            guard let pid = params["pid"] as? Int, let app = activeApps.first(where: { Int($0.processID) == pid }),
                  let action = params["action"] as? String else { throw RuntimeWebBridgeError.invalidParameters("Choose a running app and action") }
            if app.processID == ProcessInfo.processInfo.processIdentifier && ["pause", "quit"].contains(action) {
                throw RuntimeWebBridgeError.invalidParameters("\(AppIdentity.name) cannot pause or quit itself from a miniapp")
            }
            switch action {
            case "pause": _ = try activeAppsService.suspendApplication(rootPID: app.processID)
            case "resume": try activeAppsService.resumeApplication(rootPID: app.processID)
            case "quit": try activeAppsService.closeApplication(rootPID: app.processID)
            case "activate": NSRunningApplication(processIdentifier: app.processID)?.activate(options: [])
            default: throw RuntimeWebBridgeError.invalidParameters("Unknown action")
            }
            refreshActiveApps()
            return runtimeWebSuccessPayload(message: "App action completed")
        case "getAppState":
            return runtimeWebSuccessPayload(message: "App state", extra: ["values": loadRuntimeMiniAppState(for: miniApp)])
        case "setAppState":
            guard let values = params["values"] as? [String: String],
                  let data = try? JSONEncoder().encode(values), data.count <= 1_000_000 else {
                throw RuntimeWebBridgeError.invalidParameters("App state must be string values up to 1 MB")
            }
            saveRuntimeMiniAppState(values, for: miniApp)
            return runtimeWebSuccessPayload(message: "App state saved")
        case "readDataFile":
            // A JSON file the app (or an older version of it) left in its own data folder, such as Notes' notes.json.
            guard let name = params["name"] as? String, name.hasSuffix(".json"), !name.contains("/"), !name.hasPrefix(".") else {
                throw RuntimeWebBridgeError.invalidParameters("Give the name of a .json file in the app's data folder")
            }
            let url = backendDataDirectory(for: miniApp).appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), data.count <= 20_000_000 else {
                return runtimeWebSuccessPayload(message: "No such file", extra: ["text": NSNull()])
            }
            return runtimeWebSuccessPayload(message: "Data file", extra: ["text": String(decoding: data, as: UTF8.self)])
        case "copyToClipboard":
            try ensureRuntimeWebPermission(.clipboard, in: manifest)
            let text = (params["text"] as? String ?? "")
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return runtimeWebSuccessPayload(message: "Copied to clipboard.")
        case "notify":
            try ensureRuntimeWebPermission(.notifications, in: manifest)
            let title = params["title"] as? String ?? ""
            let body = params["body"] as? String ?? ""
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RuntimeWebBridgeError.invalidParameters("Missing title or body")
            }
            guard AppNotices.shared.post(title: title, body: body, appID: miniApp.id, appName: miniApp.name, fromApp: true) else {
                throw RuntimeWebBridgeError.invalidParameters("Too many notifications; wait a moment.")
            }
            return runtimeWebSuccessPayload(message: "Notification shown.")
        case "openURL":
            try ensureRuntimeWebPermission(.openURL, in: manifest)
            guard let rawURL = params["url"] as? String,
                  let url = URL(string: rawURL),
                  !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                throw RuntimeWebBridgeError.invalidParameters("Missing valid url")
            }
            NSWorkspace.shared.open(url)
            return runtimeWebSuccessPayload(message: "Opened URL.", extra: ["url": url.absoluteString])
        case "reloadApps":
            try ensureRuntimeWebPermission(.reloadApps, in: manifest)
            reloadRuntimeMiniApps(announceInChat: false)
            return runtimeWebSuccessPayload(message: "Reloaded dynamic apps.")
        default:
            throw RuntimeWebBridgeError.unsupportedMethod(method)
        }
    }

    private func appStateURL(for miniApp: MiniAppDefinition) -> URL? {
        guard miniApp.runtimeFolderPath != nil else { return nil }
        return backendDataDirectory(for: miniApp).appendingPathComponent("state.json")
    }

    private func loadRuntimeMiniAppState(for miniApp: MiniAppDefinition) -> [String: String] {
        guard let url = appStateURL(for: miniApp), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? runtimeJSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private func saveRuntimeMiniAppState(_ state: [String: String], for miniApp: MiniAppDefinition) {
        guard let url = appStateURL(for: miniApp) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try runtimeJSONEncoder().encode(state).write(to: url, options: [.atomic])
        } catch {
            messages.append(ChatMessage(role: .system, text: "Could not save app state: \(error.localizedDescription)"))
            persist()
        }
    }

    private struct PreparedSubmission {
        var cleanInput: String
        var taskInput: String
        var explicitProjectPath: String?
        var projectReason: String?
    }

    static let reservedRuntimeIDs: Set<String> = ["chat"]

    private var orcFolderURL: URL {
        persistence.stateURL.deletingLastPathComponent()
    }

    /// The apps Chubi ships: `Contents/Resources/Apps/<folder>` in the bundle, read only. Each app is an island page
    /// with its own manifest; the source lives in the repo's `Apps/` folder (see docs/apps.md).
    /// `CHUBI_APPS_DIR` points at another bundled-app source while developing.
    var appsRootURL: URL {
        if let override = Self.appsDirectoryOverride { return override }
        return (Bundle.main.resourceURL ?? URL(fileURLWithPath: Bundle.main.bundlePath))
            .appendingPathComponent("Apps", isDirectory: true)
    }

    private var claudeAppsRootURL: URL {
        orcFolderURL.appendingPathComponent(ClaudeMiniApps.directoryName, isDirectory: true)
    }

    nonisolated static var appsDirectoryOverride: URL? {
        guard let path = ProcessInfo.processInfo.environment["CHUBI_APPS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// TestResults/<folder>: screenshots and the last report of an app's tests, never in git.
    var testResultsRootURL: URL {
        orcFolderURL.appendingPathComponent("TestResults", isDirectory: true)
    }

    /// Data/<folder>: runtime data of an app (ORC_APP_DATA), never in git.
    private var dataRootURL: URL {
        orcFolderURL.appendingPathComponent("Data", isDirectory: true)
    }

    func dataDirectoryURL(forFolder folder: String) -> URL {
        dataRootURL.appendingPathComponent(folder, isDirectory: true)
    }

    func backendDataDirectory(for app: MiniAppDefinition) -> URL {
        let folder = app.runtimeFolderPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? app.runtimeID ?? app.id.uuidString
        return dataDirectoryURL(forFolder: folder)
    }

    /// The apps themselves are read only; only their data folders are created.
    private func ensureMiniAppDirectories() {
        do {
            try FileManager.default.createDirectory(at: dataRootURL, withIntermediateDirectories: true)
        } catch {
            NSLog("Failed to create the apps data directory: \(error.localizedDescription)")
        }
    }

    private func startRuntimeMiniAppsWatcher() {
        stopRuntimeMiniAppsWatcher()
        startRuntimeFilesPoll()
        // Only the bundled source needs a filesystem watcher in development.
        guard Self.appsDirectoryOverride != nil else { return }

        let descriptor = open(appsRootURL.path, O_EVTONLY)
        guard descriptor >= 0 else {
            NSLog("Failed to watch the apps directory")
            return
        }

        runtimeMiniAppsWatcherDescriptor = descriptor
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .extend, .attrib, .link, .revoke],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scheduleRuntimeMiniAppsReload()
            }
        }

        source.setCancelHandler { [descriptor] in
            close(descriptor)
        }

        runtimeMiniAppsWatcher = source
        source.resume()
    }

    /// Detect installed Claude apps and changes inside existing app folders.
    private func startRuntimeFilesPoll() {
        runtimeMiniAppsPoll?.invalidate()
        let claudeRoot = claudeAppsRootURL
        let developing = Self.appsDirectoryOverride != nil
        runtimeMiniAppsPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if Self.miniAppFolders(in: claudeRoot, allowSymlinks: false) != self.loadedClaudeFolders {
                    self.reloadRuntimeMiniApps(announceInChat: false)
                    return
                }
                let known = self.runtimeWebApps.filter { developing || ClaudeMiniApps.owns($0.runtimeID) }
                    .compactMap { app in app.runtimeFolderPath.map { ($0, app.runtimeVersionToken ?? "") } }
                let changed = await Task.detached(priority: .utility) {
                    known.contains { Self.folderVersionToken(at: URL(fileURLWithPath: $0.0, isDirectory: true)) != $0.1 }
                }.value
                if changed { self.reloadRuntimeMiniApps(announceInChat: false) }
            }
        }
    }

    private func stopRuntimeMiniAppsWatcher() {
        runtimeMiniAppsPoll?.invalidate()
        runtimeMiniAppsPoll = nil
        runtimeMiniAppsReloadWorkItem?.cancel()
        runtimeMiniAppsReloadWorkItem = nil
        runtimeMiniAppsWatcher?.cancel()
        runtimeMiniAppsWatcher = nil
        runtimeMiniAppsWatcherDescriptor = -1
    }

    private func scheduleRuntimeMiniAppsReload() {
        runtimeMiniAppsReloadWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.reloadRuntimeMiniApps(announceInChat: false)
            }
        }

        runtimeMiniAppsReloadWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    private func ensureRuntimeWebPermission(
        _ permission: RuntimeWebAppPermission,
        in manifest: RuntimeWebAppManifest
    ) throws {
        guard manifest.permissions.contains(permission) else {
            throw RuntimeWebBridgeError.permissionDenied(permission.rawValue)
        }
    }

    private func runtimeWebSuccessPayload(
        status: String = "success",
        message: String,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "ok": true,
            "status": status,
            "message": message
        ]
        for (key, value) in extra {
            payload[key] = value
        }
        return payload
    }

    private func runtimeWebAppStableID(for miniApp: MiniAppDefinition) -> String {
        miniApp.runtimeWebManifest?.id ?? miniApp.runtimeID ?? miniApp.id.uuidString
    }

    private func runtimeWebWorkingDirectory(
        from params: [String: Any],
        miniApp: MiniAppDefinition
    ) throws -> String? {
        let requestedValue = (params["workingDirectory"] as? String)
            ?? (params["projectPath"] as? String)
            ?? {
                let value = miniApp.projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? settings.selectedProjectPath : value
            }()
            ?? ""
        let requested = requestedValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !requested.isEmpty else { return nil }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: requested, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw RuntimeWebBridgeError.invalidParameters("Working directory not found")
        }
        return requested
    }

    private func runtimeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func runtimeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func runtimeMiniAppsSummary(appsCount: Int, issuesCount: Int) -> String {
        let summary = "Reloaded \(appsCount) app\(appsCount == 1 ? "" : "s")."
        if issuesCount > 0 {
            return "\(summary) Found \(issuesCount) issue\(issuesCount == 1 ? "" : "s")."
        }
        return summary
    }

    private func runtimeFolderVersionToken(at folderURL: URL) -> String {
        Self.folderVersionToken(at: folderURL)
    }

    /// Changes whenever a visible file of the app is added, removed, resized or modified (to the sub-second), so a change is never missed
    /// because it landed in the same second as the last one or removed a file.
    nonisolated static func folderVersionToken(at folderURL: URL) -> String {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return UUID().uuidString }
        var latest = Date.distantPast
        var count = 0
        var bytes = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
            count += 1
            bytes += values.fileSize ?? 0
            if let modified = values.contentModificationDate, modified > latest { latest = modified }
        }
        if let modified = (try? folderURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, modified > latest {
            latest = modified
        }
        return latest == .distantPast ? UUID().uuidString : "\(latest.timeIntervalSince1970)-\(count)-\(bytes)"
    }

        private static func runtimeMiniAppUUID(for runtimeID: String) -> UUID {
                let digest = Array(SHA256.hash(data: Data("orc-runtime-mini-app:\(runtimeID)".utf8)).prefix(16))
                let bytes: [UInt8] = [
                        digest[0], digest[1], digest[2], digest[3],
                        digest[4], digest[5],
                        (digest[6] & 0x0F) | 0x40,
                        digest[7],
                        (digest[8] & 0x3F) | 0x80,
                        digest[9],
                        digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
                ]

                return UUID(uuid: (
                        bytes[0], bytes[1], bytes[2], bytes[3],
                        bytes[4], bytes[5], bytes[6], bytes[7],
                        bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
                ))
        }

    private static func normalizedTaskModel(_ task: PMTask) -> PMTask {
        var copy = task
        switch copy.worker {
        case .codex:
            if copy.model.lowercased().hasPrefix("gemini-") {
                copy.model = AppSettings.defaultCodexModel
            }
            if copy.provider.lowercased() == "google" {
                copy.provider = "OpenAI"
            }
        case .claude:
            copy.provider = copy.provider.isEmpty ? "Anthropic" : copy.provider
        case .antigravity:
            copy.provider = copy.provider.isEmpty ? "Google" : copy.provider
        }
        return copy
    }

    private func persist() {
        persistence.save(PersistedState(
            tasks: tasks,
            messages: messages,
            settings: settings,
            orchestratorMemory: orchestratorMemory
        ))
    }

}

private struct RuntimeTerminalSessionSnapshot {
    var id: UUID
    var runtimeAppID: String
    var command: String
    var workingDirectory: String?
    var createdAt: Date
    var updatedAt: Date
    var processID: Int32?
    var isRunning: Bool
    var exitCode: Int32?
    var output: String
    var errorMessage: String?
}

enum RuntimeWebBridgeError: LocalizedError {
    case appUnavailable
    case permissionDenied(String)
    case invalidParameters(String)
    case unsupportedMethod(String)

    var errorDescription: String? {
        switch self {
        case .appUnavailable:
            return "Runtime web app is unavailable."
        case .permissionDenied(let permission):
            return "Permission denied: \(permission)"
        case .invalidParameters(let message):
            return "Invalid parameters: \(message)"
        case .unsupportedMethod(let method):
            return "Unsupported bridge method: \(method)"
        }
    }
}

// MARK: Delivery

extension AppStore {
    /// Changes whenever any file of the app changes; devices reload on a new value.
    func deliveryVersion(for app: MiniAppDefinition) -> String {
        guard let path = app.runtimeFolderPath else { return "" }
        let token = runtimeFolderVersionToken(at: URL(fileURLWithPath: path, isDirectory: true))
        return String(token.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" })
    }

    /// Rewrites the app's manifest.json with new delivery targets and reloads apps.
    func setDeliveryTargets(_ targets: [DeliveryTarget], for app: MiniAppDefinition) throws {
        guard let path = app.runtimeFolderPath else { throw RuntimeWebBridgeError.appUnavailable }
        let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("manifest.json")
        var manifest = try runtimeJSONDecoder().decode(RuntimeWebAppManifest.self, from: Data(contentsOf: url))
        manifest.targets = DeliveryTarget.normalized(targets.map(\.rawValue))
        try runtimeJSONEncoder().encode(manifest).write(to: url, options: .atomic)
        reloadRuntimeMiniApps(announceInChat: false)
    }
}
