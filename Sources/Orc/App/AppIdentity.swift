import Foundation

/// Who this app is on disk and to macOS. Chubi (Чубі) started as a copy of Orc; nothing here may point at Orc's folders,
/// or both apps would share data, logs and the island socket.
enum AppIdentity {
    static let name = "Chubi"
    static let bundleID = "app.chubi.mac"
    /// Folder name under ~/Library/Application Support and ~/Library/Logs, and in Movies and Pictures.
    static let folderName = "Chubi"

    static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static var logsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(folderName)", isDirectory: true)
    }
}
