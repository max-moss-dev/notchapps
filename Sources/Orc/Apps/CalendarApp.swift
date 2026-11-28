import EventKit
import SwiftUI

struct CalendarEntry: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var color = "#FF6B61"
    var link: URL?
}

/// The macOS calendars, read only: the coming weeks for the page, and a countdown in the notch before a meeting.
/// Nothing is read until the user allows it.
@MainActor
final class CalendarFeed: ObservableObject {
    static let shared = CalendarFeed()
    static let activityKey = "next-event"
    /// How long before an event the notch starts counting down, and how long after its start it keeps the reminder.
    static let lead: TimeInterval = 10 * 60
    static let linger: TimeInterval = 3 * 60

    enum Access { case unknown, denied, granted }

    @Published private(set) var access = Access.unknown
    @Published private(set) var entries: [CalendarEntry] = []

    private let events = EKEventStore()
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var reminded: CalendarEntry?

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Reads the permission (which never asks) and, with it, the events.
    func refresh() {
        access = Self.access(EKEventStore.authorizationStatus(for: .event))
        guard access == .granted else {
            entries = []
            remind(now: Date())
            return
        }
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: Date())
        let to = calendar.date(byAdding: .day, value: 42, to: from) ?? from
        entries = events.events(matching: events.predicateForEvents(withStart: from, end: to, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                CalendarEntry(id: "\(event.eventIdentifier ?? event.title ?? "")@\(event.startDate.timeIntervalSince1970)",
                              title: event.title ?? "Event", start: event.startDate, end: event.endDate, allDay: event.isAllDay,
                              color: Self.hex(event.calendar.color),
                              link: Self.meetingLink(in: [event.url?.absoluteString, event.location, event.notes]))
            }
        remind(now: Date())
    }

    func request() {
        let done: @Sendable (Bool, Error?) -> Void = { [weak self] _, _ in Task { @MainActor in self?.refresh() } }
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14.0, *) { events.requestFullAccessToEvents(completion: done) }
        else { events.requestAccess(to: .event, completion: done) }
    }

    nonisolated static func access(_ status: EKAuthorizationStatus) -> Access {
        if #available(macOS 14.0, *) {
            if status == .fullAccess { return .granted }
        } else if status.rawValue == 3 {
            return .granted
        }
        return status == .notDetermined ? .unknown : .denied
    }

    /// The event the notch counts down to: timed, starting within `lead` or just started.
    nonisolated static func upcoming(_ entries: [CalendarEntry], now: Date) -> CalendarEntry? {
        entries.filter { !$0.allDay && $0.start.timeIntervalSince(now) <= lead && now.timeIntervalSince($0.start) < linger && $0.end > now }
            .min { $0.start < $1.start }
    }

    private func remind(now: Date) {
        let service = IslandService.shared
        guard let app = service.app(.calendar, in: .shared) else { return }
        guard let next = Self.upcoming(entries, now: now) else {
            if reminded != nil { service.end(appID: app.id, key: Self.activityKey, announceStop: false) }
            reminded = nil
            return
        }
        let started = next.start <= now
        var content = IslandContent(icon: "calendar", title: next.title,
                                    subtitle: started ? "Now" : "At \(next.start.formatted(date: .omitted, time: .shortened))",
                                    tint: next.color)
        if started { content.trailing = "Now" } else {
            content.endsAt = next.start
            content.duration = Self.lead
        }
        if next.link != nil { content.actions = [.init(id: "join", title: "Join", icon: "video.fill")] }
        // Only a change is sent, so the island does not announce the same reminder twice.
        guard reminded != next || started else { return }
        reminded = next
        service.update(app, key: Self.activityKey, content: content)
    }

    func perform(_ action: String) {
        if action == "join", let link = reminded?.link { NSWorkspace.shared.open(link) }
    }

    /// A video meeting's address, wherever the invitation put it.
    nonisolated static func meetingLink(in texts: [String?]) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "facetime.apple.com"]
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme == "https", let host = url.host?.lowercased(),
                      hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { continue }
                return url
            }
        }
        return nil
    }

    private static func hex(_ color: NSColor?) -> String {
        guard let color = color?.usingColorSpace(.sRGB) else { return "#FF6B61" }
        return String(format: "#%02X%02X%02X", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
    }
}

