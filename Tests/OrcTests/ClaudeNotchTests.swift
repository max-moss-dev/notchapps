import AppKit
import Foundation
import Testing
@testable import Orc

private let flat = IslandGeometry(screenFrame: NSRect(x: 0, y: 0, width: 1680, height: 1050), notch: CGSize(width: 0, height: 24), hasNotch: false)
private let notched = IslandGeometry(screenFrame: NSRect(x: 0, y: 0, width: 1512, height: 982), notch: CGSize(width: 200, height: 32), hasNotch: true)

@Suite struct FloatingIslandTests {
    @Test func withoutANotchTheIslandFloatsBelowTheTopEdge() {
        #expect(flat.floating)
        #expect(flat.topInset >= 2)
        // The closed pill sits inside the menu bar.
        #expect(flat.topInset + flat.stripHeight <= flat.notch.height)
        let rect = flat.screenRect(for: flat.idleSize)
        #expect(rect.maxY == flat.screenFrame.maxY - flat.topInset)
        #expect(rect.midX == flat.screenFrame.midX)
    }

    @Test func underANotchTheIslandStartsAtTheTop() {
        #expect(!notched.floating)
        #expect(notched.topInset == 0)
        #expect(notched.stripHeight == 32)
        #expect(notched.idleSize == notched.notch)
    }

    @Test func theWindowHoldsTheLargestIsland() {
        for geometry in [flat, notched] {
            #expect(geometry.windowFrame.width >= geometry.widestWidth)
            #expect(geometry.windowFrame.height >= geometry.tallestHeight + geometry.topInset)
            #expect(geometry.windowFrame.maxY == geometry.screenFrame.maxY)
        }
    }

    @Test func aDraggedSizeStaysBetweenNormalAndItsLimits() throws {
        let normal = CGSize(width: flat.expandedWidth, height: 300)
        let huge = try #require(flat.resized(CGSize(width: 9000, height: 9000), normal: normal))
        #expect(huge.width == flat.widestWidth && huge.height == flat.tallestHeight)
        #expect(huge.width <= IslandGeometry.maxWidth && huge.height < flat.screenFrame.height * 0.7)
        // Never smaller than the page needs, however far it is pushed.
        #expect(flat.resized(CGSize(width: 1, height: 1), normal: normal) == nil)
    }

    @Test func theMagnetHoldsNearNormalThenLetsGoGently() throws {
        let normal = CGSize(width: 540, height: 300)
        func at(_ extra: CGFloat) -> CGSize? { flat.resized(CGSize(width: 540, height: 300 + extra), normal: normal) }
        #expect(at(IslandGeometry.snap) == nil)
        // Just past the hold it is still drawn back; past the pull it follows the pointer exactly.
        let near = try #require(at(IslandGeometry.snap + 30))
        #expect(near.height - 300 < IslandGeometry.snap + 30)
        #expect(at(IslandGeometry.pull + 20)?.height == 300 + IslandGeometry.pull + 20)
    }

    @Test func edgesGrowOutwardsAndDraggingDownAlsoWidens() {
        let start = NSPoint(x: 100, y: 100), end = NSPoint(x: 130, y: 60)
        #expect(IslandResizeEdge.right.growth(from: start, to: end, center: 500) == CGSize(width: 30, height: 40))
        #expect(IslandResizeEdge.left.growth(from: start, to: end, center: 500).width == -30)
        #expect(IslandResizeEdge.right.change(CGSize(width: 30, height: 40)) == CGSize(width: 60, height: 0))
        let down = IslandResizeEdge.bottom.change(CGSize(width: 0, height: 100))
        #expect(down.height == 100 && down.width == 100 * IslandResizeEdge.widthPerDrop)
        let pushedUp = IslandResizeEdge.body.change(CGSize(width: 20, height: -100))
        #expect(pushedUp.height == -100 && pushedUp.width < 0)
    }

