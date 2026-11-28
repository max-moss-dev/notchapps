import AppKit
import SwiftUI

/// Where the pointer is, for the hero's eyes. Updated only while a hero is on screen, so nothing redraws otherwise.
@MainActor
final class IslandPointer: ObservableObject {
    static let shared = IslandPointer()
    @Published private(set) var location = NSEvent.mouseLocation
    private(set) var lastMoved = Date()
    private var watchers = 0
    private var lastPublished = Date.distantPast

    func watch() { watchers += 1; location = NSEvent.mouseLocation; lastMoved = Date() }
    func unwatch() { watchers = max(0, watchers - 1) }

    func track(_ point: NSPoint, now: Date = Date()) {
        guard watchers > 0, point != location, now.timeIntervalSince(lastPublished) >= 1.0 / 40 else { return }
        lastPublished = now
        lastMoved = now
        location = point
    }
}

/// The pointer's pull on the hero's pupils.
enum MascotGaze {
    /// How far (points of the 44×34 drawing) a pupil may leave the middle of its eye.
    static let reach = CGSize(width: 2.3, height: 2.1)
    /// How far away the pointer turns the eyes about half way.
    static let softness: CGFloat = 70

    /// The pupils' offset for a pointer at `pointer` seen from `eyes`, both in screen coordinates (y upward). The result
    /// is in view coordinates (y downward).
    static func offset(from eyes: CGPoint, to pointer: CGPoint) -> CGSize {
        let dx = pointer.x - eyes.x, dy = pointer.y - eyes.y
        let distance = hypot(dx, dy)
        // Smooth through the middle: a pointer crossing the hero moves the eyes across, it never makes them jump from
        // one side to the other. Far away they reach the eye's edge and stay inside it.
        let scale = 1 / (distance + softness)
        return CGSize(width: dx * scale * reach.width, height: -dy * scale * reach.height)
    }
}

/// A small, round, friendly creature in Claude's terracotta. It watches the pointer, blinks softly now and then, dozes
/// when the pointer has not moved for a long while, and smiles a little more when it gets attention.
struct IslandMascot: View {
    enum Mood { case calm, happy }
    var mood: Mood = .calm

    @ObservedObject private var pointer = IslandPointer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = CGRect.zero
    @State private var blinking = false
    @State private var asleep = false

    /// The size the hero is always drawn at; smaller heroes are this picture scaled evenly.
    private static let drawn = CGSize(width: MascotDrawing.canvas.width * 2, height: MascotDrawing.canvas.height * 2)

    var body: some View {
        // The drawing keeps one size and is scaled as a whole: a canvas whose frame animates is stretched on the way,
        // which squashed the hero and blew up its eyes.
        GeometryReader { proxy in
            let scale = min(proxy.size.width / Self.drawn.width, proxy.size.height / Self.drawn.height)
            MascotDrawing(gaze: gaze, closed: blinking || asleep ? 1 : 0, happy: mood == .happy ? 1 : 0, asleep: asleep)
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 1), value: gaze)
                .animation(.easeInOut(duration: MascotBlink.half), value: blinking)
                .animation(.easeInOut(duration: 0.45), value: mood)
                .frame(width: Self.drawn.width, height: Self.drawn.height)
                .scaleEffect(max(0.01, scale))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(MascotDrawing.canvas.width / MascotDrawing.canvas.height, contentMode: .fit)
        .background(ScreenFrameReader { frame = $0 })
        .onAppear { pointer.watch() }
        .onDisappear { pointer.unwatch() }
        .task { await live() }
        .accessibilityLabel("Claude's little helper")
    }

    private var gaze: CGSize {
        guard !frame.isEmpty, !asleep else { return .zero }
        return MascotGaze.offset(from: CGPoint(x: frame.midX, y: frame.midY), to: pointer.location)
    }

    /// Blinks at uneven, unhurried intervals and falls asleep when nothing has moved for a while.
    private func live() async {
        guard !reduceMotion else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(Double.random(in: MascotBlink.pause) * 1_000_000_000))
            asleep = mood == .calm && Date().timeIntervalSince(pointer.lastMoved) > 90
            guard !asleep, !Task.isCancelled else { continue }
            blinking = true
            try? await Task.sleep(nanoseconds: UInt64(MascotBlink.half * 1_000_000_000))
            blinking = false
        }
    }
}

/// How the hero blinks: rarely, once, and gently.
enum MascotBlink {
    /// Seconds between blinks.
    static let pause: ClosedRange<Double> = 5...11
    /// Seconds the lids take to close, and again to open.
    static let half: Double = 0.14
}

/// The hero as vector shapes on a 44×34 canvas.
struct MascotDrawing: View, Animatable {
    static let canvas = CGSize(width: 44, height: 34)

