import Foundation

/// What one session's transcript says about its work, for the panel of a task: what was asked, where, and what it did
/// last. Only the start and the end of the file are read, so a long session costs no more than a short one.
struct ClaudeSessionDetail: Equatable, Sendable {
    var title: String?
    /// What the session was started with, and what it was asked last (nil when that is the same message).
    var firstPrompt: String?
    var latestPrompt: String?
    var directory: String?
    var branch: String?
    /// Where it was started: "claude-desktop", "cli", "claude-vscode"…
    var entrypoint: String?
    var startedAt: Date?
    var model: String?
    /// The last text Claude wrote since the last request: while it works, what it says it is doing; after, its answer.
    var lastText: String?
    /// The tools run since the last request, oldest first.
    var steps: [String] = []

    static let headBytes = 512 * 1024
    static let tailBytes = 1024 * 1024
    static let stepLimit = 4
    static let promptLimit = 4_000
    static let textLimit = 20_000

    /// Nil when there is no transcript to read. A Codex transcript is written differently and yields nothing.
    static func read(transcript path: String?) -> ClaudeSessionDetail? {
        guard let path, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard (try? handle.seek(toOffset: 0)) != nil else { return nil }
        let head = (try? handle.read(upToCount: headBytes)) ?? Data()
        var detail = ClaudeSessionDetail()
        let whole = size <= UInt64(head.count)

        // The start: what the session was asked first, and when.
        for entry in entries(head) {
            detail.takeFacts(entry)
            if detail.startedAt == nil, let stamp = entry["timestamp"] as? String { detail.startedAt = ClaudeTranscripts.date(stamp) }
            if detail.firstPrompt == nil { detail.firstPrompt = prompt(of: entry) }
        }

        // The end: what is going on now.
        var tail = head
        if !whole {
            let from = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
            guard (try? handle.seek(toOffset: from)) != nil else { return detail }
            tail = (try? handle.readToEnd()) ?? Data()
        }
        var latest: String?
        for entry in entries(tail) {
            detail.takeFacts(entry)
            if let asked = prompt(of: entry) {
                latest = asked
                // A new request: what was said and done before it belongs to the old one. One only waiting in the queue
                // has not been taken up yet.
                if entry["type"] as? String == "user" {
                    detail.lastText = nil
                    detail.steps = []
                }
                continue
            }
            guard entry["type"] as? String == "assistant", entry["isSidechain"] as? Bool != true,
                  let message = entry["message"] as? [String: Any] else { continue }
            if let model = message["model"] as? String, model != "<synthetic>" { detail.model = model }
            for block in message["content"] as? [[String: Any]] ?? [] {
                switch block["type"] as? String {
                case "text":
                    if let text = (block["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        detail.lastText = String(text.prefix(textLimit))
                    }
                case "tool_use":
                    guard let tool = block["name"] as? String else { continue }
                    detail.steps.append(describe(tool: tool, input: block["input"] as? [String: Any]))
                    if detail.steps.count > stepLimit { detail.steps.removeFirst() }
                default: continue
                }
            }
        }
        if let latest, latest != detail.firstPrompt {
            if detail.firstPrompt == nil { detail.firstPrompt = latest } else { detail.latestPrompt = latest }
        }
        return detail
    }

    /// Where it runs and what it is called: the newest line that says so wins.
    private mutating func takeFacts(_ entry: [String: Any]) {
        switch entry["type"] as? String {
        case "custom-title":
            if let value = Self.firstLine(entry["customTitle"] as? String) { title = value; customTitled = true }
        case "ai-title":
            if !customTitled, let value = Self.firstLine(entry["aiTitle"] as? String) { title = value }
        default:
            if entry["isSidechain"] as? Bool == true { return }
            if directory == nil, let value = entry["cwd"] as? String, !value.isEmpty { directory = value }
            if let value = entry["gitBranch"] as? String, !value.isEmpty, value != "HEAD" { branch = value }
            if let value = entry["entrypoint"] as? String, !value.isEmpty { entrypoint = value }
        }
    }

    /// A title the user gave stays over one Claude made up.
    private var customTitled = false

    /// The whole lines of a piece of a transcript; a line cut at either end does not parse and is left out.
    private static func entries(_ data: Data) -> [[String: Any]] {
        data.split(separator: 0x0A).compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }

    /// The text of a message the user (or whoever drives the session) sent; nil for anything else, tool results and
    /// notes the agent adds on its own included. A session driven by another program marks its messages as notes, so
    /// they are known only by their place in the queue.
    private static func prompt(of entry: [String: Any]) -> String? {
        if entry["type"] as? String == "queue-operation" {
            guard entry["operation"] as? String == "enqueue", let text = entry["content"] as? String else { return nil }
            return plain(text)
        }
        guard entry["type"] as? String == "user", entry["isMeta"] as? Bool != true, entry["isSidechain"] as? Bool != true,
              entry["isCompactSummary"] as? Bool != true, let message = entry["message"] as? [String: Any] else { return nil }
        if let text = message["content"] as? String { return plain(text) }
        let blocks = message["content"] as? [[String: Any]] ?? []
        guard !blocks.contains(where: { $0["type"] as? String == "tool_result" }) else { return nil }
        return plain(blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n"))
    }

    /// A prompt without the wrappers around it: notes and command output are dropped whole, other tags lose only the tag.
    static func plain(_ raw: String) -> String? {
        var text = raw
        for tag in ["system-reminder", "local-command-stdout", "local-command-caveat", "command-message", "command-name",
                    "task-notification"] {
            text = text.replacingOccurrences(of: "(?s)<\(tag)\\b[^>]*>.*?</\(tag)>", with: "", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<") {
            text = text.replacingOccurrences(of: "</?[A-Za-z][A-Za-z0-9_-]*(\\s[^<>]*)?/?>", with: "", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "\n\\s*\n+", with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("[Request interrupted"), !text.hasPrefix("Caveat:") else { return nil }
        return String(text.prefix(promptLimit))
    }

    private static func firstLine(_ text: String?) -> String? {
        let line = text?.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return line.isEmpty ? nil : String(line.prefix(90))
    }

    /// As the notch words a running tool (`ClaudeCodeHooks.describe`), which only the main actor may call.
    private static func describe(tool: String, input: [String: Any]?) -> String {
        let input = input ?? [:]
        func line(_ key: String) -> String? { firstLine(input[key] as? String) }
        if let command = line("command") { return "\(tool): \(command)" }
        if let path = input["file_path"] as? String ?? input["path"] as? String { return "\(tool): \(URL(fileURLWithPath: path).lastPathComponent)" }
        if let detail = line("pattern") ?? line("url") ?? line("description") { return "\(tool): \(detail)" }
        return tool
    }
}