    @MainActor @Test func draggingChangesTheSizeWithoutPinning() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        service.setOpen(true, store: store)
        service.beginResize(store: store)
        #expect(!service.pinned && service.magnetHeld)
        let before = service.size(in: store)
        service.drag(change: CGSize(width: 200, height: 220), store: store)
        #expect(!service.magnetHeld)
        service.endResize(store: store)
        #expect(!service.pinned && service.size(in: store) == CGSize(width: before.width + 200, height: before.height + 220))
        #expect(service.staysWhenPointerLeaves(in: store) && service.closesOnOutsideClick)
        // The pin comes and goes without touching the size.
        service.setPinned(true, store: store)
        service.setPinned(false, store: store)
        #expect(service.userSize != nil && service.isOpen)
        service.setOpen(false, store: store)
        #expect(service.userSize == nil && !service.waitsForPointer)
    }

    @MainActor @Test func lettingGoNearNormalSpringsAllTheWayBack() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        service.setOpen(true, store: store)
        service.beginResize(store: store)
        service.drag(change: CGSize(width: 0, height: IslandGeometry.release - 10), store: store)
        #expect(service.userSize != nil)
        service.endResize(store: store)
        #expect(service.userSize == nil)
    }

    @MainActor @Test func settingsStayWhenThePointerLeavesAndCloseOnAClickOutside() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        service.setOpen(true, store: store)
        service.setPinned(true, store: store)
        service.showingSettings = true
        #expect(service.staysWhenPointerLeaves(in: store) && service.closesOnOutsideClick)
        service.showingSettings = false
        #expect(!service.closesOnOutsideClick)
        service.setOpen(false, store: store)
        #expect(!service.pinned && !service.showingSettings)
    }

    @Test func onlyAHoverOpenedNotchClosesAsThePointerLeaves() {
        #expect(IslandOpenMode.allCases.filter(\.closesOnLeave) == [.hover, .delayed])
    }

    @MainActor @Test func aDoubleClickPinsAndLetsGoAndRestoresALargerIsland() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        service.doubleClick(store: store)
        #expect(!service.pinned && !service.isOpen)
        service.setOpen(true, store: store)
        service.doubleClick(store: store)
        #expect(service.pinned)
        service.doubleClick(store: store)
        #expect(!service.pinned && service.isOpen)
        for pinned in [false, true] {
            service.setPinned(pinned, store: store)
            service.beginResize(store: store)
            service.drag(change: CGSize(width: 200, height: 220), store: store)
            service.endResize(store: store)
            service.doubleClick(store: store)
            #expect(service.isOpen && !service.pinned && service.userSize == nil)
        }
        service.showingSettings = true
        service.doubleClick(store: store)
        #expect(!service.pinned)
    }

    @MainActor @Test func theClosedNotchShowsTheAppItWasClosedOnElseTheOldestProcess() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        let apps = service.islandApps(in: store)
        let first = UUID(), second = apps.first?.id
        service.update(appID: first, key: "a", content: IslandContent(title: "First"))
        var later = IslandContent(title: "Timer")
        later.endsAt = Date().addingTimeInterval(600)
        service.update(appID: UUID(), key: "b", content: later)
        #expect(service.compactActivity?.content.title == "First")
        // The test run has no bundled apps unless the environment names their folder.
        guard let second else { return }
        service.update(appID: second, key: "c", content: IslandContent(title: "Left"))
        #expect(service.compactActivity?.content.title == "First")
        service.setOpen(true, store: store, at: .app(second))
        service.setOpen(false, store: store)
        #expect(service.compactActivity?.content.title == "Left")
        service.setOpen(true, store: store, at: .launcher)
        service.setOpen(false, store: store)
        #expect(service.compactActivity?.content.title == "First")
    }

    @MainActor @Test func openInClaudeGoesToTheSessionAndClearsItsNotice() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        var opened: [AgentSessionDestination] = []
        service.openDestination = { opened.append($0) }
        let source = UUID()
        let destination = AgentSessionDestination(source: "claude-code", session: UUID().uuidString, directory: "/tmp")
        var content = IslandContent(title: "Claude: Done")
        content.level = .history
        content.sessionDestination = destination
        service.update(appID: source, key: "done-1", content: content)
        let row = service.activities.first { $0.appID == source }!
        service.openSession(destination, from: row, store: store)
        #expect(opened == [destination])
        #expect(!service.activities.contains { $0.appID == source })
        // A running session keeps its row.
        content.level = .live
        service.update(appID: source, key: "work-1", content: content)
        service.openSession(destination, from: service.activities.first { $0.appID == source }, store: store)
        #expect(service.activities.contains { $0.appID == source && $0.key == "work-1" })
    }

    @MainActor @Test func everySessionRowOpensTheSamePanelAndNothingElse() {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        var opened: [AgentSessionDestination] = []
        service.openDestination = { opened.append($0) }
        let source = UUID()
        let destination = AgentSessionDestination(source: "claude-code", session: UUID().uuidString, directory: "/tmp")
        func row(_ key: String, _ level: IslandContent.Level) -> IslandService.Activity {
            var content = IslandContent(title: key)
            content.level = level
            content.sessionDestination = destination
            service.update(appID: source, key: key, content: content)
            return service.activities.first { $0.appID == source && $0.key == key }!
        }
        let working = row("work-1", .live), done = row("done-2", .history), waiting = row("wait-3", .attention)
        #expect([working, done, waiting].allSatisfy(service.opensPanel))
        #expect(service.panelTask(for: working).state == .working && !service.panelTask(for: working).canReply)
        #expect(service.panelTask(for: done).state == .done && service.panelTask(for: done).canReply)
        #expect(service.panelTask(for: waiting).state == .waiting && service.panelTask(for: waiting).dismiss != nil)
        service.showPanel(for: working, store: store)
        #expect(service.isOpen && service.expandedID == working.id && !service.replyOpen)
        service.togglePanel(done.id)
        #expect(service.expandedID == done.id && service.replyOpen)
        #expect(opened.isEmpty)
        // A permission question names no destination of its own: it is the session's.
        var question = IslandContent(title: "allow Bash?")
        question.level = .attention
        service.update(appID: source, key: "ask-\(destination.session)", content: question)
        var running = IslandContent(title: "Claude")
        running.sessionDestination = destination
        service.update(appID: source, key: "work-\(destination.session)", content: running)
        let asked = service.activities.first { $0.key.hasPrefix("ask-") }!
        #expect(service.sessionDestination(for: asked) == destination)
    }

    @MainActor @Test func theIslandGrowsByWhatThePanelMeasures() {
        let service = IslandService(geometry: flat)
        let source = UUID()
        var content = IslandContent(title: "Claude: Done")
        content.level = .history
        content.fullText = "Short."
        service.update(appID: source, key: "done-1", content: content)
        let id = service.activities[0].id
        let closed = IslandGeometry.overviewHeight(service.rowContents(service.activities))
        service.togglePanel(id)
        #expect(IslandGeometry.overviewHeight(service.rowContents(service.activities)) == closed)
        service.reportPanelHeight(90.4, for: id)
        #expect(IslandGeometry.overviewHeight(service.rowContents(service.activities)) == closed + 91)
        // A panel that is no longer open says nothing.
        service.reportPanelHeight(300, for: "other")
        #expect(service.panelHeight == 91)
        service.togglePanel(id)
        #expect(service.panelHeight == 0)
        #expect(IslandGeometry.overviewHeight(service.rowContents(service.activities)) == closed)
    }

    @MainActor @Test func whatAMiniappSaysDuringAFlightWaitsForTheCard() {
        let service = IslandService(geometry: flat)
        let source = UUID()
        var content = IslandContent(title: "Focus")
        content.endsAt = Date().addingTimeInterval(600)
        let token = service.holdForFlight(source)
        #expect(!service.hasHeldNews(source))
        service.update(appID: source, key: "main", content: content)
        #expect(service.hasHeldNews(source) && !service.activities.contains { $0.appID == source })
        service.releaseFlight(source, token: token)
        #expect(service.activities.contains { $0.appID == source })
        // A ticking value on the same status is not news.
        service.holdForFlight(source)
        content.trailing = "09:59"
        service.update(appID: source, key: "main", content: content)
        #expect(!service.hasHeldNews(source))
        content.playing = false
        service.update(appID: source, key: "main", content: content)
        #expect(service.hasHeldNews(source))
    }

    @Test func theWaveLeavesTheIslandAndGrowsRounder() {
        let island = CGSize(width: 180, height: 34)
        let start = IslandWaveShape.radii(progress: 0, island: island, reach: 900)
        #expect(start == CGSize(width: 90, height: 17))
        let far = IslandWaveShape.radii(progress: 0.9, island: island, reach: 900)
        #expect(far.height > 700 && far.width / far.height < 1.2)
        #expect(IslandWaveShape.duration < IslandAlarmCue.lightDuration)
    }

    @MainActor @Test func aCountdownDrawsItsOwnRing() {
        let now = Date(timeIntervalSince1970: 10_000)
        var content = IslandContent(title: "Focus")
        content.endsAt = now.addingTimeInterval(300)
        #expect(!content.hasProgress)
        content.duration = 1200
        #expect(content.hasProgress && content.progress(at: now) == 0.75)
        #expect(content.progress(at: now.addingTimeInterval(900)) == 1)
    }

    @Test func eyesFollowThePointerAndStayInTheirSockets() {
        let eyes = CGPoint(x: 500, y: 500)
        #expect(MascotGaze.offset(from: eyes, to: eyes) == .zero)
        let right = MascotGaze.offset(from: eyes, to: CGPoint(x: 900, y: 500))
        #expect(right.width > 0 && abs(right.height) < 0.001)
        // The screen's y grows upward, the drawing's downward.
        let below = MascotGaze.offset(from: eyes, to: CGPoint(x: 500, y: 0))
        #expect(below.height > 0)
        // No jump as the pointer crosses the hero.
        let justLeft = MascotGaze.offset(from: eyes, to: CGPoint(x: 499, y: 500))
        let justRight = MascotGaze.offset(from: eyes, to: CGPoint(x: 501, y: 500))
        #expect(justRight.width - justLeft.width < 0.2)
        let far = MascotGaze.offset(from: eyes, to: CGPoint(x: 100_000, y: -100_000))
        #expect(abs(far.width) <= MascotGaze.reach.width && abs(far.height) <= MascotGaze.reach.height)
    }
}

