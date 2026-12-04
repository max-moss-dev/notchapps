import AppKit
import Foundation

struct TryOnCharacter: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// File name inside the store's `files` folder.
    var photo: String
    var added: Date
}

struct TryOnResult: Codable, Identifiable, Equatable {
    enum State: String, Codable { case running, done, failed }
    var id: String
    var characterID: String
    /// File name of the product picture; nil while it is still being made from a description.
    var product: String?
    /// File name of the finished picture.
    var picture: String?
    var state: State
    var error: String?
    var added: Date
}

/// Where a job stands, for the notch (see `GenerationStatus`).
enum TryOnEvent: Equatable {
    case started(id: String, title: String, detail: String)
    case finished(id: String, title: String, body: String, ok: Bool, characterID: String?, resultID: String?)
    case ended(id: String)
}

/// Which character (and result) the Try-on app should show next: set when a notification is opened.
struct TryOnFocus: Equatable {
    var characterID: String?
    var resultID: String?
    var token = UUID()
}

/// A character being made from a description. Gone when done (the character appears) or dismissed after a failure.
struct TryOnGeneration: Identifiable, Equatable {
    var id: String
    var prompt: String
    var error: String?
}

private struct TryOnIndex: Codable {
    var characters: [TryOnCharacter] = []
    var results: [TryOnResult] = []
}

/// The people and creatures kept for Try-on, and what Codex made of them. Everything is copied in and stays on this
/// Mac; only the two pictures of a job go to Codex.
@MainActor
final class TryOnStore: ObservableObject {
    static let shared = TryOnStore()
    static let maxCharacters = 24

    @Published private(set) var characters: [TryOnCharacter] = []
    @Published private(set) var results: [TryOnResult] = []
    @Published private(set) var generations: [TryOnGeneration] = []
    /// Jobs queued behind others: Codex runs only a couple of pictures at once.
    @Published private(set) var waiting: Set<String> = []
    static let maxParallel = 2
    private var active = 0
    private var queue: [(id: String, resume: CheckedContinuation<Void, Never>)] = []

    let root: URL
    private let generator: @Sendable (TryOnJob) async throws -> URL
    private let codexPath: @MainActor () -> String?
    /// Tells the notch about a job starting, finishing or failing; injectable for tests.
    var report: (TryOnEvent) -> Void = { GenerationStatus.handle($0) }
    /// Set to bring the Try-on app to a character's result; the app clears it once shown.
    @Published var focus: TryOnFocus?

    func show(characterID: String?, resultID: String?) { focus = TryOnFocus(characterID: characterID, resultID: resultID) }
    private var runs: [String: CodexRun] = [:]

    init(root: URL = AppIdentity.supportFolder.appendingPathComponent("TryOn", isDirectory: true),
         codexPath: @escaping @MainActor () -> String? = { CodexService.shared.executablePath },
         generator: @escaping @Sendable (TryOnJob) async throws -> URL = CodexImageRunner.generate) {
        self.root = root
        self.codexPath = codexPath
        self.generator = generator
        load()
    }

    var filesFolder: URL { root.appendingPathComponent("files", isDirectory: true) }
    private var indexFile: URL { root.appendingPathComponent("index.json") }

    func url(_ name: String) -> URL { filesFolder.appendingPathComponent(name) }
    func character(_ id: String?) -> TryOnCharacter? { characters.first { $0.id == id } }
    func results(for characterID: String) -> [TryOnResult] { results.filter { $0.characterID == characterID }.sorted { $0.added > $1.added } }
    var hasRunning: Bool { results.contains { $0.state == .running } }

    // MARK: Characters

