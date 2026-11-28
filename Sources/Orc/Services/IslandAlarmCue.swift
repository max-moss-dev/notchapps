import AppKit
import SwiftUI

/// The waves, after Orc. While something runs, a light lies along the underside of the menu bar; when something starts,
/// finishes or waits for the user, a swell travels outward along that edge and one soft wave spreads from the notch.
/// Both are drawn in click-through windows of their own. Settings → Waves turns them off; Reduce Motion skips the
/// movement.
@MainActor
final class IslandAlarmCue {
    nonisolated static let lightDuration: TimeInterval = 3.2

    private var light: NSPanel?
    private var wave: NSPanel?
    private let chime = NSSound(contentsOfFile: "/System/Library/Sounds/Glass.aiff", byReference: true)

    func install(service: IslandService) {
        let frame = service.geometry.screenFrame
        light = makePanel(frame: frame, level: NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1),
                          content: MenuBarWave(service: service))
        let waveLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        wave = makePanel(frame: frame, level: waveLevel, content: DisplayWaveOverlay(service: service))
        refresh(service: service)
    }

    private func makePanel<Content: View>(frame: NSRect, level: NSWindow.Level, content: Content) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: content.frame(maxWidth: .infinity, maxHeight: .infinity))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(frame, display: true)
        return panel
    }

    func refresh(service: IslandService) {
        guard let light, let wave else { return }
        let frame = service.geometry.screenFrame
        let visible = (AppStore.shared.settings.islandWaves ?? true) && !displayHasFullScreenWindow(frame)
        for panel in [light, wave] {
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !visible {
                if panel.isVisible { panel.orderOut(nil) }
            } else if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
    }

    private func displayHasFullScreenWindow(_ frame: NSRect) -> Bool {
        guard let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        // Window Server bounds use the upper-left corner of the primary display as their origin.
        let display = CGRect(x: frame.minX - primary.frame.minX, y: primary.frame.maxY - frame.maxY,
                             width: frame.width, height: frame.height)
        return windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return abs(rect.minX - display.minX) <= 2 && abs(rect.minY - display.minY) <= 2
                && abs(rect.width - display.width) <= 2 && abs(rect.height - display.height) <= 2
        }
    }

    func playChime() {
        guard IslandFlightSound.enabled else { return }
        guard let chime else { NSSound.beep(); return }
        if chime.isPlaying { chime.stop() }
        chime.volume = 0.42
        if !chime.play() { NSSound.beep() }
    }

    func hide() {
        light?.orderOut(nil)
        light = nil
        wave?.orderOut(nil)
        wave = nil
    }
}

private struct MenuBarWave: View {
    @ObservedObject var service: IslandService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let running = service.hasLitActivity
        let origin = service.geometry.screenFrame.width / 2 + service.geometry.offsetX
        let barHeight = service.geometry.notch.height
        let tint = Color(islandHex: service.waveTint) ?? ClaudeLook.soft
        ZStack(alignment: .top) {
            if let arrival = service.waveArrival {
                TimelineView(.animation(paused: reduceMotion)) { timeline in
                    let elapsed = reduceMotion ? 1 : max(0, timeline.date.timeIntervalSince(arrival))
                    light(origin: origin, elapsed: elapsed, running: running, tint: tint)
                        .frame(height: 24)
                        .clipped()
                        .padding(.top, barHeight)
                }
            } else if running {
                light(origin: origin, elapsed: IslandAlarmCue.lightDuration, running: true, tint: .white)
                    .frame(height: 24)
                    .clipped()
                    .padding(.top, barHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }

    private func light(origin: CGFloat, elapsed: TimeInterval, running: Bool, tint: Color) -> some View {
        Canvas { context, size in
            let fadeIn = min(1, elapsed / 0.24)
            let fadeOut = min(1, max(0, (IslandAlarmCue.lightDuration - elapsed) / 0.95))
            var illumination = context
            let waveOpacity = fadeIn * fadeOut
            illumination.opacity = max(running ? 0.36 : 0, waveOpacity)
            let contour = edgePath(in: size)
            var wash = illumination
            wash.addFilter(.blur(radius: 14))
            wash.stroke(contour, with: .color(tint.opacity(0.35)), lineWidth: 30)
            var halo = illumination
            halo.addFilter(.blur(radius: 4.5))
            halo.stroke(contour, with: .color(tint.opacity(0.75)), lineWidth: 7)
            illumination.stroke(contour, with: .color(tint.opacity(0.55)), lineWidth: 1.5)

            guard !reduceMotion else { return }
            // A broad swell travels outward along the illuminated edge.
            let reach = max(origin, size.width - origin)
            let progress = min(1, elapsed / 1.45)
            let distance = reach * (1 - pow(1 - progress, 1.4))
            let spread = reach * 0.48
            var swell = illumination
            swell.opacity = waveOpacity * (1 - 0.35 * progress)
            swell.addFilter(.blur(radius: 3))
            for direction in [-1.0, 1.0] {
                let center = origin + direction * distance
                swell.stroke(contour, with: .linearGradient(
                    Gradient(colors: [.clear, tint.opacity(0.55), tint.opacity(0.9),
                                      tint.opacity(0.55), .clear]),
                    startPoint: CGPoint(x: center - spread, y: 0),
                    endPoint: CGPoint(x: center + spread, y: 0)), lineWidth: 8)
            }
        }
    }

    private func edgePath(in size: CGSize) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 2))
            path.addLine(to: CGPoint(x: size.width, y: 2))
        }
    }
}


