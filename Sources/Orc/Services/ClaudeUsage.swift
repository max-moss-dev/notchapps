import Foundation

/// Tokens of one or many replies.
struct TokenTally: Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0

    var cacheWrite: Int { cacheWrite5m + cacheWrite1h }
    var total: Int { input + output + cacheRead + cacheWrite }

    static func + (a: TokenTally, b: TokenTally) -> TokenTally {
        TokenTally(input: a.input + b.input, output: a.output + b.output, cacheRead: a.cacheRead + b.cacheRead,
                   cacheWrite5m: a.cacheWrite5m + b.cacheWrite5m, cacheWrite1h: a.cacheWrite1h + b.cacheWrite1h)
    }

    /// "950", "12.4K", "3.2M", "1.1B".
    static func short(_ value: Int) -> String {
        let number = Double(value)
        for (limit, suffix) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where number >= limit {
            let scaled = number / limit
            return String(format: scaled >= 100 ? "%.0f%@" : "%.1f%@", scaled, suffix)
        }
        return String(value)
    }
}

/// Anthropic's API list prices per million tokens, used to estimate what the tokens would cost through the API. A
/// subscription is not billed per token, so this is a sense of size, not a bill. (Prices as of November 2026.)
enum ClaudePricing {
    struct Price: Equatable { let input, output, cacheRead: Double }

    /// By model id prefix; the longest match wins.
    static let prices: [String: Price] = [
        "claude-fable-5-2": Price(input: 8, output: 40, cacheRead: 0.20),
        "claude-fable-5-1": Price(input: 10, output: 50, cacheRead: 0.25),
        "claude-fable-5": Price(input: 10, output: 50, cacheRead: 1.0),
        "claude-mythos-5-2": Price(input: 8, output: 40, cacheRead: 0.20),
        "claude-mythos-5": Price(input: 10, output: 50, cacheRead: 1.0),
        "claude-opus-5-5": Price(input: 4, output: 20, cacheRead: 0.20),
        "claude-opus-5": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-sonnet-5-5": Price(input: 2, output: 10, cacheRead: 0.10),
        "claude-sonnet-5": Price(input: 2, output: 10, cacheRead: 0.20),
        "claude-sonnet-4": Price(input: 3, output: 15, cacheRead: 0.30),
        // The price for prompts up to 100K tokens; longer prompts cost more.
        "claude-haiku-5-5": Price(input: 0.10, output: 0.50, cacheRead: 0.01),
        "claude-haiku-4": Price(input: 1, output: 5, cacheRead: 0.10),
    ]

    static func price(for model: String) -> Price? {
        prices.keys.filter { model.hasPrefix($0) }.max { $0.count < $1.count }.flatMap { prices[$0] }
    }

    /// Dollars; nil for a model without a known price. Writing to the cache costs 1.25× (5 minutes) or 2× (1 hour).
    static func cost(_ tally: TokenTally, model: String) -> Double? {
        guard let price = price(for: model) else { return nil }
        let units = Double(tally.input) * price.input + Double(tally.output) * price.output
            + Double(tally.cacheRead) * price.cacheRead
            + Double(tally.cacheWrite5m) * price.input * 1.25 + Double(tally.cacheWrite1h) * price.input * 2
        return units / 1_000_000
    }

    /// "claude-sonnet-5-5" → "Sonnet 5.5".
    static func displayName(_ model: String) -> String {
        var parts = model.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        // A trailing date ("20251001") is not part of the name.
        if let last = parts.last, last.count >= 8, Int(last) != nil { parts.removeLast() }
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().joined(separator: ".")
        return family.capitalized + (version.isEmpty ? "" : " " + version)
    }
}

/// One reply of a model, as a transcript records it.
struct ClaudeReply: Equatable, Sendable {
    var date: Date
    var session: String
    var model: String
    var tally: TokenTally
}

/// What the transcripts say about one session.
struct ClaudeSessionInfo: Equatable, Sendable {
    var directory: String?
    var title: String?
    var generatedTitle: String?
    var lastPrompt: String?
    /// Where it was started: "claude-desktop", "cli", "sdk-cli", "claude-vscode"…
    var entrypoint: String?
    var transcript: String?

