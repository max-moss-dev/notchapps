import SwiftUI

/// The Claude app: the sessions as they run (and the recent ones), the tokens they spend, and the files that add Chubi to Claude.
struct IslandClaudeApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var usage = ClaudeUsageStore.shared
    @ObservedObject private var claude = ClaudeConnection.shared
    @AppStorage("claudeTab") private var tab = Tab.sessions.rawValue
    @AppStorage("claudePeriod") private var period = Period.today.rawValue
    /// The recent sessions stay folded away until asked for, every time the page comes up.
    @State private var showsRecent = false
    @Namespace private var chips
    @ObservedObject private var install = ClaudeInstallWatcher.shared
    /// The extension to install in Claude; without it (outside the built app) there is no Install tab.
    var extensionFile = ClaudeExtensionFile.bundled

    enum Tab: String, CaseIterable {
        case sessions, tokens, install
        var title: String {
            switch self {
            case .sessions: "Sessions"
            case .tokens: "Tokens"
            case .install: "Install"
            }
        }
        var icon: String {
            switch self {
            case .sessions: "terminal.fill"
            case .tokens: "chart.bar.xaxis"
            case .install: "puzzlepiece.extension.fill"
            }
        }
    }

    enum Period: String, CaseIterable {
        case today, week, month
        var title: String { self == .today ? "Today" : self == .week ? "7 days" : "30 days" }
        var days: Int { self == .today ? 1 : self == .week ? 7 : 30 }
        var chartDays: Int { self == .month ? 30 : 14 }
    }

    private var tabs: [Tab] { Tab.allCases.filter { $0 != .install || (extensionFile != nil && !install.state.extensionAdded) } }
    private var selected: Tab { Tab(rawValue: tab).flatMap { tabs.contains($0) ? $0 : nil } ?? .sessions }
    private var span: Period { Period(rawValue: period) ?? .today }

    var body: some View {
        let stats = usage.stats(days: span.days, chartDays: span.chartDays)
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(tabs, id: \.self) { item in
                    chip(item.title, icon: item.icon, selected: selected == item, id: "tab") {
                        withAnimation(OrcMotion.snappy) { tab = item.rawValue; service.expandedID = nil }
                    }
                }
                Spacer(minLength: 0)
                if selected == .tokens {
                    ForEach(Period.allCases, id: \.self) { item in
                        chip(item.title, icon: nil, selected: span == item, id: "period") {
                            withAnimation(OrcMotion.snappy) { period = item.rawValue }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 30)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    Group {
                        switch selected {
                        case .sessions: sessionsPage(stats)
                        case .tokens: tokensPage(stats)
                        case .install:
                            if let extensionFile { IslandClaudeInstallPage(file: extensionFile, service: service, store: store) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .modifier(IslandHeightReporter { height in
                        // The tabs' row above the list.
                        if let app = service.app(.claude, in: store) { service.resize(app, height: height + 40) }
                    })
                }
                .onChange(of: service.expandedID) { id in
                    guard let id else { return }
                    // Once the panel is measured and the island has grown, its row is brought into view.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        guard service.expandedID == id else { return }
                        withAnimation(IslandMotion.swipe) { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .padding(.top, 4)
        .task {
            claude.refresh()
            // New lines show up every few seconds while the page is open.
            while !Task.isCancelled {
                install.refresh()
                await usage.refresh()
                await usage.refreshLimits()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func chip(_ title: String, icon: String?, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(IslandLamp.cream.opacity(selected ? 1 : 0.6))
            .padding(.horizontal, 11)
            .frame(height: 25)
            .background {
                if selected {
                    Capsule().fill(ClaudeLook.tint.opacity(0.30))
                        .overlay(Capsule().strokeBorder(ClaudeLook.soft.opacity(0.35), lineWidth: 0.6))
                        .matchedGeometryEffect(id: id, in: chips)
                } else {
                    Capsule().fill(IslandLamp.warm.opacity(0.05))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Sessions

    @ViewBuilder private func sessionsPage(_ stats: ClaudeStats) -> some View {
        let live = service.sessionActivities
        let liveIDs = Set(live.compactMap { $0.content.sessionDestination?.session })
        let recent = stats.sessions.filter { !liveIDs.contains($0.id) }
        VStack(alignment: .leading, spacing: 8) {
            if !claude.connected { connectCard }
            if let file = extensionFile, !install.state.extensionAdded {
                ClaudeExtensionPromo(file: file, service: service, store: store)
            }
            if !live.isEmpty {
                section("Now")
                VStack(spacing: IslandGeometry.overviewSpacing) {
                    ForEach(live) { activity in
                        IslandActivityRow(activity: activity, app: nil, service: service, store: store)
                    }
                }
            }
            if !recent.isEmpty {
                recentHeader(min(recent.count, Self.recentShown))
                if showsRecent {
                    VStack(spacing: 1) {
                        ForEach(recent.prefix(Self.recentShown)) { session in recentRow(session) }
                    }
                    .transition(.opacity)
                }
            } else if live.isEmpty {
                placeholder(usage.loaded ? "No sessions in the last month" : "Reading your sessions…")
            }
        }
        // A recent session that starts running again moves up to "Now": its panel here is gone.
        .onChange(of: liveIDs) { ids in
            if ids.contains(where: { service.expandedID == IslandService.recentID($0) }) { service.expandedID = nil }
        }
    }

    private static let recentShown = 14

    private func recentHeader(_ count: Int) -> some View {
        Button {
            withAnimation(IslandMotion.swipe) {
                showsRecent.toggle()
                if !showsRecent, service.expandedID?.hasPrefix(IslandService.recentPrefix) == true { service.expandedID = nil }
            }
        } label: {
            HStack(spacing: 5) {
                section("Recent · \(count)")
                Image(systemName: showsRecent ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(IslandLamp.cream.opacity(0.42)).padding(.top, 2)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityValue(showsRecent ? "Shown" : "Hidden")
    }

    @ViewBuilder private func recentRow(_ session: ClaudeStats.Session) -> some View {
        let id = IslandService.recentID(session.id)
        let open = service.expandedID == id
        VStack(spacing: 0) {
            ClaudeSessionRow(session: session, open: open) {
                withAnimation(IslandMotion.swipe) { service.togglePanel(id) }
            }
            if open {
                IslandTaskPanel(task: Self.panelTask(for: session), indent: 40, service: service, store: store)
                    .id(id)
                    .transition(.opacity)
            }
        }
        .id(id)
    }

    /// A session that is not running now, as its panel shows it.
    static func panelTask(for session: ClaudeStats.Session, now: Date = Date()) -> SessionTask {
        let destination = AgentSessionDestination(source: "claude-code", session: session.id,
                                                  directory: session.info.directory,
                                                  transcriptPath: session.info.transcript)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        var content = IslandContent(title: session.info.name)
        content.level = .history
        content.sessionDestination = destination
        return SessionTask(id: IslandService.recentID(session.id), content: content, state: .done, destination: destination,
                          lastActive: formatter.localizedString(for: session.lastActivity, relativeTo: now))
    }

    /// Without the hooks the notch cannot see what runs: one button adds them.
    private var connectCard: some View {
        HStack(spacing: 12) {
            IslandMascot(mood: .happy).frame(width: 46, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("See sessions live").font(IslandLamp.title(13)).foregroundStyle(IslandLamp.cream)
                Text(claude.problem ?? "Adds the notch's hooks to Claude Code: progress, questions and finished replies.")
                    .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button { withAnimation(OrcMotion.snappy) { claude.set(true) } } label: {
                Text("Connect").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(Capsule().fill(LinearGradient(colors: [ClaudeLook.soft, ClaudeLook.deep], startPoint: .top, endPoint: .bottom)))
            }
            .buttonStyle(.plain)
            .focusable(false)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ClaudeLook.tint.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ClaudeLook.soft.opacity(0.22), lineWidth: 0.7))
    }

    // MARK: Tokens

    private func tokensPage(_ stats: ClaudeStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                figure("Tokens", TokenTally.short(stats.total.total), accent: true)
                figure("At API prices", Self.money(stats.cost) + (stats.unpriced ? "+" : ""))
                figure("Output", TokenTally.short(stats.total.output))
            }
            HStack(spacing: 12) {
                part("Input", stats.total.input)
                part("Cache read", stats.total.cacheRead)
                part("Cache write", stats.total.cacheWrite)
                Spacer(minLength: 0)
            }
            if !usage.limits.isEmpty {
                section("Plan limits")
                ForEach(usage.limits) { window in
                    bar(window.label, value: "\(Int(window.percent.rounded()))% · resets \(window.resets)",
                        share: window.percent / 100,
                        color: window.percent >= 90 ? Color(red: 1, green: 0.42, blue: 0.4)
                            : window.percent >= 70 ? Color(red: 1, green: 0.72, blue: 0.35) : Color(red: 0.45, green: 0.85, blue: 0.6))
                }
            }
            section("By day")
            ClaudeDayChart(days: stats.days)
                .frame(height: 78)
            if !stats.models.isEmpty {
                section("Models")
                let top = max(1, stats.models.first?.tally.total ?? 1)
                ForEach(stats.models.prefix(5)) { model in
                    bar(model.name, value: "\(TokenTally.short(model.tally.total)) · \(Self.money(model.cost))",
                        share: Double(model.tally.total) / Double(top), color: ClaudeLook.tint)
                }
            }
            if !stats.projects.isEmpty {
                section("Projects")
                let top = max(1, stats.projects.first?.tally.total ?? 1)
                ForEach(stats.projects.prefix(6)) { project in
                    bar(project.name, value: "\(TokenTally.short(project.tally.total)) · \(Self.money(project.cost))",
                        share: Double(project.tally.total) / Double(top), color: Color(red: 0.55, green: 0.62, blue: 1.0))
                        .help(project.id)
                }
            }
            if stats.total.total == 0 { placeholder(usage.loaded ? "Nothing spent in this period" : "Reading your sessions…") }
        }
    }

    static func money(_ dollars: Double) -> String {
        if dollars >= 100 { return String(format: "$%.0f", dollars) }
        return String(format: "$%.2f", dollars)
    }

    private func figure(_ title: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.5))
            Text(value).font(IslandLamp.title(22, .bold).monospacedDigit())
                .foregroundStyle(accent ? ClaudeLook.soft : IslandLamp.cream)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent ? ClaudeLook.tint.opacity(0.14) : IslandLamp.warm.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }

    private func part(_ title: String, _ value: Int) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(IslandLamp.cream.opacity(0.45))
            Text(TokenTally.short(value)).foregroundStyle(IslandLamp.cream.opacity(0.85)).monospacedDigit()
        }
        .font(.system(size: 11, weight: .medium))
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.42))
            .padding(.top, 2)
    }

    private func bar(_ title: String, value: String, share: Double, color: Color) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.85)).lineLimit(1)
                Spacer(minLength: 8)
                Text(value).font(.system(size: 11).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.55)).lineLimit(1)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(IslandLamp.warm.opacity(0.09))
                    Capsule().fill(color).frame(width: max(3, proxy.size.width * min(1, max(0, share))))
                }
            }
            .frame(height: 3.5)
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.45))
            .frame(maxWidth: .infinity, minHeight: 60)
    }
}