@Suite struct ClaudeUsageTests {
    private func transcript(_ lines: [[String: Any]]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("claude-usage-\(UUID().uuidString)")
        let project = root.appendingPathComponent("-tmp-site")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try text.write(to: project.appendingPathComponent("s1.jsonl"), atomically: true, encoding: .utf8)
        return root
    }

    private func reply(_ id: String, output: Int, at date: Date) -> [String: Any] {
        ["type": "assistant", "sessionId": "s1", "requestId": "r-\(id)", "cwd": "/tmp/site", "entrypoint": "cli",
         "timestamp": ISO8601DateFormatter().string(from: date),
         "message": ["id": id, "model": "claude-sonnet-5-5",
                     "usage": ["input_tokens": 100, "output_tokens": output, "cache_read_input_tokens": 1000,
                               "cache_creation_input_tokens": 300, "cache_creation": ["ephemeral_1h_input_tokens": 200]]]]
    }

    @Test func aStreamedReplyCountsOnceWithItsLargestOutput() async throws {
        let now = Date()
        let root = try transcript([reply("a", output: 1, at: now), reply("a", output: 50, at: now), reply("b", output: 7, at: now),
                                   ["type": "custom-title", "sessionId": "s1", "customTitle": "Pricing page"]])
        let reader = ClaudeTranscripts(root: root)
        let result = await reader.read(now: now)
        #expect(result.replies.count == 2)
        #expect(result.replies.map(\.tally.output).sorted() == [7, 50])
        #expect(result.replies[0].tally.cacheWrite1h == 200 && result.replies[0].tally.cacheWrite5m == 100)
        #expect(result.sessions["s1"]?.name == "Pricing page")
        // A second look reads nothing twice.
        let again = await reader.read(now: now)
        #expect(again.replies.count == 2)
    }

