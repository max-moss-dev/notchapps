import AppKit
import SwiftUI

/// A few soft rings that spread from the notch across the whole screen when something in the island asks for attention
/// (a question, a finished timer, a notice). Drawn in its own transparent panel that lets every click through, so it
/// never gets in the way. Settings → Island → Wave turns it off; Reduce Motion in System Settings skips it.
@MainActor
final class IslandWave {
    static let shared = IslandWave()

    static let duration: Double = 2.6

    private var panel: NSPanel?
    private var closing: Task<Void, Never>?

    /// Plays one wave from the notch. A wave already playing restarts, so a burst of notices is one longer wave.
    func play(tint: String?, geometry: IslandGeometry, store: AppStore) {
        guard store.settings.islandWaves ?? true else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let color = Color(islandHex: tint) ?? Color(red: 0.91, green: 0.58, blue: 0.18)
        let origin = CGPoint(x: geometry.screenFrame.width / 2 + geometry.offsetX, y: geometry.notch.height)
        let frame = geometry.screenFrame

        let panel = self.panel ?? makePanel(frame: frame)
        panel.setFrame(frame, display: false)
        panel.contentView = NSHostingView(rootView: IslandWaveView(color: color, origin: origin, started: Date()))
        panel.orderFrontRegardless()
        self.panel = panel

        closing?.cancel()
        closing = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Self.duration + 0.2) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.panel?.orderOut(nil)
            self.panel?.contentView = nil
        }
    }

    private func makePanel(frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        // Over the menu bar, under the island itself so the notch stays on top of the rings.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }
}

struct IslandWaveView: View {
    let color: Color
    /// Where the rings start, in the panel's own coordinates (top left is 0, 0).
    let origin: CGPoint
    let started: Date

    private static let rings = 3
    private static let stagger = 0.28
    private static let spread = 1.7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
            let t = context.date.timeIntervalSince(started)
            Canvas { ctx, size in
                draw(&ctx, size: size, t: t)
            }
            .allowsHitTesting(false)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        // Far enough that the last ring leaves through the corners.
        let reach = hypot(max(origin.x, size.width - origin.x), size.height - origin.y) * 1.15
        for i in 0..<Self.rings {
            let age = (t - Double(i) * Self.stagger) / Self.spread
            guard age > 0, age < 1 else { continue }
            let eased = 1 - pow(1 - age, 2.4)
            let radius = reach * eased
            // Bright early, gone before it reaches the far edge.
            let fade = pow(1 - age, 1.6) * min(age * 10, 1)
            let rect = CGRect(x: origin.x - radius, y: origin.y - radius * 0.82, width: radius * 2, height: radius * 1.64)
            let ring = Path(ellipseIn: rect)
            let width = CGFloat(40 * (1 - age) + 6)

            var glow = ctx
            glow.addFilter(.blur(radius: 26))
            glow.stroke(ring, with: .color(color.opacity(0.75 * fade)), lineWidth: width * 1.6)

            var line = ctx
            line.addFilter(.blur(radius: 3))
            line.stroke(ring, with: .color(.white.opacity(0.16 * fade)), lineWidth: max(2, width * 0.12))
            line.stroke(ring, with: .color(color.opacity(0.95 * fade)), lineWidth: width * 0.32)
        }
    }
}