/// The wave's geometry: it leaves the island's own outline and grows ever rounder as it spreads.
enum IslandWaveShape {
    static let duration: TimeInterval = 1.55

    /// The wave's half width and half height: the island's, plus the same growth both ways.
    static func radii(progress: Double, island: CGSize, reach: CGFloat) -> CGSize {
        let growth = reach * CGFloat(1 - pow(1 - progress, 1.55))
        return CGSize(width: island.width / 2 + growth, height: island.height / 2 + growth)
    }
}

private struct DisplayWaveOverlay: View {
    @ObservedObject var service: IslandService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            if !reduceMotion, let arrival = service.waveArrival {
                let geometry = service.geometry
                let island = service.size(in: .shared)
                let origin = CGPoint(x: geometry.screenFrame.width / 2 + geometry.offsetX,
                                     y: geometry.topInset + min(island.height, geometry.stripHeight) / 2)
                let tint = Color(islandHex: service.waveTint) ?? ClaudeLook.soft
                TimelineView(.animation) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(arrival))
                    displayWave(origin: origin, island: CGSize(width: island.width, height: min(island.height, geometry.stripHeight)),
                                menuBar: geometry.notch.height, elapsed: elapsed, tint: tint,
                                seed: arrival.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// One broad, soft wave with sparks in it, after Orc's.
    private func displayWave(origin: CGPoint, island: CGSize, menuBar: CGFloat, elapsed: TimeInterval, tint: Color,
                             seed: Double) -> some View {
        Canvas { context, size in
            let progress = elapsed / IslandWaveShape.duration
            guard progress > 0, progress < 1 else { return }
            // Far enough to pass the lower part of the screen before it is gone.
            let reach = min(hypot(max(origin.x, size.width - origin.x), size.height), size.height * 1.15)
            let radii = IslandWaveShape.radii(progress: progress, island: island, reach: reach)
            let strength = min(1, progress / 0.08) * pow(1 - progress, 0.75)
            let front = wavefront(origin: origin, radii: radii, phase: seed + elapsed * 1.8, progress: progress)
            context.drawLayer { layer in
                var haze = layer
                haze.addFilter(.blur(radius: 34))
                haze.stroke(front, with: .color(tint.opacity(0.17 * strength)), lineWidth: 78 + 70 * progress)
                var glow = layer
                glow.addFilter(.blur(radius: 15))
                glow.stroke(front, with: .color(tint.opacity(0.15 * strength)), lineWidth: 24)
                // A faint crest that is brighter in some places than others, and drifts.
                var crest = layer
                crest.addFilter(.blur(radius: 14))
                let drift = sin(seed + elapsed * 1.3) * size.width * 0.13
                crest.stroke(front, with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.05), tint.opacity(0.30), tint.opacity(0.09), tint.opacity(0.34),
                                      tint.opacity(0.11), tint.opacity(0.26), tint.opacity(0.05)]),
                    startPoint: CGPoint(x: drift, y: 0), endPoint: CGPoint(x: drift + size.width, y: 0)), lineWidth: 14)

                // Sparks scattered through the wave, twinkling and drifting a little ahead of it.
                for spark in 0..<72 {
                    let own = seed + Double(spark) * 2.39996
                    let angle = Double.pi * (Double(spark) + 0.5 + 0.9 * sin(own * 1.7)) / 72
                    let off = CGFloat(-62 + 112 * (0.5 + 0.5 * sin(own * 3.1))) + CGFloat(elapsed * 16 * abs(cos(own)))
                    let x = origin.x + (radii.width + off) * cos(angle)
                    let y = origin.y + (radii.height + off) * sin(angle)
                    let radius = 0.9 + 1.5 * abs(sin(own))
                    let twinkle = 0.34 + 0.62 * pow(max(0, sin(own + elapsed * 4)), 2)
                    layer.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(tint.opacity(twinkle * strength)))
                }
                // Over the menu bar the wave is only a hint: its words stay readable.
                layer.blendMode = .destinationIn
                let edge = min(1, (menuBar + 40) / max(1, size.height))
                layer.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .black, location: edge),
                                     .init(color: .black, location: 1)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
        }
    }

    /// The wave around the island, alive but still round: a slight ripple that grows with it.
    private func wavefront(origin: CGPoint, radii: CGSize, phase: Double, progress: Double) -> Path {
        let ripple = min(11, radii.height * 0.024) * min(1, progress * 3)
        return Path { path in
            for step in 0...180 {
                let angle = Double(step) / 180 * 2 * .pi
                let wobble = ripple * CGFloat(sin(angle * 7 + phase) + 0.45 * sin(angle * 13 - phase * 1.4))
                let point = CGPoint(x: origin.x + (radii.width + wobble) * cos(angle),
                                    y: origin.y + (radii.height + wobble) * sin(angle))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}
