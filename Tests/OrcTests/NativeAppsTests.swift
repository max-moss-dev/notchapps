import AppKit
import Foundation
import Testing
@testable import Orc

private let flat = IslandGeometry(screenFrame: NSRect(x: 0, y: 0, width: 1680, height: 1050), notch: CGSize(width: 0, height: 24),
                                  hasNotch: false)

private func bundledFixture(_ id: String) -> MiniAppDefinition {
    MiniAppDefinition(id: UUID(), kind: "runtimeWeb", name: id, details: "", source: .runtimeWeb, icon: "", promptTemplate: "",
                      worker: .claude, model: "", provider: "", projectPath: "", runtimeID: id, runtimeWebManifest: nil,
                      runtimeFolderPath: "/tmp/\(id)", runtimeVersionToken: nil)
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("native-apps-\(UUID().uuidString)", isDirectory: true)
}

@Suite struct NativeAppFileTests {
    @Test func aFileIsForTheUserOnlyAndAnUnreadableOneIsSetAsideNotOverwritten() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NativeAppFile<[String]>("list.json", folder: folder)
        file.save(["kept"])
        #expect(file.load() == ["kept"])
        let mode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try Data("not json".utf8).write(to: file.url)
        #expect(file.load() == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 1 && names[0].contains("unreadable"))
    }
}

@MainActor
@Suite struct TasksTests {
    @Test func oneTaskRunsAtATimeAndKeepsItsTime() {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = NativeAppFile<TasksStore.Saved>("tasks.json", folder: folder)
        let tasks = TasksStore(file: file)
        var shown: [IslandContent?] = []
        tasks.publish = { shown.append($0) }
        #expect(!tasks.add("   "))
        #expect(tasks.add("  Write   report ") && tasks.add("Call"))
        let first = tasks.tasks[0].id, second = tasks.tasks[1].id
        #expect(tasks.tasks[0].title == "Write report")
        let start = Date(timeIntervalSince1970: 1_000)
        tasks.start(first, now: start)
        tasks.start(second, now: start.addingTimeInterval(60))
        #expect(tasks.running?.id == second)
        #expect(tasks.saved.tasks[0].spent == 60)
        // Running again, the notch counts the earlier time too.
        tasks.start(first, now: start.addingTimeInterval(100))
        #expect(shown.last??.startedAt == start.addingTimeInterval(40))
        #expect(TasksStore(file: file).running?.id == first)
        tasks.perform("done")
        #expect(tasks.running == nil && shown.last! == nil)
        #expect(tasks.tasks.last?.id == first && tasks.tasks.last?.done == true)
        tasks.start(first)
        #expect(tasks.running == nil)
        tasks.clearDone()
        #expect(tasks.tasks.map(\.id) == [second])
        #expect(TasksStore.clock(3_725) == "1:02:05" && TasksStore.clock(65) == "1:05")
    }
}

@Suite struct CalendarTests {
    @Test func theNotchCountsDownOnlyToWhatIsAboutToStart() {
        let now = Date(timeIntervalSince1970: 100_000)
        func entry(_ id: String, in seconds: TimeInterval, allDay: Bool = false) -> CalendarEntry {
            CalendarEntry(id: id, title: id, start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 1800), allDay: allDay)
        }
        let entries = [entry("later", in: 3600), entry("soon", in: 300), entry("day", in: 60, allDay: true), entry("sooner", in: 120)]
        #expect(CalendarFeed.upcoming(entries, now: now)?.id == "sooner")
        #expect(CalendarFeed.upcoming([entry("started", in: -60)], now: now)?.id == "started")
        #expect(CalendarFeed.upcoming([entry("old", in: -600), entry("far", in: 3600)], now: now) == nil)
    }

    @Test func aMeetingLinkIsFoundWhereverItWasPut() {
        #expect(CalendarFeed.meetingLink(in: [nil, "Room 3", "Join: https://us02web.zoom.us/j/123 thanks"])?.host == "us02web.zoom.us")
        #expect(CalendarFeed.meetingLink(in: ["https://meet.google.com/abc-defg-hij"]) != nil)
        #expect(CalendarFeed.meetingLink(in: ["https://example.com/zoom.us", "http://zoom.us/j/1", "https://notzoom.us/j/1"]) == nil)
    }

    @MainActor @Test func aMonthIsLaidOutInFullWeeks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        // November 2026 starts on a Sunday: the last day of a week that begins on Monday.
        let days = IslandCalendarApp.days(of: Date(timeIntervalSince1970: 1_795_000_000), calendar: calendar)
        #expect(days.count == 42)
        #expect(days.prefix(6).allSatisfy { $0 == nil } && days[6] != nil)
        #expect(days.compactMap { $0 }.count == 30)
    }
}