/// A session that is not running now: its name, where and when, and what it spent. A click opens its panel.
private struct ClaudeSessionRow: View {
    let session: ClaudeStats.Session
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ClaudeLook.soft)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ClaudeLook.tint.opacity(0.13)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.info.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(IslandLamp.cream.opacity(0.5)).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(TokenTally.short(session.tally.total)).font(IslandLamp.title(12, .semibold).monospacedDigit())
                        .foregroundStyle(IslandLamp.cream.opacity(0.9))
                    Text(IslandClaudeApp.money(session.cost)).font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(IslandLamp.cream.opacity(0.45))
                }
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : 0.55))
                    .frame(width: 26)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .padding(.horizontal, -6)
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help(session.info.directory ?? "")
        .accessibilityValue(open ? "Open" : "Closed")
    }

    private var icon: String {
        switch session.info.entrypoint {
        case "claude-desktop": "macwindow"
        case "claude-vscode": "chevron.left.forwardslash.chevron.right"
        default: "terminal.fill"
        }
    }

    private var detail: String {
        let project = session.info.directory.map { URL(fileURLWithPath: $0).lastPathComponent }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        let when = formatter.localizedString(for: session.lastActivity, relativeTo: Date())
        return [project, ClaudePricing.displayName(session.model), when].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Tokens per day as bars; the one under the pointer says its figures.
private struct ClaudeDayChart: View {
    let days: [ClaudeStats.Day]
    @State private var hovered: Date?

    var body: some View {
        let top = max(1, days.map(\.tally.total).max() ?? 1)
        let shown = days.first { $0.date == hovered } ?? days.last
        VStack(alignment: .leading, spacing: 4) {
            if let shown {
                Text("\(shown.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(TokenTally.short(shown.tally.total)) tokens · \(IslandClaudeApp.money(shown.cost))")
                    .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(IslandLamp.cream.opacity(0.65))
            }
            GeometryReader { proxy in
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(days) { day in
                        let share = CGFloat(day.tally.total) / CGFloat(top)
                        let lit = day.date == shown?.date
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(LinearGradient(colors: lit ? [ClaudeLook.soft, ClaudeLook.tint] : [ClaudeLook.tint.opacity(0.55), ClaudeLook.deep.opacity(0.5)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(height: max(day.tally.total > 0 ? 4 : 2, proxy.size.height * share))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onHover { if $0 { hovered = day.date } else if hovered == day.date { hovered = nil } }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens by day")
    }
}