    var name: String {
        title ?? generatedTitle ?? lastPrompt ?? directory.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Session"
    }
}

/// Sums for the Claude app's page.
struct ClaudeStats: Equatable, Sendable {
    struct Group: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var tally = TokenTally()
        var cost = 0.0
    }

    struct Session: Equatable, Sendable, Identifiable {
        var id: String
        var info: ClaudeSessionInfo
        var tally = TokenTally()
        var cost = 0.0
        var lastActivity = Date.distantPast
        var model = ""
    }

    struct Day: Equatable, Sendable, Identifiable {
        var date: Date
        var tally = TokenTally()
        var cost = 0.0
        var id: Date { date }
    }

    var total = TokenTally()
    var cost = 0.0
    /// Some replies used a model without a known price, so the cost is short.
    var unpriced = false
    var models: [Group] = []
    var projects: [Group] = []
    var sessions: [Session] = []
    /// Oldest first, one per calendar day of the chart.
    var days: [Day] = []

    /// `days` back from today count (1: today only); the chart always shows `chartDays`.
    static func make(replies: [ClaudeReply], sessions info: [String: ClaudeSessionInfo], days: Int, chartDays: Int,
                     now: Date = Date(), calendar: Calendar = .current) -> ClaudeStats {
        var stats = ClaudeStats()
        let today = calendar.startOfDay(for: now)
        let since = calendar.date(byAdding: .day, value: -(max(1, days) - 1), to: today) ?? today
        var chart: [Date: Day] = [:]
        for offset in stride(from: chartDays - 1, through: 0, by: -1) {
            if let date = calendar.date(byAdding: .day, value: -offset, to: today) { chart[date] = Day(date: date) }
        }
        var models: [String: Group] = [:], projects: [String: Group] = [:], bySession: [String: Session] = [:]
        for reply in replies {
            let cost = ClaudePricing.cost(reply.tally, model: reply.model)
            let day = calendar.startOfDay(for: reply.date)
            if chart[day] != nil {
                chart[day]!.tally = chart[day]!.tally + reply.tally
                chart[day]!.cost += cost ?? 0
            }
            // The list of sessions reaches back past the chosen days, so there is always something recent to open.
            var session = bySession[reply.session] ?? Session(id: reply.session, info: info[reply.session] ?? ClaudeSessionInfo())
            if reply.date >= session.lastActivity { session.lastActivity = reply.date; session.model = reply.model }
            session.tally = session.tally + reply.tally
            session.cost += cost ?? 0
            bySession[reply.session] = session
            guard reply.date >= since else { continue }
            stats.total = stats.total + reply.tally
            stats.cost += cost ?? 0
            if cost == nil { stats.unpriced = true }
            let modelName = ClaudePricing.displayName(reply.model)
            var model = models[modelName] ?? Group(id: modelName, name: modelName)
            model.tally = model.tally + reply.tally
            model.cost += cost ?? 0
            models[modelName] = model
            let directory = info[reply.session]?.directory ?? ""
            let projectName = directory.isEmpty ? "Unknown" : URL(fileURLWithPath: directory).lastPathComponent
            var project = projects[directory] ?? Group(id: directory, name: projectName)
            project.tally = project.tally + reply.tally
            project.cost += cost ?? 0
            projects[directory] = project
        }
        stats.models = models.values.sorted { $0.tally.total > $1.tally.total }
        stats.projects = projects.values.sorted { $0.tally.total > $1.tally.total }
        stats.sessions = Array(bySession.values.sorted { $0.lastActivity > $1.lastActivity }.prefix(40))
        stats.days = chart.values.sorted { $0.date < $1.date }
        return stats
    }
}