    @Test func statsSumTheChosenDaysByModelAndProject() {
        let now = Date()
        let tally = TokenTally(input: 1_000_000, output: 1_000_000)
        let replies = [ClaudeReply(date: now, session: "a", model: "claude-sonnet-5-5", tally: tally),
                       ClaudeReply(date: now.addingTimeInterval(-3 * 86400), session: "b", model: "claude-opus-5-5", tally: tally)]
        let info = ["a": ClaudeSessionInfo(directory: "/tmp/site")]
        let today = ClaudeStats.make(replies: replies, sessions: info, days: 1, chartDays: 14, now: now)
        #expect(today.total.total == 2_000_000)
        #expect(abs(today.cost - 12) < 0.001)
        #expect(today.projects.first?.name == "site")
        #expect(today.days.count == 14)
        // Recent sessions are listed even when the period leaves them out.
        #expect(today.sessions.map(\.id) == ["a", "b"])
        let week = ClaudeStats.make(replies: replies, sessions: info, days: 7, chartDays: 14, now: now)
        #expect(abs(week.cost - 36) < 0.001)
        #expect(week.models.count == 2)
    }

    @Test func pricesMatchTheLongestModelName() {
        #expect(ClaudePricing.price(for: "claude-sonnet-5-5")?.cacheRead == 0.10)
        #expect(ClaudePricing.price(for: "claude-sonnet-5")?.cacheRead == 0.20)
        #expect(ClaudePricing.price(for: "claude-haiku-4-5-20251001")?.output == 5)
        #expect(ClaudePricing.price(for: "gpt-6") == nil)
        #expect(ClaudePricing.displayName("claude-opus-5-5") == "Opus 5.5")
        #expect(ClaudePricing.displayName("claude-haiku-4-5-20251001") == "Haiku 4.5")
        #expect(TokenTally.short(950) == "950" && TokenTally.short(12_400) == "12.4K" && TokenTally.short(3_200_000) == "3.2M")
    }

