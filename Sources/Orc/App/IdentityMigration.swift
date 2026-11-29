import AppKit
import CryptoKit
import Foundation

/// A one-time move of what this Mac holds under the app's previous identity to the Chubi one. It runs at launch, before
/// anything reads settings or creates a folder. This file and its test are the only places that name the previous
/// identity: both can be deleted once every Mac that ran the old build has started Chubi.
///
/// Nothing is deleted or overwritten. A data folder that appeared under the new name before the old data moved (a test
/// run, say) is set aside, so the real data takes its place; other leftovers merge, and where both an old and a new file
/// exist, both stay. Files of other apps that are edited (the Claude Code and Codex hook settings) are copied to
/// `<name>.pre-chubi` first.
struct IdentityMigration {
    static let oldName = "NotchApps"
    static let oldBundleID = "app.notchapps.mac"
    static let oldHostName = "app.notchapps.media"
    static let oldSourceSeed = "notchapps.integration."
    static let newSourceSeed = "chubi.integration."
    static let oldPageMarker = "<!-- notchapps-name "
    static let newPageMarker = "<!-- chubi-name "
    static let doneKey = "identityMigrationDone"
    /// The integrations that existed under the previous identity: their island sources are saved by id.
    static let integrationIDs = ["reminders", "todoist", "productive", "productive-timer", "notion", "notion-timer",
                                 "artifact-timer", "spotify", "browsermusic"]
    /// Tied to a grant macOS gave the old identity: Chubi has to ask again.
    static let defaultsLeftBehind: Set<String> = ["screenCaptureRequestGeneration"]

    struct Report {
        var done: [String] = []
        var problems: [String] = []
    }

    var home: URL
    var codexHome: URL

    private var manager: FileManager { .default }
    private var library: URL { home.appendingPathComponent("Library", isDirectory: true) }
    private var support: URL { library.appendingPathComponent("Application Support", isDirectory: true) }

    // MARK: Launch

    /// What happened at this launch, logged once the log is open (opening it creates the new log folder).
    nonisolated(unsafe) private(set) static var launchReport = Report()

    static func runAtLaunch() {
        // Only the app itself migrates: not tests, not a bare `swift run` binary.
        guard Bundle.main.bundleIdentifier == AppIdentity.bundleID else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        guard quitOldApp() else {
            // Moving the data of a running app would split it between two places.
            let alert = NSAlert()
            alert.messageText = "Quit \(oldName) first"
            alert.informativeText = "\(oldName) is still running. Quit it, then open \(AppIdentity.name) again."
            alert.runModal()
            exit(0)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let codex = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".codex", isDirectory: true)
        launchReport = IdentityMigration(home: home, codexHome: codex).run()
        if let old = defaults.persistentDomain(forName: oldBundleID) { adopt(old, into: defaults) }
        // With a problem left, the next launch tries again; every step can run twice.
        if launchReport.problems.isEmpty { defaults.set(true, forKey: doneKey) }
    }

    static func logLaunchReport() {
        for line in launchReport.done { AppLog.info(line, source: "migration") }
        for line in launchReport.problems { AppLog.warn(line, source: "migration") }
    }

