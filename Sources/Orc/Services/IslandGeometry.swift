import AppKit

/// Where the island sits and how big its parts are.
///
/// On a display with a camera cut-out the island grows out of the notch. On one without, it is a floating pill inside
/// the menu bar, like the iPhone's Dynamic Island: rounded on every side and a little below the screen's top edge.
struct IslandGeometry: Equatable {
    var screenFrame: NSRect
    /// The camera cut-out. Without one: no width, and the menu bar's height.
    var notch: CGSize
    var hasNotch: Bool
    /// Sideways shift of the pill on a screen without a notch.
    var offsetX: CGFloat = 0

    static let earWidth: CGFloat = 30
    /// Between a mark and its value in the closed island, and between the camera and what sits beside it.
    static let chipSpacing: CGFloat = 8
    static let notchGap: CGFloat = 8
    /// Space between the island's edge and what an ear shows, closed.
    static let earPadding: CGFloat = 11
    /// Cover art beside the camera for `media` activities.
    static let compactArtwork: CGFloat = 22
    static let equalizerBar: CGFloat = 2.5
    static let equalizerGap: CGFloat = 2
    /// Cover art in the open media card, and the card's height (top padding, cover, gap, line, gap, controls, bottom).
    static let mediaArtwork: CGFloat = 64
    static let mediaCardHeight: CGFloat = 8 + 64 + 12 + 14 + 12 + 44 + 10
    /// The room of a recording's Stop in the closed island: its round button with a little air to press on.
    static let recordingStop: CGFloat = 20
    static var equalizerWidth: CGFloat { equalizerBar * 5 + equalizerGap * 4 }
    /// The outward curves where the notch island's top meets the menu bar, like the notch's own shoulders.
    static let flare: CGFloat = 12

    /// The overview: one row per activity, the first one larger, with a line under a row for progress.
    static let overviewRow: CGFloat = 44
    static let overviewProgress: CGFloat = 8
    static let overviewSpacing: CGFloat = 6
    static let leadRow: CGFloat = 58
    static let overviewPadding: CGFloat = 6
    static let emptyHeight: CGFloat = 122
    static func overviewHeight(_ rows: [IslandContent]) -> CGFloat {
        guard !rows.isEmpty else { return emptyHeight }
        let list = rows.enumerated().reduce(CGFloat(0)) { total, item in
            if item.element.alarm { return total + alarmRow + 4 + item.element.panelHeight }
            let row = item.offset == 0 ? leadRow : overviewRow
            return total + row + (item.element.hasProgress ? overviewProgress : 0)
                + item.element.panelHeight
        }
        return list + overviewSpacing * CGFloat(rows.count - 1) + overviewPadding * 2
    }
    /// An alarm or question row: up to two lines of title, three of text and a row of labelled buttons.
    static let alarmRow: CGFloat = 116

