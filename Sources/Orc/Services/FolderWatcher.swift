import Foundation

/// Calls back on the main queue whenever a folder's listing changes: files added, renamed, moved to the Trash or
/// removed in Finder. The folder is created if it is missing, so it can be watched before the first file lands.
final class FolderWatcher {
    private var source: DispatchSourceFileSystemObject?
    private let folder: URL
    private let changed: () -> Void
    private var pending: DispatchWorkItem?

    init(folder: URL, changed: @escaping () -> Void) {
        self.folder = folder
        self.changed = changed
        start()
    }

    deinit { source?.cancel() }

    private func start() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .delete, .rename, .extend],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            // The folder itself went away (moved or deleted): watch the new one at the same path.
            if source.data.contains(.delete) || source.data.contains(.rename) {
                self.source?.cancel()
                self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.start(); self.changed() }
                return
            }
            // A burst of changes (a file being written) settles into one reload.
            self.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.changed() }
            self.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }
}