    @Test func planLimitsAreReadFromTheCommandsText() {
        let windows = ClaudeUsageStore.parseLimits("""
        Current session: 22% used · resets Nov 2 at 1:09pm (Europe/Zagreb)
        Current week (all models): 4% used · resets Nov 9 at 12:59am (Europe/Zagreb)
        """)
        #expect(windows.map(\.label) == ["5-hour limit", "Weekly · all models"])
        #expect(windows.first?.percent == 22)
        #expect(ClaudeUsageStore.parseLimits("Estimated cost: $0.00").isEmpty)
    }
}

@Suite struct NowPlayingTests {
    @Test func readsTheSystemsDictionary() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let track = try #require(NowPlayingTrack.parse([
            "kMRMediaRemoteNowPlayingInfoTitle": "Song", "kMRMediaRemoteNowPlayingInfoArtist": "Band",
            "kMRMediaRemoteNowPlayingInfoDuration": 200.0, "kMRMediaRemoteNowPlayingInfoElapsedTime": 10.0,
            "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1.0, "kMRMediaRemoteNowPlayingInfoTimestamp": now,
        ], playing: true, now: now))
        #expect(track.title == "Song" && track.artist == "Band" && track.playing)
        #expect(track.position(at: now.addingTimeInterval(5)) == 15)
        #expect(track.position(at: now.addingTimeInterval(999)) == 200)
        #expect(NowPlayingTrack.parse([:], playing: true) == nil)
    }
}

