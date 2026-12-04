import Foundation

/// Whether the Codex CLI is on this Mac and signed in. Apps that need image generation (Try-on) wait for it.
@MainActor
final class CodexService: ObservableObject {
    static let shared = CodexService()

    enum Status: Equatable {
        case unknown
        case missing
        /// Installed, but `~/.codex/auth.json` is not there: Codex was never signed in.
        case needsLogin(path: String)
        case ready(path: String, version: String)
    }

    @Published private(set) var status: Status = .unknown

    /// Codex is installed (signed in or not): enough to switch the apps on.
    var isInstalled: Bool {
        switch status {
        case .ready, .needsLogin: true
        case .unknown, .missing: false
        }
    }

    var isReady: Bool {
        if case .ready = status { return true }
        return false
    }

    var executablePath: String? {
        switch status {
        case .ready(let path, _), .needsLogin(let path): path
        case .unknown, .missing: nil
        }
    }

    /// Why an app that needs Codex is off, for its tooltip.
    static let unavailableHelp = "Only available when Codex is installed"

    nonisolated static func resolve(path: String?, version: String?, signedIn: Bool) -> Status {
        guard let path else { return .missing }
        guard signedIn else { return .needsLogin(path: path) }
        return .ready(path: path, version: version ?? "")
    }

    nonisolated static var authFile: URL {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        return home.appendingPathComponent("auth.json")
    }

    /// Looks again, off the main thread (it starts `codex --version`).
    func refresh() {
        Task.detached(priority: .utility) { [weak self] in
            let path = CLILocator.find("codex")
            let version = path.flatMap { Self.version(at: $0) }
            let signedIn = FileManager.default.fileExists(atPath: Self.authFile.path)
            let latest = Self.resolve(path: path, version: version, signedIn: signedIn)
            await MainActor.run {
                guard let self, self.status != latest else { return }
                self.status = latest
            }
        }
    }

    /// `codex --version` prints "codex-cli 0.144.5".
    nonisolated static func version(at path: String, timeout: TimeInterval = 4) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        process.environment = CLIEnvironment.build(forExecutableAtPath: path)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parseVersion(String(decoding: data, as: UTF8.self))
    }

    nonisolated static func parseVersion(_ output: String) -> String? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = text.split(separator: " ").last, last.first?.isNumber == true else { return nil }
        return String(last)
    }
}