    /// The open island's normal width; dragging makes it wider, never narrower.
    static let openWidth: CGFloat = 540
    /// Wider under a camera notch: the camera takes the middle of the header, and the switcher needs the room beside it.
    static let notchOpenWidth: CGFloat = 620
    /// The widest and tallest the user can drag the open island: past this more room shows nothing more.
    static let maxWidth: CGFloat = 820
    static let maxHeight: CGFloat = 640
    /// Room under every page for the resize grabber.
    static let grabberRoom: CGFloat = 10
    /// Header of a floating open island; with a notch the header is the notch row.
    static let floatingHeader: CGFloat = 40
    /// How far outside the open (or previewing) island the pointer may go before it closes: each side, and below.
    static let keepOpenMargin: CGFloat = 18
    static let keepOpenMarginBelow: CGFloat = 28
    /// The announcement of a process that just started: a little wider and taller than the closed island.
    static let bannerWidth: CGFloat = 400
    static let bannerHeight: CGFloat = 55
    /// The preview: the closed island's row with one line of detail under it.
    static let previewGrow: CGFloat = 10
    static let previewLine: CGFloat = 26
    static let floatingPreviewWidth: CGFloat = 300
    /// The launcher: app tiles, four to a row.
    static let launcherColumns = 5
    static let launcherTile: CGFloat = 66
    /// The line under the tiles that says why an app could not be deleted.
    static let launcherProblem: CGFloat = 20
    static func launcherHeight(_ count: Int) -> CGFloat {
        guard count > 0 else { return emptyHeight }
        let rows = (count + launcherColumns - 1) / launcherColumns
        return 10 + CGFloat(rows) * launcherTile + CGFloat(rows - 1) * 6 + 18
    }
    /// The bar of a system change (volume, brightness) right of the camera.
    static let hudBar: CGFloat = 80
    /// The tallest a page may grow on its own; the user can drag the island taller.
    static let maxPageHeight: CGFloat = 480
    static let defaultPageHeight: CGFloat = 280
    static let webPageInset: CGFloat = 12
    static let webPageVerticalInset: CGFloat = 8
    /// The settings view inside the open island.
    static let settingsHeight: CGFloat = 326
    /// The settings' "More" page grows the island to this width and page height (as far as the screen allows).
    static let moreSettingsWidth: CGFloat = 720
    static let moreSettingsHeight: CGFloat = 440
    /// The file shelf: a header line and rows of thumbnails; two rows show without scrolling.
    static let shelfTile: CGFloat = 76
    static let shelfHeight: CGFloat = 8 + 24 + 8 + shelfTile * 2 + 8 + 14
    /// A picture or video opened large: the bar above it and the room around both.
    static let previewBar: CGFloat = 28
    static let previewGap: CGFloat = 8
    static let previewMargin: CGFloat = 16
    static let previewTop: CGFloat = 6
    static let previewBottom: CGFloat = 12
    /// The least height of the open island while it shows a picture, and the longest side a small one is enlarged to.
    static let previewLeast: CGFloat = 360
    static let previewSmall: CGFloat = 360
    /// The largest a picture is drawn: one point for each pixel; a small one is enlarged to a readable size.
    static func previewLimit(for pixels: CGSize) -> CGSize {
        let longest = max(pixels.width, pixels.height, 1)
        let grow = max(1, previewSmall / longest)
        return CGSize(width: max(1, pixels.width * grow), height: max(1, pixels.height * grow))
    }
    /// What a bundled native page needs: what it assumes before it has measured itself, and the least and most it asks.
    static func nativeHeight(_ app: NativeApp) -> (usual: CGFloat, least: CGFloat, most: CGFloat) {
        switch app {
        case .claude: (340, 110, 540)
        // Room under the player for the latest screen recordings.
        case .media: (170, 130, 330)
        case .files: (shelfHeight, 150, shelfHeight)
        case .tasks: (220, 150, 440)
        case .calendar: (270, 250, 440)
        case .clipboard: (270, 160, 440)
        case .recorder: (230, 150, 420)
        case .screenshot: (200, 120, 360)
        case .mirror: (300, 300, 360)
        case .tryOn: (330, 300, 400)
        case .artifacts: (340, 260, 440)
        }
    }

    /// The idle island without a notch: wide enough for the little hero, and larger while the pointer rests on it.
    static let floatingIdle: CGFloat = 76
    static let floatingIdleHover = CGSize(width: 168, height: 46)
    /// How much the bare notch grows under the pointer while nothing runs.
    static let idleHoverGrow = CGSize(width: 18, height: 6)

    // MARK: Shape

    var floating: Bool { !hasNotch }
    /// The closed island's height.
    var stripHeight: CGFloat { floating ? min(max(notch.height - 3, 20), 32) : notch.height }
    /// The gap between the screen's top edge and the island.
    var topInset: CGFloat { floating ? max(2, ((notch.height - stripHeight) / 2).rounded()) : 0 }
    /// The open island's first row: the way back, the page's name and the controls.
    var headerHeight: CGFloat { floating ? Self.floatingHeader : notch.height }
    var idleSize: CGSize { floating ? CGSize(width: Self.floatingIdle, height: stripHeight) : notch }

    /// The open island's normal width on this screen.
    var expandedWidth: CGFloat {
        min(max(hasNotch ? Self.notchOpenWidth : Self.openWidth, notch.width + 168), screenFrame.width - Self.flare * 4)
    }
    /// How many pages the header's switcher can hold left of the camera in an island `width` wide.
    func switcherCapacity(width: CGFloat) -> Int {
        // Left of the switcher: the header's padding, the way back and a gap; right of it a little air before the camera.
        let room = (width - notch.width) / 2 - 14 - 23 - 2 - 7 - 4
        // Each page is 24 wide and 2 apart, inside 2 of padding.
        return max(2, Int((room - 4 + 2) / 26))
    }
    var widestWidth: CGFloat { max(expandedWidth, min(Self.maxWidth, screenFrame.width - Self.flare * 4)) }
    /// The tallest the whole open island can be dragged.
    var tallestHeight: CGFloat { max(300, min(Self.maxHeight, (screenFrame.height * 0.62).rounded())) }
    /// The tallest a page grows by itself on this screen.
    var availablePageHeight: CGFloat {
        min(Self.maxPageHeight, max(60, tallestHeight - headerHeight - Self.grabberRoom))
    }