@Suite struct ShelfTests {
    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)") }

    @MainActor @Test func keepsACopyUnderItsOwnNameAndRemembersIt() async throws {
        let root = temp(), source = temp().appendingPathComponent("Notes.txt")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "hello".write(to: source, atomically: true, encoding: .utf8)
        let shelf = ShelfStore(root: root)
        let item = try await shelf.add(file: source)
        #expect(item.name == "Notes.txt" && item.kind == "file" && item.bytes == 5)
        let kept = try #require(shelf.url(for: item))
        #expect(kept.lastPathComponent == "Notes.txt" && kept != source)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(ShelfStore(root: root).items.map(\.id) == [item.id])
    }

    @MainActor @Test func aLinkIsKeptOnceAndRemoved() throws {
        let shelf = ShelfStore(root: temp())
        let url = try #require(URL(string: "https://claude.ai/new"))
        try shelf.add(link: url, title: "Claude")
        let item = try shelf.add(link: url, title: "Claude")
        #expect(shelf.items.count == 1)
        try shelf.remove(item)
        #expect(shelf.items.isEmpty)
    }

    @Test func namesCannotLeaveTheirFolder() {
        #expect(!ShelfStore.safeName("../../etc/passwd").contains("/"))
        #expect(ShelfStore.safeName(".zshrc") == "file.zshrc")
        #expect(ShelfStore.safeName(String(repeating: "a", count: 400) + ".png").hasSuffix(".png"))
        #expect(ShelfStore.kind(ofExtension: "PNG") == "image" && ShelfStore.kind(ofExtension: "m4a") == "audio")
        #expect(ShelfStore.kind(ofExtension: "") == "file")
    }

    @MainActor @Test func onlyWebAddressesBecomeLinks() {
        #expect(IslandDropPasteboard.webURL("https://example.com/a") != nil)
        #expect(IslandDropPasteboard.webURL("some dragged words") == nil)
        #expect(IslandDropPasteboard.webURL("file:///etc/hosts") == nil)
    }

    @Test func thePadGrowsAsTheFileComesCloser() {
        let idle = CGSize(width: 76, height: 21)
        #expect(IslandDropZone.size(proximity: 0, armed: false, notch: idle) == idle)
        let full = IslandDropZone.size(proximity: 1, armed: false, notch: idle)
        #expect(full.width == IslandDropZone.padWidth && full.height == idle.height + IslandDropZone.padBody)
        let pad = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(IslandDropZone.proximity(pointer: CGPoint(x: 50, y: 25), fullPad: pad) == 1)
        #expect(IslandDropZone.proximity(pointer: CGPoint(x: 900, y: 25), fullPad: pad) == 0)
    }
}

/// Uses apps of the shared store, so it only looks at what the island does with them.
@Suite struct RunningAppsTests {
    @MainActor @Test func onlyRunningAppsAreSwipedAndClosingTakesOneOut() throws {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        let apps = service.islandApps(in: store)
        // The test run has no bundled apps unless the environment names their folder.
        guard let app = apps.first else { return }
        #expect(service.swipePages(in: store).isEmpty)
        service.setOpen(true, store: store, at: .launcher)
        service.launch(app.id, store: store)
        #expect(service.swipePages(in: store) == [.app(app.id)])
        service.closeApp(app.id, store: store)
        #expect(service.swipePages(in: store).isEmpty && service.displayedPage(in: store) == .launcher)
    }
}

@Suite struct DeleteClaudeAppTests {
    @MainActor @Test func onlyClaudeMadeAppsCanBeDeleted() throws {
        let store = AppStore.shared
        let bundled = MiniAppDefinition(id: UUID(), kind: "runtimeWeb", name: "Memory", details: "", source: .runtimeWeb, icon: "",
                                        promptTemplate: "", worker: .claude, model: "", provider: "", projectPath: "",
                                        runtimeID: "running-apps", runtimeWebManifest: nil, runtimeFolderPath: "/tmp/running-apps",
                                        runtimeVersionToken: nil)
        #expect(!store.isDeletable(bundled))
        #expect(store.deleteClaudeApp(bundled) == nil)
        // A Claude id outside NotchApps' own folder is not ours to delete.
        var elsewhere = bundled
        elsewhere.runtimeID = "claude-demo"
        elsewhere.runtimeFolderPath = "/tmp/claude-demo"
        #expect(!store.isDeletable(elsewhere))
    }

