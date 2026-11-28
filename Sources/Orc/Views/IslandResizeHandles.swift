import AppKit
import SwiftUI

/// The edges of the open island that can be dragged: left, right, bottom and the two bottom corners. A drag makes it
/// larger (or smaller again, down to its normal size) without pinning it; a double click on a larger island brings the
/// normal size back, else pins it or lets it go.
struct IslandResizeHandles: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    /// Only the open island can be pulled: closed, there is no bar and nothing takes the pointer.
    let open: Bool
    @State private var hovered: IslandResizeEdge?

    private static let thickness: CGFloat = 8
    private static let corner: CGFloat = 26

    var body: some View {
        ZStack {
            // The grabber: a small bar at the bottom that says the island can be pulled.
            Capsule()
                .fill(service.magnetHeld ? ClaudeLook.soft : IslandLamp.cream.opacity(hovered != nil || service.resizing ? 0.55 : 0.16))
                .frame(width: service.magnetHeld ? 76 : hovered != nil || service.resizing ? 46 : 34, height: service.magnetHeld ? 5 : 4)
                .shadow(color: ClaudeLook.tint.opacity(service.magnetHeld ? 0.9 : 0), radius: 6)
                .padding(.bottom, 4)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(IslandLamp.hover, value: hovered)
                .animation(IslandMotion.snap, value: service.magnetHeld)
                .opacity(open ? 1 : 0)
                .allowsHitTesting(false)
            if open { edges }
        }
        .accessibilityHidden(true)
    }

    private var edges: some View {
        ZStack {
            ForEach([IslandResizeEdge.left, .right], id: \.self) { edge in
                handle(edge)
                    .frame(width: Self.thickness)
                    .padding(.top, service.geometry.headerHeight)
                    .padding(.bottom, Self.corner)
                    .frame(maxWidth: .infinity, alignment: edge == .left ? .leading : .trailing)
            }
            handle(.bottom)
                .frame(height: Self.thickness + 2)
                .padding(.horizontal, Self.corner)
                .frame(maxHeight: .infinity, alignment: .bottom)
            ForEach([IslandResizeEdge.bottomLeft, .bottomRight], id: \.self) { edge in
                handle(edge)
                    .frame(width: Self.corner, height: Self.corner)
                    .overlay(alignment: edge == .bottomLeft ? .bottomLeading : .bottomTrailing) {
                        CornerMark(left: edge == .bottomLeft)
                            .stroke(IslandLamp.cream.opacity(hovered == edge ? 0.6 : 0), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: 12, height: 12)
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .bottomLeft ? .bottomLeading : .bottomTrailing)
            }
        }
    }

    private func handle(_ edge: IslandResizeEdge) -> some View {
        IslandResizeCatcher(edge: edge,
                            hover: { hovered = $0 ? edge : (hovered == edge ? nil : hovered) },
                            drag: { IslandController.shared.startResize(edge, from: $0, store: store) },
                            doubleClick: { service.doubleClick(store: store) })
    }

    private struct CornerMark: Shape {
        let left: Bool
        func path(in rect: CGRect) -> Path {
            var path = Path()
            if left {
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
            } else {
                path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            }
            return path
        }
    }
}

enum IslandResizeEdge: Hashable {
    /// `body` is any empty spot of the island.
    case left, right, bottom, bottomLeft, bottomRight, body

    /// How much wider the island grows with each point it is dragged down: it opens up, not only down.
    static let widthPerDrop: CGFloat = 0.9

    /// How far the pointer has moved from `start` to `point` (screen coordinates, y upward): sideways away from the
    /// island's middle, and down.
    func growth(from start: NSPoint, to point: NSPoint, center: CGFloat) -> CGSize {
        let outward: CGFloat = switch self {
        case .left, .bottomLeft: -1
        case .right, .bottomRight: 1
        case .bottom, .body: start.x < center ? -1 : 1
        }
        return CGSize(width: (point.x - start.x) * outward, height: start.y - point.y)
    }

    /// What that movement asks of the island's size. Sideways counts on both sides, so the island stays centred and its
    /// edge stays under the pointer; downwards also widens it.
    func change(_ growth: CGSize) -> CGSize {
        switch self {
        case .left, .right: CGSize(width: growth.width * 2, height: 0)
        case .bottomLeft, .bottomRight:
            CGSize(width: growth.width * 2 + growth.height * Self.widthPerDrop / 2, height: growth.height)
        case .bottom, .body:
            // A sideways wobble on the way down adds width but never takes it away.
            CGSize(width: growth.height * Self.widthPerDrop + (growth.height >= 0 ? max(0, growth.width) * 2 : min(0, growth.width) * 2),
                   height: growth.height)
        }
    }

    var cursor: NSCursor {
        switch self {
        case .left, .right: .resizeLeftRight
        case .bottom: .resizeUpDown
        case .body: .arrow
        case .bottomLeft: Self.diagonal("arrow.up.right.and.arrow.down.left")
        case .bottomRight: Self.diagonal("arrow.up.left.and.arrow.down.right")
        }
    }

    private static func diagonal(_ symbol: String) -> NSCursor {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Resize")?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .bold)) else { return .crosshair }
        // White with a dark rim, readable over any window.
        let size = NSSize(width: image.size.width + 4, height: image.size.height + 4)
        let drawn = NSImage(size: size, flipped: false) { rect in
            for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1)] {
                image.tinted(.black).draw(in: rect.insetBy(dx: 2, dy: 2).offsetBy(dx: dx, dy: dy))
            }
            image.tinted(.white).draw(in: rect.insetBy(dx: 2, dy: 2))
            return true
        }
        return NSCursor(image: drawn, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

/// The edge's mouse handling in AppKit: it tells where a drag began; `IslandController` follows it from there.
private struct IslandResizeCatcher: NSViewRepresentable {
    let edge: IslandResizeEdge
    let hover: (Bool) -> Void
    let drag: (NSPoint) -> Void
    let doubleClick: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.owner = self }

    final class CatcherView: NSView {
        var owner: IslandResizeCatcher?
        private var start: NSPoint?
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func cursorUpdate(with event: NSEvent) { owner?.edge.cursor.set() }
        override func mouseEntered(with event: NSEvent) { owner?.hover(true); owner?.edge.cursor.set() }
        override func mouseExited(with event: NSEvent) {
            guard !dragging else { return }
            owner?.hover(false)
            NSCursor.arrow.set()
        }

        // The edges have no menu, and the press goes no further.
        override func rightMouseDown(with event: NSEvent) {}

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { owner?.doubleClick(); start = nil; return }
            start = NSEvent.mouseLocation
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let owner else { return }
            let point = NSEvent.mouseLocation
            // A click that barely moves is not a resize.
            if !dragging {
                guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
                dragging = true
                owner.drag(start)
            }
            owner.edge.cursor.set()
        }

        override func mouseUp(with event: NSEvent) {
            if dragging { IslandController.shared.endResize() }
            dragging = false
            start = nil
        }
    }
}