    @discardableResult
    func addCharacter(photo source: URL, name: String? = nil) throws -> TryOnCharacter {
        guard characters.count < Self.maxCharacters else { throw TryOnError.failed("That is enough characters.") }
        let id = UUID().uuidString
        let file = try Self.copyAsPicture(source, into: filesFolder, name: "character-\(id)")
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? source.deletingPathExtension().lastPathComponent.nilIfEmpty ?? "Character"
        let character = TryOnCharacter(id: id, name: String(base.prefix(40)), photo: file.lastPathComponent, added: Date())
        characters.append(character)
        save()
        return character
    }

    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = characters.firstIndex(where: { $0.id == id }) else { return }
        characters[index].name = String(trimmed.prefix(40))
        save()
    }

    func removeCharacter(_ id: String) {
        guard let character = character(id) else { return }
        for result in results(for: id) { remove(result) }
        try? FileManager.default.removeItem(at: url(character.photo))
        characters.removeAll { $0.id == id }
        save()
    }

    // MARK: Results

    /// Starts a job: the product on the character. Returns at once; the picture arrives later.
    @discardableResult
    func submit(product source: URL, for characterID: String) throws -> TryOnResult {
        guard character(characterID) != nil else { throw TryOnError.failed("That character is gone.") }
        guard codexPath() != nil else { throw TryOnError.noCodex }
        let id = UUID().uuidString
        let product = try Self.copyAsPicture(source, into: filesFolder, name: "product-\(id)")
        let result = TryOnResult(id: id, characterID: characterID, product: product.lastPathComponent, picture: nil,
                                 state: .running, error: nil, added: Date())
        results.append(result)
        save()
        report(.started(id: id, title: "Try-on", detail: "Codex is dressing \(character(characterID)?.name ?? "them")"))
        start(id) { [weak self] in try await self?.wear(id) }
        return result
    }

    /// Makes the product from a description first, then puts it on the character.
    @discardableResult
    func generateProduct(_ description: String, for characterID: String) throws -> TryOnResult {
        guard character(characterID) != nil else { throw TryOnError.failed("That character is gone.") }
        guard codexPath() != nil else { throw TryOnError.noCodex }
        let id = UUID().uuidString
        let result = TryOnResult(id: id, characterID: characterID, product: nil, picture: nil,
                                 state: .running, error: nil, added: Date())
        results.append(result)
        save()
        report(.started(id: id, title: "Try-on", detail: "Codex is making the item, then dressing \(character(characterID)?.name ?? "them")"))
        start(id) { [weak self] in
            guard let self else { return }
            let made = try await self.generate(prompt: CodexImageRunner.productPrompt(description), images: [], id: id, tag: "item")
            defer { try? FileManager.default.removeItem(at: made) }
            let file = try Self.copyAsPicture(made, into: self.filesFolder, name: "product-\(id)", keepFormat: true)
            if let index = self.results.firstIndex(where: { $0.id == id }) { self.results[index].product = file.lastPathComponent; self.save() }
            try await self.wear(id)
        }
        return result
    }

    /// Makes a new character from a description.
    @discardableResult
    func generateCharacter(_ description: String, name: String? = nil) throws -> TryOnGeneration {
        guard characters.count < Self.maxCharacters else { throw TryOnError.failed("That is enough characters.") }
        guard codexPath() != nil else { throw TryOnError.noCodex }
        let id = UUID().uuidString
        let item = TryOnGeneration(id: id, prompt: description)
        generations.append(item)
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? String(description.prefix(24))
        report(.started(id: id, title: "New character", detail: "Codex is drawing \(label)"))
        start(id) { [weak self] in
            guard let self else { return }
            let made = try await self.generate(prompt: CodexImageRunner.characterPrompt(description), images: [], id: id, tag: "new")
            defer { try? FileManager.default.removeItem(at: made) }
            let character = try self.addCharacter(photo: made, name: label)
            self.generations.removeAll { $0.id == id }
            self.report(.finished(id: id, title: "Character is ready", body: "\(character.name) was made.", ok: true,
                                  characterID: character.id, resultID: nil))
        } failed: { [weak self] error in
            guard let self, let index = self.generations.firstIndex(where: { $0.id == id }) else { return }
            self.generations[index].error = error.localizedDescription
            self.report(.finished(id: id, title: "Character did not work", body: error.localizedDescription, ok: false,
                                  characterID: nil, resultID: nil))
        }
        return item
    }

    func dismiss(_ generation: TryOnGeneration) {
        runs[generation.id]?.cancel()
        generations.removeAll { $0.id == generation.id }
    }

    /// Runs `work` as the job `id`; a failure marks the result failed (or calls `failed` for a job without a result).
    private func start(_ id: String, work: @escaping @MainActor () async throws -> Void,
                       failed: (@MainActor (Error) -> Void)? = nil) {
        runs[id] = CodexRun()
        Task { [weak self] in
            do { try await work() } catch {
                if let failed { failed(error) } else { self?.fail(id, error) }
            }
            self?.runs[id] = nil
            // Whatever happened, the notch stops showing this job as running.
            self?.report(.ended(id: id))
        }
    }

    /// One `codex exec` in a folder of its own; the folder goes when it ends.
    private func generate(prompt: String, images: [URL], id: String, tag: String) async throws -> URL {
        guard let codex = codexPath() else { throw TryOnError.noCodex }
        let run = runs[id] ?? CodexRun()
        runs[id] = run
        let folder = root.appendingPathComponent("jobs/\(id)-\(tag)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Codex gets plain names next to each other.
        var copies: [URL] = []
        for (index, image) in images.enumerated() {
            let name = index == 0 ? "character" : "product"
            let copy = folder.appendingPathComponent("\(name).\(image.pathExtension)")
            try FileManager.default.copyItem(at: image, to: copy)
            copies.append(copy)
        }
        await takeTurn(id)
        defer { giveTurn() }
        try Task.checkCancellation()
        if run.cancelled { throw TryOnError.cancelled }
        let made = try await generator(TryOnJob(codex: codex, folder: folder, images: copies, prompt: prompt, run: run))
        // The folder goes when this returns: keep the picture outside it.
        let kept = filesFolder.appendingPathComponent("made-\(UUID().uuidString).\(made.pathExtension)")
        try FileManager.default.createDirectory(at: filesFolder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: made, to: kept)
        return kept
    }

    /// Waits until fewer than `maxParallel` pictures are being made.
    private func takeTurn(_ id: String) async {
        if active < Self.maxParallel { active += 1; return }
        waiting.insert(id)
        await withCheckedContinuation { queue.append((id, $0)) }
        waiting.remove(id)
    }

    private func giveTurn() {
        if queue.isEmpty { active -= 1 } else { queue.removeFirst().resume.resume() }
    }

    /// The product (already in the result) on the character.
    private func wear(_ id: String) async throws {
        guard let result = results.first(where: { $0.id == id }), let character = character(result.characterID),
              let product = result.product else { throw TryOnError.failed("That job is gone.") }
        let made = try await generate(prompt: CodexImageRunner.wearPrompt, images: [url(character.photo), url(product)], id: id, tag: "wear")
        defer { try? FileManager.default.removeItem(at: made) }
        let picture = try keep(made, id: id)
        finish(id, picture: picture, error: nil, name: character.name)
    }

    private func fail(_ id: String, _ error: Error) {
        let name = character(results.first { $0.id == id }?.characterID)?.name ?? ""
        finish(id, picture: nil, error: error, name: name)
    }

    func cancel(_ id: String) { runs[id]?.cancel() }

    func remove(_ result: TryOnResult) {
        runs[result.id]?.cancel()
        runs[result.id] = nil
        if let product = result.product { try? FileManager.default.removeItem(at: url(product)) }
        if let picture = result.picture { try? FileManager.default.removeItem(at: url(picture)) }
        results.removeAll { $0.id == result.id }
        save()
    }

    private func keep(_ made: URL, id: String) throws -> String {
        let file = try Self.copyAsPicture(made, into: filesFolder, name: "result-\(id)", keepFormat: true)
        return file.lastPathComponent
    }

    private func finish(_ id: String, picture: String?, error: Error?, name: String) {
        runs[id] = nil
        guard let index = results.firstIndex(where: { $0.id == id }) else {
            if let picture { try? FileManager.default.removeItem(at: url(picture)) }
            return
        }
        if let picture {
            results[index].state = .done
            results[index].picture = picture
            report(.finished(id: id, title: "Try-on is ready", body: "\(name) is wearing it.", ok: true,
                             characterID: results[index].characterID, resultID: id))
        } else if (error as? TryOnError) == .cancelled {
            results.remove(at: index)
        } else {
            results[index].state = .failed
            results[index].error = error?.localizedDescription ?? "It did not work."
            report(.finished(id: id, title: "Try-on did not work", body: results[index].error ?? "", ok: false,
                             characterID: results[index].characterID, resultID: id))
        }
        save()
    }

    // MARK: Disk

    private func load() {
        guard let data = try? Data(contentsOf: indexFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let index = try? decoder.decode(TryOnIndex.self, from: data) else { return }
        characters = index.characters
        // A job cannot outlive the app: what was running is over.
        results = index.results.map { result in
            var result = result
            if result.state == .running { result.state = .failed; result.error = "Chubi closed before it finished." }
            return result
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        do {
            try FileManager.default.createDirectory(at: filesFolder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try encoder.encode(TryOnIndex(characters: characters, results: results)).write(to: indexFile, options: .atomic)
        } catch {
            AppLog.error("Try-on could not be saved: \(error.localizedDescription)", source: "host")
        }
    }

    /// Copies a picture in. Formats Codex may not take (webp, heic, tiff...) become PNG, so the file always opens.
    nonisolated static func copyAsPicture(_ source: URL, into folder: URL, name: String, keepFormat: Bool = false) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let ext = source.pathExtension.lowercased()
        if ["png", "jpg", "jpeg"].contains(ext) {
            guard NSImage(contentsOf: source) != nil else { throw TryOnError.unreadable }
            let target = folder.appendingPathComponent("\(name).\(ext == "jpeg" ? "jpg" : ext)")
            try manager.copyItem(at: source, to: target)
            return target
        }
        guard let image = NSImage(contentsOf: source), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { throw TryOnError.unreadable }
        let target = folder.appendingPathComponent("\(name).png")
        try png.write(to: target, options: .atomic)
        return target
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