@MainActor
@Suite struct ClipboardTests {
    private func history(_ folder: URL, _ board: NSPasteboard) -> ClipboardHistory {
        let defaults = UserDefaults(suiteName: "clipboard-test-\(UUID().uuidString)")!
        let history = ClipboardHistory(folder: folder, pasteboard: board, defaults: defaults)
        history.announce = { _ in }
        return history
    }

    @Test func newCopiesStayUnseenUntilLookedAt() {
        let folder = temporaryFolder()
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let kept = history(folder, board)
        var announced: [String] = []
        kept.announce = { announced.append($0.text) }
        for text in ["one", "two"] {
            board.clearContents()
            board.setString(text, forType: .string)
            kept.check()
        }
        #expect(announced == ["one", "two"])
        #expect(kept.unseenCount == 2)
        // Unseen survives a restart.
        #expect(history(folder, board).unseenCount == 2)
        // Copying again from the history is not news.
        #expect(kept.copy(kept.items[1]))
        #expect(kept.unseenCount == 1 && kept.items[0].text == "one" && !kept.items[0].isUnseen)
        kept.markAllSeen()
        #expect(kept.unseenCount == 0 && history(folder, board).unseenCount == 0)
    }

    @Test func copyTimesReadAsRelative() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 14, minute: 0))!
        #expect(ClipTime.label(now.addingTimeInterval(-20), now: now, calendar: calendar) == "just now")
        #expect(ClipTime.label(now.addingTimeInterval(-12 * 60), now: now, calendar: calendar) == "12m ago")
        #expect(ClipTime.label(now.addingTimeInterval(-3 * 3600), now: now, calendar: calendar) == "3h ago")
        #expect(ClipTime.label(now.addingTimeInterval(-15 * 3600), now: now, calendar: calendar).hasPrefix("yesterday "))
    }

    @Test func copiedThingsAreKeptSecretsAreNot() {
        let folder = temporaryFolder()
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let kept = history(folder, board)
        func copy(_ text: String, also type: String? = nil) {
            board.clearContents()
            board.setString(text, forType: .string)
            if let type { board.setString("", forType: .init(type)) }
            kept.check()
        }
        copy("first")
        copy("https://example.com/page")
        copy("hunter2", also: "org.nspasteboard.ConcealedType")
        copy("first")
        #expect(kept.items.map(\.text) == ["first", "https://example.com/page"])
        #expect(kept.items[1].kind == .link)
        kept.paused = true
        copy("while paused")
        #expect(kept.items.count == 2)
        kept.paused = false
        #expect(kept.copy(kept.items[1]))
        #expect(board.string(forType: .string) == "https://example.com/page" && kept.items[0].kind == .link)
        kept.check()
        #expect(kept.items.count == 2)
        #expect(history(folder, board).items.count == 2)
        kept.clear()
        #expect(history(folder, board).items.isEmpty)
    }

    @Test func theHistoryIsLimitedAndDropsOldPictures() throws {
        let folder = temporaryFolder()
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let kept = history(folder, board)
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        board.clearContents()
        board.setData(image.representation(using: .png, properties: [:]), forType: .png)
        kept.check()
        let name = try #require(kept.items.first?.imageFile)
        #expect(kept.items.first?.text == "4 × 3")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        for number in 0..<ClipboardHistory.limit { kept.keep(ClipItem(kind: .text, text: "\(number)")) }
        #expect(kept.items.count == ClipboardHistory.limit)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
    }
}

@MainActor
@Suite struct RecordingLibraryTests {
    @Test func onlyFinishedVideosAreListed() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RecordingLibrary(folder: folder)
        library.reload()
        #expect(library.recordings.isEmpty)
        let writing = try library.newFile()
        #expect(writing.lastPathComponent.hasPrefix("Screen ") && writing.pathExtension == "mov")
        try Data([0]).write(to: writing)
        try Data([0]).write(to: folder.appendingPathComponent("done.mp4"))
        try Data([0]).write(to: folder.appendingPathComponent("notes.txt"))
        library.reload(skipping: writing)
        #expect(library.recordings.map(\.url.lastPathComponent) == ["done.mp4"])
    }
}

@MainActor
@Suite struct HidingAppsTests {
    @Test func anAppLeavesTheLauncherAndComesBack() throws {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        let claudeMade = bundledFixture("claude-fixture")
        #expect(store.canHideFromLauncher(claudeMade))
        let bundled = bundledFixture("mirror")
        #expect(store.canHideFromLauncher(bundled) && bundled.nativeApp == .mirror)
        defer { store.setHiddenFromLauncher(bundled, hidden: false) }
        store.setHiddenFromLauncher(bundled, hidden: true)
        #expect(store.isHiddenFromLauncher(bundled))
        #expect(!service.launcherApps(in: store).contains { $0.runtimeID == "mirror" })
        store.setHiddenFromLauncher(bundled, hidden: false)
        #expect(!store.isHiddenFromLauncher(bundled))
    }