/// Reads Claude Code's transcripts (`~/.claude/projects/**/*.jsonl`), read only. Each file is read from where the last
/// look ended, so only new lines cost anything.
actor ClaudeTranscripts {
    private let root: URL
    private var offsets: [String: UInt64] = [:]
    /// By message and request id: a reply is written several times while it streams, and copied into a resumed session.
    private var replies: [String: ClaudeReply] = [:]
    private var sessions: [String: ClaudeSessionInfo] = [:]
    /// Transcripts older than this are not read.
    static let keepDays = 31

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)) {
        self.root = root
    }

    func read(now: Date = Date()) -> (replies: [ClaudeReply], sessions: [String: ClaudeSessionInfo]) {
        let oldest = now.addingTimeInterval(-Double(Self.keepDays) * 86400)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let file as URL in walker where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(forKeys: Set(keys)), let modified = values.contentModificationDate,
                      modified >= oldest, let size = values.fileSize else { continue }
                consume(file, size: UInt64(size))
            }
        }
        replies = replies.filter { $0.value.date >= oldest }
        return (Array(replies.values), sessions)
    }

    private func consume(_ file: URL, size: UInt64) {
        let path = file.path
        var offset = offsets[path] ?? 0
        // A file that shrank was rewritten: read it again.
        if size < offset { offset = 0 }
        guard size > offset, let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return }
        // Only whole lines: the last one may still be being written.
        guard let end = data.lastIndex(of: 0x0A) else { return }
        for line in data[data.startIndex...end].split(separator: 0x0A) { take(line, file: path) }
        offsets[path] = offset + UInt64(end - data.startIndex + 1)
    }

    private static let markers = ["\"usage\"", "\"custom-title\"", "\"ai-title\"", "\"last-prompt\""].map { Data($0.utf8) }

    private func take(_ line: Data.SubSequence, file: String) {
        let line = Data(line)
        guard Self.markers.contains(where: { line.range(of: $0) != nil }),
              let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = entry["type"] as? String, let session = entry["sessionId"] as? String, !session.isEmpty else { return }
        var info = sessions[session] ?? ClaudeSessionInfo()
        func text(_ key: String) -> String? {
            guard let value = entry[key] as? String else { return nil }
            let line = value.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            return line.isEmpty ? nil : String(line.prefix(90))
        }
        switch type {
        case "custom-title": info.title = text("customTitle") ?? info.title
        case "ai-title": info.generatedTitle = text("aiTitle") ?? info.generatedTitle
        case "last-prompt":
            // Pasted blocks and command wrappers start with a tag: they are no title.
            if let prompt = text("lastPrompt"), !prompt.hasPrefix("<") { info.lastPrompt = prompt }
        case "assistant":
            guard let message = entry["message"] as? [String: Any], let usage = message["usage"] as? [String: Any],
                  let model = message["model"] as? String, model != "<synthetic>",
                  let stamp = entry["timestamp"] as? String, let date = Self.date(stamp) else { return }
            if info.directory == nil { info.directory = entry["cwd"] as? String }
            if info.entrypoint == nil { info.entrypoint = entry["entrypoint"] as? String }
            // A subagent's transcript belongs to its parent session; the session's own file is the one to open.
            if entry["isSidechain"] as? Bool != true { info.transcript = file }
            let tally = Self.tally(usage)
            guard tally.total > 0 else { break }
            let key = "\(message["id"] as? String ?? entry["uuid"] as? String ?? stamp)/\(entry["requestId"] as? String ?? "")"
            if var known = replies[key] {
                // A later line of the same reply carries the larger output count.
                if tally.output > known.tally.output { known.tally = tally; replies[key] = known }
            } else {
                replies[key] = ClaudeReply(date: date, session: session, model: model, tally: tally)
            }
        default:
            return
        }
        sessions[session] = info
    }

    static func tally(_ usage: [String: Any]) -> TokenTally {
        func count(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
        var tally = TokenTally(input: count(usage["input_tokens"]), output: count(usage["output_tokens"]),
                               cacheRead: count(usage["cache_read_input_tokens"]))
        let written = count(usage["cache_creation_input_tokens"])
        let detail = usage["cache_creation"] as? [String: Any]
        tally.cacheWrite1h = min(written, count(detail?["ephemeral_1h_input_tokens"]))
        tally.cacheWrite5m = written - tally.cacheWrite1h
        return tally
    }

    static func date(_ stamp: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
    }
}

/// One rate-limit window of the subscription, such as the 5-hour or the weekly limit.
struct UsageWindow: Equatable, Sendable, Identifiable {
    var label: String
    /// 0…100
    var percent: Double
    /// As Claude Code words it, such as "Nov 2 at 1:09pm".
    var resets: String
    var id: String { label }
}