/// A month on the left, the chosen day's events on the right.
struct IslandCalendarApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var feed = CalendarFeed.shared
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var month = Date()

    private static let colors = [Color(red: 1.0, green: 0.55, blue: 0.50), Color(red: 0.90, green: 0.28, blue: 0.30)]
    private var calendar: Calendar { .current }

    var body: some View {
        Group {
            switch feed.access {
            case .granted:
                HStack(alignment: .top, spacing: 16) {
                    grid.frame(width: 210)
                    agenda
                }
            case .unknown:
                NativeAppNotice(icon: "calendar", colors: Self.colors, title: "See your day in the notch",
                                detail: "Events are read from the macOS calendars on this Mac and stay on it.",
                                action: "Allow calendar access") { feed.request() }
            case .denied:
                NativeAppNotice(icon: "calendar.badge.exclamationmark", colors: Self.colors, title: "No access to calendars",
                                detail: "Switch NotchApps on in System Settings → Privacy & Security → Calendars.",
                                action: "Open System Settings") {
                    service.close(store: store)
                    PrivacyPane.open("Privacy_Calendars")
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { feed.refresh() }
    }

    /// The weeks of the shown month, padded with nils to full weeks.
    nonisolated static func days(of month: Date, calendar: Calendar) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: lead)
        days += (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private var grid: some View {
        let busy = Set(feed.entries.map { calendar.startOfDay(for: $0.start) })
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let ordered = (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
        return VStack(spacing: 4) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year())).font(IslandLamp.title(12.5)).foregroundStyle(IslandLamp.cream)
                Spacer()
                NativeAppButton(icon: "chevron.left", help: "Previous month") { shift(-1) }
                NativeAppButton(icon: "chevron.right", help: "Next month") { shift(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 1) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.35)).frame(height: 14)
                }
                ForEach(Array(Self.days(of: month, calendar: calendar).enumerated()), id: \.offset) { _, date in
                    if let date { cell(date, busy: busy.contains(date)) } else { Color.clear.frame(height: 28) }
                }
            }
        }
    }

    private func cell(_ date: Date, busy: Bool) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: day)
        let today = calendar.isDateInToday(date)
        return Button { day = date } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 11, weight: today || selected ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(selected ? Color.white : today ? Self.colors[0] : IslandLamp.cream.opacity(0.8))
                Circle().fill(busy ? (selected ? Color.white : Self.colors[0]) : Color.clear).frame(width: 3.5, height: 3.5)
            }
            .frame(width: 26, height: 28)
            .background(Circle().fill(selected ? Self.colors[1] : Color.clear).frame(width: 26, height: 26))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    private var agenda: some View {
        let shown = feed.entries.filter { calendar.isDate($0.start, inSameDayAs: day) }
        let name = calendar.isDateInToday(day) ? "Today" : calendar.isDateInTomorrow(day) ? "Tomorrow"
            : day.formatted(.dateTime.weekday(.wide).day().month())
        return VStack(spacing: 6) {
            NativeAppHeader(title: name, detail: shown.isEmpty ? nil : "\(shown.count)") {
                NativeAppButton(icon: "arrow.up.forward.app", help: "Open Calendar") {
                    service.close(store: store)
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    }
                }
            }
            if shown.isEmpty {
                Text("Nothing planned").font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.4))
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) { ForEach(shown) { row($0) } }
                }
            }
        }
    }

    private func row(_ entry: CalendarEntry) -> some View {
        let over = entry.end < Date()
        return HStack(spacing: 9) {
            Capsule().fill(Color(islandHex: entry.color) ?? Self.colors[0]).frame(width: 3, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                Text(entry.allDay ? "All day"
                     : "\(entry.start.formatted(date: .omitted, time: .shortened)) – \(entry.end.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.5))
            }
            Spacer(minLength: 4)
            if let link = entry.link, !over {
                NativeAppButton(icon: "video.fill", title: "Join", tint: Self.colors[1], help: "Join the meeting") {
                    service.close(store: store)
                    NSWorkspace.shared.open(link)
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandLamp.warm.opacity(0.06)))
        .opacity(over ? 0.5 : 1)
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }
}

/// A page of System Settings → Privacy & Security.
enum PrivacyPane {
    static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }
}
