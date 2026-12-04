import Foundation

/// A running `codex exec`, so a job can be cancelled from the page.
final class CodexRun: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelledFlag = false
    private var timedOutFlag = false

    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelledFlag }
    var timedOut: Bool { lock.lock(); defer { lock.unlock() }; return timedOutFlag }

    func attach(_ process: Process) {
        lock.lock(); self.process = process; let stop = cancelledFlag; lock.unlock()
        if stop { process.terminate() }
    }

    func cancel() {
        lock.lock(); cancelledFlag = true; let process = process; lock.unlock()
        process?.terminate()
    }

    func timeout() {
        lock.lock(); timedOutFlag = true; let process = process; lock.unlock()
        process?.terminate()
    }
}

struct TryOnJob: Sendable {
    let codex: String
    /// Holds the two inputs; Codex runs here and writes `result.png` here.
    let folder: URL
    /// The pictures attached (none when the picture is made from words alone).
    let images: [URL]
    let prompt: String
    let run: CodexRun
}

enum TryOnError: LocalizedError, Equatable {
    case noCodex
    case cancelled
    case timedOut
    case failed(String)
    case noImage
    case unreadable

    var errorDescription: String? {
        switch self {
        case .noCodex: "Codex is not installed."
        case .cancelled: "Cancelled."
        case .timedOut: "Codex took too long."
        case .failed(let message): message
        case .noImage: "Codex did not make a picture."
        case .unreadable: "That is not a picture Chubi can read."
        }
    }
}

/// Image generation through the Codex CLI: `codex exec` with the two pictures attached, the prompt on stdin.
enum CodexImageRunner {
    static let defaultModel = "gpt-5.6-sol"
    static var model: String { UserDefaults.standard.string(forKey: "tryOnCodexModel") ?? defaultModel }
    static let timeout: TimeInterval = 600

    static let wearPrompt = """
    Use the image generation tool. Image 1 is the character (a person or a creature). Image 2 is a product: clothes or \
    an accessory. Make one new picture of exactly the same character, with the same face, body, pose, art style and \
    background, now wearing the product from image 2 (or holding it, if it cannot be worn). Keep the product's colour, \
    print and shape accurate. Save the final picture as result.png in the current folder. Reply with only the file name.
    """

    static func characterPrompt(_ description: String) -> String {
        """
        Use the image generation tool. Make one picture of a person or character, the whole figure standing, facing \
        the camera, on a plain light background, as described: \(description). Realistic unless the description asks for \
        another style. Save the final picture as result.png in the current folder. Reply with only the file name.
        """
    }

    static func productPrompt(_ description: String) -> String {
        """
        Use the image generation tool. Make one product photo of the item described: \(description). The item alone, \
        centred, on a plain white background, no person. Save the final picture as result.png in the current folder. \
        Reply with only the file name.
        """
    }

    static func arguments(job: TryOnJob, model: String = model) -> [String] {
        ["exec", "--skip-git-repo-check", "-m", model, "-s", "workspace-write", "-C", job.folder.path]
            + job.images.flatMap { ["-i", $0.lastPathComponent] } + ["--json", "-"]
    }

    static func generate(_ job: TryOnJob) async throws -> URL {
        let manager = FileManager.default
        let log = job.folder.appendingPathComponent("run.log")
        manager.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: job.codex)
        process.arguments = arguments(job: job)
        process.currentDirectoryURL = job.folder
        process.environment = CLIEnvironment.build(forExecutableAtPath: job.codex)
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        let started = Date()
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error); return }
            job.run.attach(process)
            input.fileHandleForWriting.write(Data(job.prompt.utf8))
            try? input.fileHandleForWriting.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { job.run.timeout() } }
        }
        if job.run.cancelled { throw TryOnError.cancelled }
        if job.run.timedOut { throw TryOnError.timedOut }
        if let found = findResult(in: job.folder, since: started) { return found }
        if status != 0 { throw TryOnError.failed(failureMessage(from: log)) }
        throw TryOnError.noImage
    }

    /// `result.png` as asked; otherwise the newest new picture in the job folder or in Codex's own image folder.
    static func findResult(in folder: URL, since: Date, codexHome: URL? = nil) -> URL? {
        let manager = FileManager.default
        let exact = folder.appendingPathComponent("result.png")
        if manager.fileExists(atPath: exact.path) { return exact }
        let skip: Set<String> = ["character", "product"]  // the inputs
        func newest(in directory: URL, deep: Bool) -> URL? {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
            let entries: [URL]
            if deep {
                entries = (manager.enumerator(at: directory, includingPropertiesForKeys: keys)?.compactMap { $0 as? URL }) ?? []
            } else {
                entries = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
            }
            return entries
                .filter { ["png", "jpg", "jpeg", "webp"].contains($0.pathExtension.lowercased())
                    && !skip.contains($0.deletingPathExtension().lastPathComponent) }
                .compactMap { url -> (URL, Date)? in
                    guard let date = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate, date >= since else { return nil }
                    return (url, date)
                }
                .max { $0.1 < $1.1 }?.0
        }
        if let local = newest(in: folder, deep: false) { return local }
        let home = codexHome ?? manager.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        return newest(in: home.appendingPathComponent("generated_images", isDirectory: true), deep: true)
    }

    /// The error Codex printed (a JSON line with a message), or the end of its output.
    static func failureMessage(from log: URL) -> String {
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        var message: String?
        for line in text.split(separator: "\n") where line.hasPrefix("{") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if object["type"] as? String == "error", let found = object["message"] as? String { message = found }
            if object["type"] as? String == "turn.failed", let error = object["error"] as? [String: Any],
               let found = error["message"] as? String { message = found }
        }
        let raw = message ?? String(text.suffix(200))
        // The API wraps its message in JSON: show the sentence.
        if let data = raw.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = object["error"] as? [String: Any], let sentence = error["message"] as? String {
            return sentence
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Codex stopped without a picture." : trimmed
    }
}
