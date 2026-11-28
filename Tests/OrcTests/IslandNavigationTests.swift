import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Orc

private let flat = IslandGeometry(screenFrame: NSRect(x: 0, y: 0, width: 1680, height: 1050), notch: CGSize(width: 0, height: 24),
                                  hasNotch: false)

/// Uses apps of the shared store, so it only looks at what the island does with them.
@Suite struct LauncherNavigationTests {
    @MainActor @Test func theAppsListIsLeftOfTheFirstRunningApp() throws {
        let store = AppStore.shared
        let service = IslandService(geometry: flat)
        let apps = service.islandApps(in: store)
        // The test run has no bundled apps unless the environment names their folder.
        guard apps.count > 1 else { return }
        let first = IslandService.Page.app(apps[0].id), second = IslandService.Page.app(apps[1].id)
        service.setOpen(true, store: store, at: .launcher)
        service.launch(apps[0].id, store: store)
        service.launch(apps[1].id, store: store)
        service.step(-1, store: store)
        #expect(service.displayedPage(in: store) == first)
        service.step(-1, store: store)
        #expect(service.displayedPage(in: store) == .launcher)
        // Nothing further left; to the right is the first running page again.
        service.step(-1, store: store)
        #expect(service.displayedPage(in: store) == .launcher)
        service.step(1, store: store)
        #expect(service.displayedPage(in: store) == first)
        // Leaving the list goes back to where it was opened from.
        service.step(1, store: store)
        service.select(.launcher, store: store)
        service.leaveLauncher(store: store)
        #expect(service.displayedPage(in: store) == second)
        // An app closed meanwhile is not returned to.
        service.select(.launcher, store: store)
        service.closeApp(apps[1].id, store: store)
        service.leaveLauncher(store: store)
        #expect(service.displayedPage(in: store) == first)
    }
}

@Suite struct IslandScrollProbeTests {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    @MainActor private static func answer(_ view: NSView?, at point: NSPoint, towardTop: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            IslandScrollProbe.canScroll(from: view, at: point, towardTop: towardTop) { continuation.resume(returning: $0) }
        }
    }

    @MainActor @Test func aListCanScrollOnlyAwayFromTheEndItIsAt() {
        for document in [Flipped(), NSView()] as [NSView] {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            document.frame = NSRect(x: 0, y: 0, width: 100, height: 300)
            scroll.documentView = document
            func move(fromTop offset: CGFloat) {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? offset : 200 - offset))
            }
            move(fromTop: 0)
            #expect(!IslandScrollProbe.canScroll(scroll, towardTop: true) && IslandScrollProbe.canScroll(scroll, towardTop: false))
            move(fromTop: 80)
            #expect(IslandScrollProbe.canScroll(scroll, towardTop: true) && IslandScrollProbe.canScroll(scroll, towardTop: false))
            move(fromTop: 200)
            #expect(IslandScrollProbe.canScroll(scroll, towardTop: true) && !IslandScrollProbe.canScroll(scroll, towardTop: false))
            // Content that fits scrolls nowhere.
            document.frame.size.height = 60
            scroll.contentView.scroll(to: .zero)
            #expect(!IslandScrollProbe.canScroll(scroll, towardTop: true))
        }
    }

    /// The island's native pages are SwiftUI: their lists have to be found under the pointer.
    @MainActor @Test func aSwiftUIListIsFoundUnderThePointer() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 200), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ScrollView {
            VStack { ForEach(0..<60, id: \.self) { Text("Row \($0)").frame(height: 20) } }.frame(maxWidth: .infinity)
        }.frame(width: 200, height: 200))
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        for _ in 0..<20 {
            window.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let point = NSPoint(x: 100, y: 100)
        let hit = host.hitTest(point)
        #expect(await Self.answer(hit, at: point, towardTop: false))
        #expect(await !Self.answer(hit, at: point, towardTop: true))
    }

    @MainActor @Test func aWebPageAnswersForWhatIsUnderThePointer() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 200), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        window.contentView = web
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        // A list in the top half, plain page below.
        web.loadHTMLString("""
        <body style="margin:0"><div id="list" style="height:100px;overflow:auto"><div style="height:400px">a</div></div>
        <div style="height:100px">b</div></body>
        """, baseURL: nil)
        var ready = false
        for _ in 0..<100 where !ready {
            try await Task.sleep(nanoseconds: 100_000_000)
            ready = (try? await web.evaluateJavaScript("!!document.getElementById('list')")) as? Bool ?? false
        }
        try #require(ready)
        // Window points, from the bottom left.
        let list = NSPoint(x: 100, y: 150), plain = NSPoint(x: 100, y: 50)
        #expect(await Self.answer(web, at: list, towardTop: false))
        #expect(await !Self.answer(web, at: list, towardTop: true))
        #expect(await !Self.answer(web, at: plain, towardTop: false))
        _ = try await web.evaluateJavaScript("document.getElementById('list').scrollTop = 50")
        #expect(await Self.answer(web, at: list, towardTop: true))
        #expect(await !Self.answer(web, at: plain, towardTop: true))
    }
}
