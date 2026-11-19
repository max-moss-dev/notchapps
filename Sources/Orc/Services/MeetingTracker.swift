import Foundation

/// One stretch of time in a call, as the browser extension reports it (Google Meet).
struct MeetingSegment: Codable, Equatable, Identifiable {
    var start: Date
    /// Nil while the call runs.
    var end: Date?
    var site: String
    var title: String
    /// The call's code (abc-defg-hij), to tell two calls on the same site apart.
    var code: String
    var id: Date { start }
    func length(until now: Date) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }
}

/// The record of meetings, kept apart from the service so it can be tested. Meetings run beside tasks: they never
/// change the day tracker's totals.
struct MeetingLog: Codable, Equatable {
    static let keepDays: Double = 120
    /// Calls shorter than this (a tab opened and closed at once) are not kept.
    static let minimumSegment: TimeInterval = 5

    var segments: [MeetingSegment] = []
    /// The last time the app knew a call was still on, so a call open when the app quit ends there.
    var lastSeen: Date?

    var open: [MeetingSegment] { segments.filter { $0.end == nil } }

    /// A tab is in a call (`meeting` set) or is not any more (nil). `tabs` maps a browser tab to the open segment's start.
    mutating func update(tab: Int, meeting: (site: String, title: String, code: String)?, now: Date, openByTab: inout [Int: Date]) {
        if let meeting {
            if let start = openByTab[tab], let index = segments.firstIndex(where: { $0.start == start && $0.end == nil }) {
                if segments[index].code == meeting.code {
                    if !meeting.title.isEmpty { segments[index].title = meeting.title }
                    return
                }
                close(index, now: now)
            }
            // Two calls at once (two tabs) are one stretch of time: the second does not start another segment.
            if let running = segments.firstIndex(where: { $0.end == nil && $0.code == meeting.code }) {
                openByTab[tab] = segments[running].start
                return
            }
            let start = now
            segments.append(MeetingSegment(start: start, end: nil, site: meeting.site, title: meeting.title, code: meeting.code))
            openByTab[tab] = start
        } else if let start = openByTab.removeValue(forKey: tab) {
            // Another tab may still be in the same call.
            guard !openByTab.values.contains(start),
                  let index = segments.firstIndex(where: { $0.start == start && $0.end == nil }) else { return }
            close(index, now: now)
        }
    }

    mutating func closeAll(now: Date) {
        for index in segments.indices where segments[index].end == nil { close(index, now: now) }
        segments.removeAll { $0.end == nil }
    }

    /// Ends what was open when the app was last running (a crash or a quit while in a call).
    mutating func closeStale(now: Date) {
        let end = min(now, lastSeen ?? now)
        for index in segments.indices where segments[index].end == nil { close(index, now: end) }
    }

    private mutating func close(_ index: Int, now: Date) {
        if now.timeIntervalSince(segments[index].start) < Self.minimumSegment { segments.remove(at: index) }
        else { segments[index].end = now }
    }

    mutating func trim(now: Date) {
        let cutoff = now.addingTimeInterval(-Self.keepDays * 86_400)
        segments.removeAll { ($0.end ?? now) < cutoff }
    }

    /// The meetings of one day, cut at midnight, newest first, and their total.
    func day(containing date: Date, now: Date, calendar: Calendar = .current) -> (parts: [MeetingSegment], total: TimeInterval) {
        let from = calendar.startOfDay(for: date)
        let to = calendar.date(byAdding: .day, value: 1, to: from) ?? from.addingTimeInterval(86_400)
        var parts: [MeetingSegment] = []
        var total: TimeInterval = 0
        for segment in segments {
            let a = max(segment.start, from), b = min(segment.end ?? now, to)
            guard b > a else { continue }
            var part = segment
            part.start = a
            part.end = segment.end == nil && b == now ? nil : b
            parts.append(part)
            total += b.timeIntervalSince(a)
        }
        return (parts.reversed(), total)
    }
}

/// Logs the time the user spends in video calls, from the browser extension (a Google Meet tab that has joined the
/// call). Shown in the Time app next to the task log.
@MainActor
final class MeetingTracker {
    static let shared = MeetingTracker()

    private(set) var log: MeetingLog
    private let fileURL: URL
    private var openByTab: [Int: Date] = [:]
    private var heartbeat: Timer?

    private init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.folderName, isDirectory: true)
        fileURL = folder.appendingPathComponent("Meetings.json")
        log = (try? JSONDecoder().decode(MeetingLog.self, from: Data(contentsOf: fileURL))) ?? MeetingLog()
    }

    /// Closes a call left open by the last run, and keeps `lastSeen` fresh while one runs. Also starts the extension's
    /// socket, which the media integrations start only when they are switched on.
    func start() {
        guard heartbeat == nil else { return }
        log.closeStale(now: Date())
        log.lastSeen = nil
        save()
        BrowserMediaBridge.shared.start()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in MeetingTracker.shared.beat() }
        }
    }

    private func beat() {
        guard !log.open.isEmpty else { return }
        log.lastSeen = Date()
        save()
        DayTracker.shared.notifyTimeApp()
    }

    /// A tab joined a call (`meeting` is its message) or left it (nil).
    func receive(tab: Int, meeting: [String: Any]?) {
        let parsed = meeting.flatMap { Self.parse($0) }
        log.update(tab: tab, meeting: parsed, now: Date(), openByTab: &openByTab)
        log.lastSeen = log.open.isEmpty ? nil : Date()
        if parsed != nil || meeting == nil { AppLog.info("Meeting: tab \(tab) \(parsed.map { "in \($0.site) call" } ?? "left the call")", source: "integration") }
        save()
        DayTracker.shared.notifyTimeApp()
    }

    /// The extension's connection to a browser dropped: its tabs are gone.
    func disconnected(tabs: [Int]) {
        for tab in tabs { log.update(tab: tab, meeting: nil, now: Date(), openByTab: &openByTab) }
        log.lastSeen = log.open.isEmpty ? nil : Date()
        save()
        DayTracker.shared.notifyTimeApp()
    }

    nonisolated static func parse(_ message: [String: Any]) -> (site: String, title: String, code: String)? {
        func text(_ key: String, _ limit: Int) -> String {
            String(((message[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        }
        let code = text("code", 40)
        guard !code.isEmpty else { return nil }
        let site = text("site", 40)
        return (site.isEmpty ? "Meeting" : site, text("title", 120), code)
    }

    /// Tab ids the extension has reported a call for (to close them when its connection drops).
    var openTabs: [Int] { Array(openByTab.keys) }

    private func save() {
        log.trim(now: Date())
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(log).write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("Could not save the meetings: \(error.localizedDescription)", source: "island")
        }
    }
}