    private struct Refused: Error {}

    @MainActor @Test func theTileMenuHasOnlyHideAndDelete() throws {
        let store = AppStore.shared
        let id = "claude-menu-test-\(UUID().uuidString.prefix(8).lowercased())"
        let folder = PersistenceStore().stateURL.deletingLastPathComponent()
            .appendingPathComponent("\(ClaudeMiniApps.directoryName)/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            store.reloadRuntimeMiniApps(announceInChat: false)
        }
        let page = "<!-- notchapps-name \(Data("Menu test".utf8).base64EncodedString()) -->\n<p>test</p>"
        try page.write(to: folder.appendingPathComponent(ClaudeMiniApps.entryName), atomically: true, encoding: .utf8)
        store.reloadRuntimeMiniApps(announceInChat: false)
        let app = try #require(store.allMiniApps.first { $0.runtimeID == id })
        let items = IslandAppMenu.items(for: app.id, store: store)
        #expect(items.map(\.title) == ["Hide", "Delete"] && items.map(\.icon) == ["eye.slash", "trash"])
        defer { store.setHiddenFromLauncher(app, hidden: false) }
        items[0].run()
        #expect(store.isHiddenFromLauncher(app))
        // An app that is not made by Claude can only be hidden.
        if let bundled = store.allMiniApps.first(where: { $0.runtimeID == "media" }) {
            #expect(IslandAppMenu.items(for: bundled.id, store: store).map(\.title) == ["Hide"])
        }
        #expect(IslandAppMenu.items(for: UUID(), store: store).isEmpty)
    }

    @MainActor @Test func theAppGoesAtOnceAndComesBackWhenItCannotBeTrashed() async throws {
        let store = AppStore.shared
        let id = "claude-delete-test-\(UUID().uuidString.prefix(8).lowercased())"
        let folder = PersistenceStore().stateURL.deletingLastPathComponent()
            .appendingPathComponent("\(ClaudeMiniApps.directoryName)/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            store.reloadRuntimeMiniApps(announceInChat: false)
        }
        let page = "<!-- notchapps-name \(Data("Delete test".utf8).base64EncodedString()) -->\n<p>test</p>"
        try page.write(to: folder.appendingPathComponent(ClaudeMiniApps.entryName), atomically: true, encoding: .utf8)
        store.reloadRuntimeMiniApps(announceInChat: false)
        func listed() -> MiniAppDefinition? { store.allMiniApps.first { $0.runtimeID == id } }
        let app = try #require(listed())

        let refused = try #require(store.deleteClaudeApp(app) { _ in throw Refused() })
        // Gone before any file is touched, and a reload meanwhile does not bring it back.
        #expect(listed() == nil)
        store.reloadRuntimeMiniApps(announceInChat: false)
        #expect(listed() == nil)
        await #expect(throws: Refused.self) { try await refused.value }
        #expect(listed() != nil)

        let removal = try #require(store.deleteClaudeApp(app) { try FileManager.default.removeItem(at: $0) })
        #expect(listed() == nil)
        try await removal.value
        #expect(listed() == nil && !FileManager.default.fileExists(atPath: folder.path))
    }
}

@Suite struct ClaudeAppIconTests {
    @Test func theNameChoosesTheSymbol() {
        #expect(ClaudeMiniApps.icon(id: "claude-xpomodoro", name: "pomodoro") == "timer")
        #expect(ClaudeMiniApps.icon(id: "claude-notepad", name: "Записник") == "note.text")
        #expect(ClaudeMiniApps.icon(id: "claude-thing", name: "Thing") == "sparkles")
    }
}