    private static func quitOldApp() -> Bool {
        func running() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: oldBundleID).filter { !$0.isTerminated }
        }
        // The list only changes while the run loop turns.
        func gone(within seconds: TimeInterval) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !running().isEmpty, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            return running().isEmpty
        }
        if running().isEmpty { return true }
        running().forEach { _ = $0.terminate() }
        if gone(within: 10) { return true }
        running().forEach { _ = $0.forceTerminate() }
        return gone(within: 5)
    }

    /// Copies the old settings; a value Chubi already has wins.
    static func adopt(_ old: [String: Any], into defaults: UserDefaults) {
        for (key, value) in old where !defaultsLeftBehind.contains(key) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    // MARK: Files

    func run() -> Report {
        var report = Report()
        let oldSupport = support.appendingPathComponent(Self.oldName, isDirectory: true)
        removeSockets(in: oldSupport)
        let newSupport = support.appendingPathComponent(AppIdentity.folderName, isDirectory: true)
        if exists(oldSupport.appendingPathComponent("state.json")), exists(newSupport) { setAside(newSupport, &report) }
        merge(oldSupport, into: newSupport, &report)
        for parent in [library.appendingPathComponent("Logs"), home.appendingPathComponent("Movies"), home.appendingPathComponent("Pictures")] {
            merge(parent.appendingPathComponent(Self.oldName), into: parent.appendingPathComponent(AppIdentity.folderName), &report)
        }
        moveWebData(&report)
        rewriteSavedPaths(in: newSupport, &report)
        rewriteSourceIDs(in: newSupport, &report)
        rewritePageMarkers(in: newSupport.appendingPathComponent("ClaudeApps"), &report)
        for settings in [home.appendingPathComponent(".claude/settings.json"), codexHome.appendingPathComponent("hooks.json")] {
            rewriteHooks(settings, &report)
        }
        removeOldHostManifests(&report)
        return report
    }

    /// Whether something is at `url`, a symbolic link included.
    private func exists(_ url: URL) -> Bool { (try? manager.attributesOfItem(atPath: url.path)) != nil }

    private func isFolder(_ url: URL) -> Bool {
        (try? manager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Sockets of the app that quit; the new one makes its own.
    private func removeSockets(in folder: URL) {
        for name in ["island.sock", "media.sock"] { try? manager.removeItem(at: folder.appendingPathComponent(name)) }
    }

    private func setAside(_ folder: URL, _ report: inout Report) {
        let aside = folder.deletingLastPathComponent()
            .appendingPathComponent("\(folder.lastPathComponent).set-aside-\(Int(Date().timeIntervalSince1970))")
        do {
            try manager.moveItem(at: folder, to: aside)
            report.done.append("Set \(folder.path) aside as \(aside.lastPathComponent)")
        } catch {
            report.problems.append("Could not set aside \(folder.path): \(error.localizedDescription)")
        }
    }

    private func merge(_ old: URL, into new: URL, _ report: inout Report) {
        guard exists(old) else { return }
        do {
            if !exists(new) {
                try manager.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.moveItem(at: old, to: new)
                report.done.append("Moved \(old.path) to \(new.path)")
            } else if isFolder(old), isFolder(new) {
                for child in try manager.contentsOfDirectory(atPath: old.path) {
                    merge(old.appendingPathComponent(child), into: new.appendingPathComponent(child), &report)
                }
                if try manager.contentsOfDirectory(atPath: old.path).allSatisfy({ $0 == ".DS_Store" }) {
                    try manager.removeItem(at: old)
                }
            } else if old.lastPathComponent != ".DS_Store" {
                report.done.append("Kept \(old.path): \(new.path) already exists")
            }
        } catch {
            report.problems.append("Could not move \(old.path): \(error.localizedDescription)")
        }
    }

    /// The mini apps' local storage. WebKit's databases only move whole.
    private func moveWebData(_ report: inout Report) {
        let webKit = library.appendingPathComponent("WebKit", isDirectory: true)
        let old = webKit.appendingPathComponent(Self.oldBundleID), new = webKit.appendingPathComponent(AppIdentity.bundleID)
        guard exists(old) else { return }
        guard !exists(new) else { report.done.append("Kept \(old.path): \(new.path) already exists"); return }
        merge(old, into: new, &report)
    }

    /// Rewrites a text file in place when `change` alters it, keeping its permissions and any link that leads to it.
    private func rewrite(_ url: URL, backup: Bool = false, _ report: inout Report, _ change: (String) -> String) {
        let file = url.resolvingSymlinksInPath()
        guard let data = try? Data(contentsOf: file), data.count <= 20_000_000, let text = String(data: data, encoding: .utf8) else { return }
        let changed = change(text)
        guard changed != text else { return }
        do {
            let permissions = try manager.attributesOfItem(atPath: file.path)[.posixPermissions]
            let copy = file.appendingPathExtension("pre-chubi")
            if backup, !exists(copy) { try manager.copyItem(at: file, to: copy) }
            try Data(changed.utf8).write(to: file, options: .atomic)
            if let permissions { try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path) }
            report.done.append("Updated \(url.path)")
        } catch {
            report.problems.append("Could not update \(url.path): \(error.localizedDescription)")
        }
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Saved file paths that point into the folders that moved. JSON may write "/" as "\/", URLs a space as "%20".
    private func rewriteSavedPaths(in folder: URL, _ report: inout Report) {
        let files = manager.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let pattern = #"((?:Library\\?/Application(?: |%20)Support|Library\\?/Logs|Movies|Pictures)\\?/)"# + Self.oldName + #"(?=[\\/"]|$)"#
        for file in files where ["json", "bak", "jsonl"].contains(file.pathExtension) {
            rewrite(file, &report) { Self.replace(pattern, in: $0, with: "$1\(AppIdentity.folderName)") }
        }
    }

    static func sourceID(seed: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private func rewriteSourceIDs(in folder: URL, _ report: inout Report) {
        for name in ["state.json", "state.json.bak", "DayTracker.json"] {
            rewrite(folder.appendingPathComponent(name), &report) { text in
                Self.integrationIDs.reduce(text) { text, id in
                    let old = Self.sourceID(seed: Self.oldSourceSeed + id).uuidString
                    let new = Self.sourceID(seed: Self.newSourceSeed + id).uuidString
                    return text.replacingOccurrences(of: old, with: new)
                        .replacingOccurrences(of: old.lowercased(), with: new.lowercased())
                }
            }
        }
    }

    /// The first line of a mini app Claude installed holds its name.
    private func rewritePageMarkers(in root: URL, _ report: inout Report) {
        let files = manager.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for file in files where file.pathExtension == "html" {
            rewrite(file, &report) { text in
                guard text.hasPrefix(Self.oldPageMarker) else { return text }
                return Self.newPageMarker + text.dropFirst(Self.oldPageMarker.count)
            }
        }
    }

    /// Only the command of this app's own hook changes; every other app's hooks stay as written.
    private func rewriteHooks(_ settings: URL, _ report: inout Report) {
        let pattern = #"(Library\\?/Application Support\\?/)"# + Self.oldName + #"(\\?/bin\\?/orc-island)"#
        rewrite(settings, backup: true, &report) { Self.replace(pattern, in: $0, with: "$1\(AppIdentity.folderName)$2") }
    }

    private func removeOldHostManifests(_ report: inout Report) {
        for browser in BrowserMediaBridge.browserFolders {
            let file = support.appendingPathComponent(browser).appendingPathComponent("NativeMessagingHosts/\(Self.oldHostName).json")
            guard exists(file) else { continue }
            do {
                try manager.removeItem(at: file)
                report.done.append("Removed \(file.path)")
            } catch {
                report.problems.append("Could not remove \(file.path): \(error.localizedDescription)")
            }
        }
    }
}
