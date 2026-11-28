import Foundation

/// Who this app is on disk and to macOS. Chubi (Чубі) was called NotchApps and started as a copy of Orc; nothing here
/// may point at Orc's folders, or both apps would share data, logs and the island socket.
///
/// Only the name changed with the rename. The bundle ID, the data and log folders, the `notchapps://` links and the
/// other identifiers that say "notchapps" stay: macOS permissions, the user's data and published Artifacts hang on them.
enum AppIdentity {
    static let name = "Chubi"
    static let bundleID = "app.notchapps.mac"
    /// Folder name under ~/Library/Application Support and ~/Library/Logs.
    static let folderName = "NotchApps"

    static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static var logsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(folderName)", isDirectory: true)
    }
}