@Suite struct ClaudeSessionDetailTests {
    private func transcript(_ entries: [[String: Any]]) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-detail-\(UUID().uuidString).jsonl")
        let text = try entries.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }

    private func user(_ content: Any, meta: Bool = false) -> [String: Any] {
        ["type": "user", "isMeta": meta, "cwd": "/tmp/site", "gitBranch": "feature/prices", "entrypoint": "claude-desktop",
         "timestamp": "2026-11-29T10:00:00.000Z", "message": ["role": "user", "content": content]]
    }

    private func assistant(_ blocks: [[String: Any]]) -> [String: Any] {
        ["type": "assistant", "cwd": "/tmp/site", "message": ["model": "claude-sonnet-5-5", "content": blocks]]
    }

    @Test func readsWhatWasAskedWhereAndWhatRanLast() throws {
        let path = try transcript([
            user("<system-reminder>\nrules\n</system-reminder>", meta: false),
            user("Build the pricing page"),
            assistant([["type": "tool_use", "name": "Bash", "input": ["command": "ls"]]]),
            user([["type": "tool_result", "content": "ok"]]),
            assistant([["type": "text", "text": "Done with the first pass."]]),
            ["type": "ai-title", "aiTitle": "Pricing page"],
            user([["type": "text", "text": "Now add a yearly plan"]]),
            assistant([["type": "text", "text": "Reading the plans."]]),
            assistant([["type": "tool_use", "name": "Read", "input": ["file_path": "/tmp/site/plans.ts"]]]),
            assistant([["type": "tool_use", "name": "Bash", "input": ["command": "npm test\necho done"]]]),
        ])
        let detail = try #require(ClaudeSessionDetail.read(transcript: path))
        #expect(detail.title == "Pricing page")
        #expect(detail.firstPrompt == "Build the pricing page")
        #expect(detail.latestPrompt == "Now add a yearly plan")
        #expect(detail.directory == "/tmp/site" && detail.branch == "feature/prices" && detail.entrypoint == "claude-desktop")
        #expect(detail.startedAt != nil && detail.model == "claude-sonnet-5-5")
        #expect(detail.lastText == "Reading the plans.")
        #expect(detail.steps == ["Read: plans.ts", "Bash: npm test"])
    }

    @Test func aSingleRequestIsNotRepeatedAndALongSessionIsReadAtBothEnds() throws {
        let filler = String(repeating: "x", count: 4_000)
        var entries: [[String: Any]] = [user("First request")]
        for _ in 0..<500 { entries.append(user([["type": "tool_result", "content": filler]])) }
        entries.append(assistant([["type": "text", "text": "The end."]]))
        let detail = try #require(ClaudeSessionDetail.read(transcript: try transcript(entries)))
        #expect(detail.firstPrompt == "First request" && detail.latestPrompt == nil)
        #expect(detail.lastText == "The end.")
        #expect(ClaudeSessionDetail.read(transcript: "/nonexistent") == nil)
        #expect(ClaudeSessionDetail.read(transcript: nil) == nil)
    }

    @Test func aRequestKnownOnlyFromTheQueueIsShown() throws {
        let path = try transcript([
            ["type": "queue-operation", "operation": "enqueue", "content": "<relay from=\"c\"><note>Fix the panel</note></relay>"],
            user("<relay from=\"c\"><note>Fix the panel</note></relay>", meta: true),
            assistant([["type": "text", "text": "Looking."]]),
            ["type": "queue-operation", "operation": "enqueue", "content": "Also the header"],
        ])
        let detail = try #require(ClaudeSessionDetail.read(transcript: path))
        #expect(detail.firstPrompt == "Fix the panel" && detail.latestPrompt == "Also the header")
        #expect(detail.lastText == "Looking.")
    }

    @Test func promptsLoseTheirWrappers() {
        #expect(ClaudeSessionDetail.plain("<relay from=\"a\"><note>Fix the bug</note></relay>") == "Fix the bug")
        #expect(ClaudeSessionDetail.plain("<system-reminder>x</system-reminder>\nHello <b>") == "Hello <b>")
        #expect(ClaudeSessionDetail.plain("<command-name>/clear</command-name>") == nil)
        #expect(ClaudeSessionDetail.plain("[Request interrupted by user]") == nil)
    }
}