    var gaze: CGSize
    /// 0 open eyes, 1 closed.
    var closed: CGFloat
    /// 0 calm, 1 smiling.
    var happy: CGFloat
    var asleep = false

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(gaze.width, gaze.height), .init(closed, happy)) }
        set {
            gaze = CGSize(width: newValue.first.first, height: newValue.first.second)
            closed = newValue.second.first
            happy = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / Self.canvas.width, size.height / Self.canvas.height)
            context.translateBy(x: (size.width - Self.canvas.width * scale) / 2, y: (size.height - Self.canvas.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            draw(&context)
        }
    }

    private func draw(_ context: inout GraphicsContext) {
        let top = Color(red: 0.97, green: 0.65, blue: 0.49)
        let bottom = Color(red: 0.80, green: 0.39, blue: 0.28)
        let ink = Color(red: 0.16, green: 0.08, blue: 0.06)
        // The whole creature leans a little toward what it watches.
        context.translateBy(x: gaze.width * 0.35, y: gaze.height * 0.25)

        // Two little feet.
        for x in [13.0, 25.0] {
            context.fill(Path(roundedRect: CGRect(x: x, y: 28.5, width: 6, height: 4.5), cornerRadius: 2.2), with: .color(bottom))
        }
        // A sprout on top, like a spark.
        var sprout = Path()
        sprout.move(to: CGPoint(x: 22, y: 7))
        sprout.addQuadCurve(to: CGPoint(x: 25.5 + gaze.width * 0.5, y: 2.2), control: CGPoint(x: 21.5, y: 2.5))
        context.stroke(sprout, with: .color(top), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        context.fill(Path(ellipseIn: CGRect(x: 24 + gaze.width * 0.5, y: 0.6, width: 3.6, height: 3.6)), with: .color(top))
        // The body: a soft dome, wider than tall.
        var body = Path()
        body.move(to: CGPoint(x: 6, y: 21))
        body.addCurve(to: CGPoint(x: 22, y: 5.5), control1: CGPoint(x: 6, y: 11), control2: CGPoint(x: 12.5, y: 5.5))
        body.addCurve(to: CGPoint(x: 38, y: 21), control1: CGPoint(x: 31.5, y: 5.5), control2: CGPoint(x: 38, y: 11))
        body.addCurve(to: CGPoint(x: 22, y: 31), control1: CGPoint(x: 38, y: 28.5), control2: CGPoint(x: 32, y: 31))
        body.addCurve(to: CGPoint(x: 6, y: 21), control1: CGPoint(x: 12, y: 31), control2: CGPoint(x: 6, y: 28.5))
        body.closeSubpath()
        context.fill(body, with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: CGPoint(x: 14, y: 5),
                                                 endPoint: CGPoint(x: 28, y: 31)))
        // A glint on the forehead.
        context.fill(Path(ellipseIn: CGRect(x: 11, y: 9, width: 7, height: 3.4)), with: .color(.white.opacity(0.28)))
        // Cheeks, warmer when happy.
        for x in [8.8, 30.4] {
            context.fill(Path(ellipseIn: CGRect(x: x, y: 20.6, width: 4.8, height: 3)),
                         with: .color(Color(red: 1, green: 0.45, blue: 0.45).opacity(0.28 + 0.18 * happy)))
        }
        // Eyes.
        for x in [16.0, 28.0] {
            let center = CGPoint(x: x, y: 17)
            let open = min(1, max(0, 1 - closed))
            // The lid line fades in as the eye narrows, so a blink has no jump from one shape to the other.
            let lidded = Double(min(1, max(0, (0.4 - open) / 0.3)))
            if open > 0.1 {
                let height = 10.4 * open
                let white = CGRect(x: center.x - 4.6, y: center.y - height / 2, width: 9.2, height: height)
                context.fill(Path(ellipseIn: white), with: .color(.white))
                var eye = context
                eye.clip(to: Path(ellipseIn: white))
                let pupil = CGPoint(x: center.x + gaze.width, y: center.y + gaze.height)
                let r = 2.75
                eye.fill(Path(ellipseIn: CGRect(x: pupil.x - r, y: pupil.y - r, width: r * 2, height: r * 2)), with: .color(ink))
                eye.fill(Path(ellipseIn: CGRect(x: pupil.x - r * 0.1, y: pupil.y - r * 0.85, width: r * 0.8, height: r * 0.8)),
                         with: .color(.white))
            }
            if lidded > 0 {
                var lid = Path()
                lid.move(to: CGPoint(x: center.x - 3.8, y: center.y))
                lid.addQuadCurve(to: CGPoint(x: center.x + 3.8, y: center.y), control: CGPoint(x: center.x, y: center.y + 3))
                context.stroke(lid, with: .color(ink.opacity(lidded)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        // The mouth: a small smile that widens when happy, a round "o" while asleep.
        if asleep {
            context.fill(Path(ellipseIn: CGRect(x: 20.6, y: 23.8, width: 2.8, height: 2.8)), with: .color(ink.opacity(0.7)))
        } else {
            var mouth = Path()
            let warmth = min(1, max(0, happy))
            let half = 2.4 + 0.5 * warmth
            mouth.move(to: CGPoint(x: 22 - half, y: 24.2))
            mouth.addQuadCurve(to: CGPoint(x: 22 + half, y: 24.2), control: CGPoint(x: 22, y: 26.8 + 0.7 * warmth))
            context.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
    }
}

/// Reports a view's frame in screen coordinates, whenever it is laid out anew.
private struct ScreenFrameReader: NSViewRepresentable {
    let changed: (CGRect) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }

    func updateNSView(_ view: Reader, context: Context) {
        view.changed = changed
        view.report()
    }

    final class Reader: NSView {
        var changed: ((CGRect) -> Void)?
        private var last = CGRect.zero

        override func layout() { super.layout(); report() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func report() {
            // After this layout pass: a SwiftUI state change in the middle of one is ignored.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                let frame = window.convertToScreen(self.convert(self.bounds, to: nil))
                if frame != self.last { self.last = frame; self.changed?(frame) }
            }
        }
    }
}