    /// The open island's size for looking at a picture: it holds the picture in its proportions, as large as the island
    /// can be dragged, and is never narrower than normal.
    func previewSize(for pixels: CGSize) -> CGSize {
        let chrome = headerHeight + Self.grabberRoom + Self.previewTop + Self.previewBar + Self.previewGap + Self.previewBottom
        let limit = Self.previewLimit(for: pixels)
        let scale = min(1, (widestWidth - Self.previewMargin * 2) / limit.width, max(1, tallestHeight - chrome) / limit.height)
        let width = max(expandedWidth, min(widestWidth, limit.width * scale + Self.previewMargin * 2))
        let height = max(min(Self.previewLeast, tallestHeight), min(tallestHeight, limit.height * scale + chrome))
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    // MARK: The magnet

    /// Dragged less than this beyond its normal size, the island stays exactly normal: the magnet holds it.
    static let snap: CGFloat = 48
    /// From there to this far it is still drawn back, catching up with the pointer.
    static let pull: CGFloat = 140
    /// Let go closer than this to normal and it springs back all the way.
    static let release: CGFloat = 96

    /// How far a size is from `normal`, counted in points of height; width counts half, as it grows on both sides.
    static func stretch(_ size: CGSize, from normal: CGSize) -> CGFloat {
        max(size.height - normal.height, (size.width - normal.width) / 2, 0)
    }

    /// The size an open island takes when it is dragged towards `wanted`. `normal` is the size the page needs: the
    /// island is never smaller. Near it the magnet pulls the size back; nil is the normal size itself.
    func resized(_ wanted: CGSize, normal: CGSize) -> CGSize? {
        let extra = CGSize(width: max(0, wanted.width - normal.width), height: max(0, wanted.height - normal.height))
        let stretch = max(extra.height, extra.width / 2)
        guard stretch > Self.snap else { return nil }
        let t = min(1, (stretch - Self.snap) / (Self.pull - Self.snap))
        let follow = t * t * (3 - 2 * t)
        let width = min(normal.width + extra.width * follow, max(normal.width, widestWidth))
        let height = min(normal.height + extra.height * follow, max(normal.height, tallestHeight))
        if width - normal.width < 1, height - normal.height < 1 { return nil }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// Display names for the settings picker.
    @MainActor static var displayNames: [String] { NSScreen.screens.map(\.localizedName) }

    @MainActor static func current(display: String? = nil, offsetX: Double? = nil) -> IslandGeometry {
        let screen: NSScreen?
        switch display {
        case nil: screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
        case "main": screen = NSScreen.main ?? NSScreen.screens.first
        case let name?: screen = NSScreen.screens.first { $0.localizedName == name } ?? NSScreen.main ?? NSScreen.screens.first
        }
        if let screen, screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = screen.frame.width - left.width - right.width
            return IslandGeometry(screenFrame: screen.frame, notch: CGSize(width: width, height: screen.safeAreaInsets.top), hasNotch: true)
        }
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // A hidden menu bar leaves no room at the top; the pill keeps the standard bar's height.
        let measured = frame.maxY - (screen?.visibleFrame.maxY ?? frame.maxY - 24)
        let menuBar = min(40, max(24, measured))
        return IslandGeometry(screenFrame: frame, notch: CGSize(width: 0, height: menuBar), hasNotch: false, offsetX: CGFloat(offsetX ?? 0))
    }

    /// The panel that holds the island: everything the island can grow into, with room for its shadow.
    var windowFrame: NSRect {
        let width = min(screenFrame.width, widestWidth + 120)
        let height = min(screenFrame.height, tallestHeight + topInset + 50)
        return NSRect(x: (screenFrame.midX + offsetX - width / 2).rounded(), y: screenFrame.maxY - height, width: width, height: height)
    }

    /// The island's frame on screen for a size, at the top centre.
    func screenRect(for size: CGSize) -> NSRect {
        NSRect(x: screenFrame.midX + offsetX - size.width / 2, y: screenFrame.maxY - topInset - size.height,
               width: size.width, height: size.height)
    }
}