    @Test func everyBundledAppHasItsOwnPage() {
        #expect(NativeApp.allCases.allSatisfy { NativeApp.launcherOrder.contains($0.runtimeID) })
    }
}

@MainActor
@Suite struct IdleHoverTests {
    @Test func leavingTheHeroWaitsAMomentSoItCannotFlicker() async throws {
        let service = IslandService(geometry: flat)
        service.setIdleHover(true)
        service.setIdleHover(false)
        #expect(service.idleHover)
        service.setIdleHover(true)
        try await Task.sleep(nanoseconds: UInt64((IslandService.idleLeaveGrace + 0.15) * 1_000_000_000))
        #expect(service.idleHover)
        service.setIdleHover(false)
        try await Task.sleep(nanoseconds: UInt64((IslandService.idleLeaveGrace + 0.15) * 1_000_000_000))
        #expect(!service.idleHover)
    }
}

@MainActor
@Suite struct BrightnessHUDTests {
    @Test func automaticBrightnessStaysQuiet() {
        // Read on the owner's Mac with automatic brightness on and nobody touching it, one look every 0.3 s.
        let drift: [Float] = [0.75, 0.749, 0.7441, 0.7383, 0.7354, 0.7295, 0.7266, 0.7207, 0.7168, 0.7139, 0.709, 0.7051,
                              0.6807, 0.6738, 0.668, 0.6621, 0.6553, 0.6504, 0.6445, 0.6396, 0.6338, 0.6289, 0.624,
                              0.6182, 0.6104, 0.6045, 0.5977, 0.5928, 0.5869, 0.5811, 0.5762, 0.5732]
        // (0.7051 → 0.6807 is the gap between the two readings, not one step.)
        for (last, value) in zip(drift, drift.dropFirst()) where last != 0.7051 {
            #expect(!SystemHUD.showsBrightness(from: last, to: value), "\(last) → \(value)")
        }
    }

    @Test func aPressOfABrightnessKeyShows() {
        #expect(SystemHUD.showsBrightness(from: 0.5, to: 0.5625))
        #expect(SystemHUD.showsBrightness(from: 0.5, to: 0.4375))
        #expect(SystemHUD.showsBrightness(from: 0.5, to: 0.5156))
    }
}

@Suite struct RecordingStopTests {
    private func activity(_ appID: UUID, key: String, actions: [String] = ["stop"]) -> IslandService.Activity {
        var content = IslandContent(icon: "record.circle.fill", title: "Recording")
        content.startedAt = Date()
        content.actions = actions.map { .init(id: $0, title: $0) }
        return IslandService.Activity(appID: appID, key: key, content: content, updatedAt: Date())
    }

    @Test func onlyTheRecordersRunningRecordingGetsAStop() {
        let recorder = UUID(), other = UUID()
        let rows = [activity(other, key: ScreenRecorder.activityKey), activity(recorder, key: "else"),
                    activity(recorder, key: ScreenRecorder.activityKey)]
        #expect(IslandService.recording(in: rows, recorder: recorder)?.id == rows[2].id)
        #expect(IslandService.recording(in: Array(rows.prefix(2)), recorder: recorder) == nil)
        #expect(IslandService.recording(in: rows, recorder: nil) == nil)
        #expect(IslandService.recording(in: [activity(recorder, key: ScreenRecorder.activityKey, actions: [])], recorder: recorder) == nil)
    }

    @MainActor @Test func theRightEarMakesRoomForTheStop() {
        var content = IslandContent(title: "Song")
        content.startedAt = Date().addingTimeInterval(-65)
        let without = IslandService.ears(for: content), with = IslandService.ears(for: content, stop: true)
        #expect(with.left == without.left)
        #expect(with.right > without.right)
        #expect(with.right >= IslandGeometry.notchGap + IslandService.valueWidth(content) + IslandGeometry.chipSpacing
                + IslandGeometry.recordingStop + IslandGeometry.earPadding)
    }
}

@Suite struct RunningStripTests {
    @Test func aLongRowKeepsTheWayToAllAppsAndThePageOnScreen() {
        let apps = (0..<9).map { _ in IslandService.Page.app(UUID()) }
        let pages = [IslandService.Page.launcher] + apps
        for current in apps + [.launcher] {
            let shown = IslandRunningStrip.shown(pages, current: current)
            #expect(shown.count == IslandRunningStrip.most && shown.first == .launcher && shown.contains(current))
        }
        #expect(IslandRunningStrip.shown(Array(pages.prefix(3)), current: .launcher).count == 3)
    }
}