/// What the Claude app shows: the sums of the transcripts and the plan's limits. Both are looked up only while the page
/// is on screen.
@MainActor
final class ClaudeUsageStore: ObservableObject {
    static let shared = ClaudeUsageStore()

    @Published private(set) var replies: [ClaudeReply] = [] { didSet { cache = [:] } }
    @Published private(set) var sessions: [String: ClaudeSessionInfo] = [:] { didSet { cache = [:] } }
    /// The sums already worked out: the page asks on every redraw, many times a second while it is resized.
    private var cache: [String: ClaudeStats] = [:]
    @Published private(set) var loaded = false
    @Published private(set) var limits: [UsageWindow] = []
    private let transcripts = ClaudeTranscripts()
    private var reading = false
    private var checkingLimits = false
    private var limitsCheckedAt = Date.distantPast

    func stats(days: Int, chartDays: Int, now: Date = Date()) -> ClaudeStats {
        let key = "\(days)/\(chartDays)/\(Calendar.current.startOfDay(for: now).timeIntervalSince1970)"
        if let known = cache[key] { return known }
        let stats = ClaudeStats.make(replies: replies, sessions: sessions, days: days, chartDays: chartDays, now: now)
        cache[key] = stats
        return stats
    }

    /// The tokens one session has used so far, and what they would cost at API prices (nil when no reply is priced).
    func usage(ofSession id: String) -> (tally: TokenTally, cost: Double?, model: String?)? {
        let own = replies.filter { $0.session == id }
        guard !own.isEmpty else { return nil }
        var tally = TokenTally(), cost = 0.0, priced = false
        for reply in own {
            tally = tally + reply.tally
            if let value = ClaudePricing.cost(reply.tally, model: reply.model) { cost += value; priced = true }
        }
        return (tally, priced ? cost : nil, own.max { $0.date < $1.date }?.model)
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        let result = await transcripts.read()
        if result.replies.count != replies.count || result.sessions != sessions || !loaded {
            replies = result.replies
            sessions = result.sessions
        } else if result.replies.reduce(0, { $0 + $1.tally.output }) != replies.reduce(0, { $0 + $1.tally.output }) {
            replies = result.replies
        }
        loaded = true
    }

    /// `claude -p /usage` prints the plan limits without calling a model. It runs without hooks and without saving a
    /// session, at most once a minute.
    func refreshLimits() async {
        guard !checkingLimits, Date().timeIntervalSince(limitsCheckedAt) > 60, let executable = CLILocator.find("claude") else { return }
        checkingLimits = true
        defer { checkingLimits = false; limitsCheckedAt = Date() }
        let output = await Task.detached(priority: .utility) { Self.runUsage(executable) }.value
        let windows = Self.parseLimits(output ?? "")
        if !windows.isEmpty { limits = windows }
    }

    nonisolated private static func runUsage(_ executable: String) -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-p", "/usage", "--output-format", "text", "--settings", "{\"disableAllHooks\":true}", "--no-session-persistence"]
        process.environment = CLIEnvironment.build(forExecutableAtPath: executable)
            .filter { !($0.key.hasPrefix("CLAUDE") || $0.key.hasPrefix("ANTHROPIC")) }
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// "Current session: 22% used · resets Nov 2 at 1:09pm (Europe/Zagreb)" and "Current week (all models): 4% used · …".
    nonisolated static func parseLimits(_ text: String) -> [UsageWindow] {
        guard let regex = try? NSRegularExpression(pattern: #"^Current (session|week)(?: \(([^)]+)\))?: (\d+(?:\.\d+)?)% used · resets (.+?)(?: \(([^)]+)\))?$"#) else { return [] }
        return text.split(separator: "\n").compactMap { raw in
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            func group(_ i: Int) -> String? { Range(match.range(at: i), in: line).map { String(line[$0]) } }
            guard let kind = group(1), let used = group(3).flatMap(Double.init), let when = group(4) else { return nil }
            let label = kind == "session" ? "5-hour limit" : "Weekly · " + (group(2) ?? "all models")
            return UsageWindow(label: label, percent: min(100, max(0, used)), resets: when)
        }
    }
}
