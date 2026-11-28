import AppKit
import CoreImage
import SwiftUI

/// The warm glow of everything media in the island: the pad, a hovered thumbnail.
enum IslandMediaStyle {
    static let accent = Color(hue: 0.085, saturation: 0.42, brightness: 1)
}

/// The island's "lamp" palette, after Orc. The island stays black (it has to melt into the camera notch, in light and dark mode
/// alike), so warmth comes from what sits on it: text and icons in a soft cream instead of screen white, hover plates
/// and tracks tinted toward amber, and a faint ember glow at the bottom of the open island.
enum IslandLamp {
    /// Text and icons: warm white, like paper under a lamp.
    static let cream = Color(red: 1, green: 0.965, blue: 0.915)
    /// Plates, tracks and hairlines, used at low opacity: a little more amber so it still reads warm at 6–16%.
    static let warm = Color(red: 1, green: 0.91, blue: 0.8)
    /// The lamp itself: glows, the empty states' marks.
    static let glow = IslandMediaStyle.accent
    /// The bottom of the open island, a dark amber the black fades into.
    static let ember = Color(red: 0.2, green: 0.12, blue: 0.05)
    /// Dark text on a cream or amber fill.
    static let ink = Color(red: 0.13, green: 0.09, blue: 0.05)
    /// Hover and press feedback.
    static let hover = Animation.easeOut(duration: 0.16)
    /// Titles and figures use the rounded system face: softer, friendlier digits.
    static func title(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Claude's terracotta, for everything about Claude.
enum ClaudeLook {
    static let tint = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let tintHex = "#D97757"
    static let deep = Color(red: 0.66, green: 0.31, blue: 0.22)
    static let soft = Color(red: 0.95, green: 0.66, blue: 0.52)
}

struct IslandHeaderButton: View {
    /// Each control has its own colour, like the switches in Settings.
    enum Accent {
        case back, apps, pin, settings, add, close

        var colors: [Color] {
            switch self {
            case .back: [Color(white: 0.62), Color(white: 0.40)]
            case .apps: [Color(red: 0.70, green: 0.64, blue: 1.0), Color(red: 0.45, green: 0.36, blue: 0.93)]
            case .pin: [Color(red: 1.0, green: 0.80, blue: 0.42), Color(red: 0.95, green: 0.54, blue: 0.20)]
            case .settings: [Color(red: 0.55, green: 0.86, blue: 0.98), Color(red: 0.20, green: 0.55, blue: 0.86)]
            case .add: [Color(red: 0.62, green: 0.92, blue: 0.62), Color(red: 0.20, green: 0.68, blue: 0.42)]
            case .close: [Color(red: 1.0, green: 0.58, blue: 0.54), Color(red: 0.90, green: 0.26, blue: 0.28)]
            }
        }
    }

    let title: String
    let icon: String
    var accent = Accent.back
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let lit = selected || hovering
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(lit ? AnyShapeStyle(Color.white) : AnyShapeStyle(accent.colors[0]))
                .shadow(color: .black.opacity(lit ? 0.28 : 0), radius: 1, y: 0.5)
                .frame(width: 26, height: 26)
                .background {
                    // At rest a tint of the control's colour; lit, the colour itself.
                    Circle().fill(lit ? AnyShapeStyle(LinearGradient(colors: accent.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                      : AnyShapeStyle(accent.colors[1].opacity(0.20)))
                }
                .overlay(Circle().strokeBorder(Color.white.opacity(lit ? 0.22 : 0.07), lineWidth: 0.6))
                .shadow(color: accent.colors[0].opacity(lit ? 0.55 : 0), radius: 7)
                .scaleEffect(hovering ? 1.08 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: hovering)
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: selected)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A labelled button of an alarm row; the first one is filled in the alarm's colour.
struct IslandAlarmButton: View {
    let icon: String?
    let title: String
    let primary: Bool
    let tint: Color
    let perform: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10.5, weight: .bold)) }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(primary ? IslandLamp.ink : IslandLamp.cream)
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(primary ? tint.opacity(hovering ? 1 : 0.9) : IslandLamp.warm.opacity(hovering ? 0.2 : 0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }
}

struct IslandRowButton: View {
    let icon: String?
    let title: String
    var small = false
    let perform: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            Group {
                if let icon {
                    Image(systemName: icon).font(.system(size: small ? 9 : 12, weight: .bold)).compatSymbolReplace()
                } else {
                    Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                }
            }
            .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : (small ? 0.55 : 0.8)))
            .frame(minWidth: 26, minHeight: 26)
            .padding(.horizontal, icon == nil ? 6 : 0)
            .background(Capsule().fill(IslandLamp.warm.opacity(hovering ? 0.14 : (icon == nil ? 0.08 : 0))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(title)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }
}

/// A process that just started (or started waiting), announced for a few seconds below the notch: its mark, title,

/// One line of text that slides back and forth when it does not fit, resting at each end.
struct IslandMarquee: View {
    let text: String
    @State private var shift: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let natural = IslandService.textWidth(text, .systemFont(ofSize: 12, weight: .semibold))
            let label = Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.85)).lineLimit(1)
            Group {
                if !reduceMotion && natural > proxy.size.width {
                    label.fixedSize().offset(x: shift)
                        .task(id: text) { await run(distance: natural - proxy.size.width) }
                } else {
                    label
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
        }
    }

    private func run(distance: CGFloat) async {
        shift = 0
        let travel = Double(distance) / 30 + 0.3
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation(.easeInOut(duration: travel)) { shift = -distance }
            try? await Task.sleep(nanoseconds: UInt64((travel + 1.5) * 1_000_000_000))
            withAnimation(.easeInOut(duration: travel)) { shift = 0 }
            try? await Task.sleep(nanoseconds: UInt64(travel * 1_000_000_000))
        }
    }
}

/// A player control: just the symbol, a soft circle under the pointer; the middle one (play / pause) larger.

struct IslandTransportButton: View {
    let action: IslandContent.Action
    let prominent: Bool
    let perform: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            Group {
                if let icon = action.icon {
                    Image(systemName: icon).font(.system(size: prominent ? 22 : 16, weight: .semibold))
                        .compatSymbolReplace()
                } else {
                    Text(action.title).font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : 0.85))
            .frame(minWidth: prominent ? 44 : 36, minHeight: prominent ? 44 : 36)
            .padding(.horizontal, action.icon == nil ? 8 : 0)
            .background(Capsule().fill(IslandLamp.warm.opacity(hovering ? 0.12 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(action.title)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
    }
}

/// Single and double taps on the notch row. With buttons in the row (the open island: app icons, pin) the taps go on a
/// layer behind it: a double-tap gesture on the row itself makes every button wait out the double-click interval.
/// The closed island has only icons and text in the row, so the taps sit on the row and catch clicks on them too.
/// A click on the notch row opens the island at once: there is no double-click here, since a double-click gesture

struct IslandActionLabelStyle: LabelStyle {
    let hasIcon: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            if hasIcon { configuration.icon }
            configuration.title
        }
    }
}

struct IslandLiveText<Label: View>: View {
    let content: IslandContent
    @ViewBuilder let label: (String) -> Label

    var body: some View {
        if content.ticks {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let text = content.trailingText(at: context.date) { label(text) }
            }
        } else if let text = content.trailing {
            label(text)
        }
    }
}

/// Cover art from an https URL or a data URL. Shows a dim tile while loading or when the image does not load.
struct IslandArtwork: View {
    let source: String
    let size: CGFloat
    let radius: CGFloat

    @ObservedObject private var store = IslandArtworkStore.shared

    var body: some View {
        Group {
            if let image = store.image(for: source) {
                Image(nsImage: image).resizable().scaledToFill().transition(.opacity)
            } else {
                placeholder
            }
        }
        .animation(OrcMotion.gentle, value: store.image(for: source) != nil)
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.1))
    }
}

/// Cover art for the island, loaded once per source (https or data URL) and kept for the last few, with a colour taken
/// from each cover so a media activity's equalizer matches its art, as on a phone's lock screen.
@MainActor
final class IslandArtworkStore: ObservableObject {
    static let shared = IslandArtworkStore()

    @Published private var images: [String: NSImage] = [:]
    private var colors: [String: Color] = [:]
    private var order: [String] = []
    private var loading: Set<String> = []

    /// The image when it is in; starts loading it otherwise.
    func image(for source: String) -> NSImage? {
        if let image = images[source] { return image }
        load(source)
        return nil
    }

    /// The equalizer colour for a media activity: from its cover when loaded, else its tint, else white.
    func tint(for content: IslandContent) -> Color {
        if let source = content.image, let color = colors[source] { return color }
        if let source = content.image { load(source) }
        return Color(islandHex: content.tint) ?? .white
    }

    /// The image once it is in, waiting up to `timeout` seconds for a load that is under way (a flight draws the cover
    /// into its card, so it must be there).
    func loaded(_ source: String, timeout: TimeInterval) async -> NSImage? {
        if let image = images[source] { return image }
        load(source)
        let until = Date().addingTimeInterval(timeout)
        while images[source] == nil, Date() < until { try? await Task.sleep(nanoseconds: 40_000_000) }
        return images[source]
    }

    private func load(_ source: String) {
        guard !loading.contains(source), images[source] == nil else { return }
        loading.insert(source)
        // Never while a view is drawing: the result is published on a later turn of the run loop.
        Task { @MainActor in
            defer { loading.remove(source) }
            let data: Data?
            if source.hasPrefix("data:"), let comma = source.firstIndex(of: ",") {
                data = Data(base64Encoded: String(source[source.index(after: comma)...]))
            } else if let url = URL(string: source), url.scheme == "https" {
                data = try? await URLSession.shared.data(from: url).0
            } else {
                data = nil
            }
            guard let data, let image = NSImage(data: data) else { return }
            colors[source] = Self.accent(of: image)
            images[source] = image
            order.append(source)
            while order.count > 24 {
                let old = order.removeFirst()
                images[old] = nil
                colors[old] = nil
            }
        }
    }

    /// The cover's average colour, made bright and clear enough to read on black.
    private static func accent(of image: NSImage) -> Color? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &pixel, rowBytes: 4,
                                                                   bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let color = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.usingColorSpace(.sRGB)?.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        // A grey cover gives a soft white; a coloured one keeps its hue, lifted to stand out on black.
        let lifted = NSColor(hue: hue, saturation: saturation < 0.12 ? 0 : min(max(saturation * 1.3, 0.35), 0.8),
                             brightness: max(brightness, 0.85), alpha: 1)
        return Color(nsColor: lifted)
    }
}

/// Four bars that bounce while playing and lie low and still while paused, like a player's level meter.
/// Each bar follows its own pair of slow waves, so the movement never visibly repeats. Still with Reduce Motion.
struct IslandEqualizer: View {
    let playing: Bool
    let tint: Color
    /// Drawn once into an image (a flight), so it must not animate.
    var frozen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Each bar's own pair of waves (speeds and offsets) and how much it moves: the middle bars reach highest, the outer
    /// ones stay lower, like a level meter around a beat.
    private static let bars: [(a: Double, b: Double, c: Double, reach: Double)] =
        [(2.3, 5.1, 0.7, 0.55), (3.4, 6.7, 1.9, 0.8), (2.9, 7.9, 3.1, 1), (3.8, 6.1, 4.4, 0.8), (2.6, 5.6, 5.3, 0.55)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 40, paused: frozen || !playing || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            // A slow swell over all the bars, so loud and quiet passages take turns.
            let swell = 0.75 + 0.25 * sin(time * 0.9)
            HStack(alignment: .center, spacing: IslandGeometry.equalizerGap) {
                ForEach(0..<Self.bars.count, id: \.self) { index in
                    Capsule()
                        .fill(LinearGradient(colors: [tint, tint.opacity(playing ? 0.55 : 0.35)], startPoint: .top, endPoint: .bottom))
                        .opacity(playing ? 1 : 0.5)
                        .frame(width: IslandGeometry.equalizerBar, height: height(index, time, swell))
                }
            }
            .frame(height: 16)
            .animation(OrcMotion.gentle, value: playing)
        }
    }

    private func height(_ index: Int, _ time: TimeInterval, _ swell: Double) -> CGFloat {
        // Paused: all bars the same short height, so it reads as a calm line rather than broken bars.
        guard playing else { return 3 }
        let bar = Self.bars[index]
        guard !reduceMotion else { return 3 + CGFloat(bar.reach) * 9 }
        // Three waves per bar: a slow body, a quicker flutter and a sharp kick that only shows on its peaks.
        let body = sin(time * bar.a + bar.c) * 0.5 + 0.5
        let flutter = sin(time * bar.b + bar.c * 1.7) * 0.5 + 0.5
        let kick = pow(max(0, sin(time * 2.2 + bar.c * 0.9)), 6)
        let level = min(1, (body * 0.55 + flutter * 0.3 + kick * 0.45) * swell * bar.reach)
        return 3 + CGFloat(level) * 13
    }
}

struct IslandRing: View {
    let progress: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 2.5)
            Circle().trim(from: 0, to: progress).stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }
    }
}

struct IslandRightClick: NSViewRepresentable {
    let action: @MainActor () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView(action: action) }
    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: @MainActor () -> Void
        init(action: @escaping @MainActor () -> Void) {
            self.action = action
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.type == .rightMouseDown || event.type == .rightMouseUp else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { action() }
        override func menu(for event: NSEvent) -> NSMenu? { nil }
    }
}

/// The island's outline. Under a notch: flat top, rounded bottom corners, and shoulders curving out into the menu bar
/// like the notch's own. Floating (no notch): rounded on every side, like the iPhone's Dynamic Island.
struct IslandShape: Shape {
    var radius: CGFloat
    /// The body is this much narrower than the rect on each side, room for the shoulders.
    var flare: CGFloat = 0
    /// How far the shoulders curve out (at most `flare`); it grows with the island so the top morphs with the body.
    var shoulder: CGFloat?
    /// The body never draws smaller than this (the physical notch), so a spring settling inwards cannot uncover it.
    var minimum: CGSize = .zero
    var floating = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, shoulder ?? flare) }
        set { radius = newValue.first; shoulder = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var rect = rect
        let width = max(rect.width, minimum.width + flare * 2), height = max(rect.height, minimum.height)
        rect = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
        if floating {
            let body = rect.insetBy(dx: flare, dy: 0)
            let r = max(0, min(radius, body.height / 2, body.width / 2))
            return Path(roundedRect: body, cornerSize: CGSize(width: r, height: r), style: .continuous)
        }
        let left = rect.minX + flare, right = rect.maxX - flare
        let r = min(radius, rect.height / 2, (right - left) / 2)
        let f = max(0, min(shoulder ?? flare, flare, rect.height / 2))
        var path = Path()
        path.move(to: CGPoint(x: left - f, y: rect.minY))
        path.addLine(to: CGPoint(x: right + f, y: rect.minY))
        if f > 0 { path.addQuadCurve(to: CGPoint(x: right, y: rect.minY + f), control: CGPoint(x: right, y: rect.minY)) }
        path.addLine(to: CGPoint(x: right, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: right - r, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: left + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - r), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.minY + f))
        if f > 0 { path.addQuadCurve(to: CGPoint(x: left - f, y: rect.minY), control: CGPoint(x: left, y: rect.minY)) }
        path.closeSubpath()
        return path
    }
}

/// A pulsing red edge around the island while an alarm waits for the user.
struct IslandAlarmGlow: View {
    let shape: IslandShape
    @State private var bright = false

    var body: some View {
        shape
            .stroke(Color(red: 0.89, green: 0.3, blue: 0.26).opacity(bright ? 0.95 : 0.3), lineWidth: bright ? 2.5 : 1.5)
            .shadow(color: Color(red: 0.89, green: 0.3, blue: 0.26).opacity(bright ? 0.8 : 0.2), radius: bright ? 14 : 4)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { bright = true } }
    }
}

extension Color {
    init?(islandHex hex: String?) {
        guard let hex, hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

/// The picture of a source that is not a web page (a song, a new task): artwork, title and subtitle on a dark rounded
/// card, drawn once into an image for `IslandFlight` when the caller has no picture of its own.
struct IslandFlightCard: View {
    let content: IslandContent
    let size: CGSize

    var body: some View {
        let inner = max(size.height - 20, 24)
        HStack(spacing: 12) {
            Group {
                if let image = content.image {
                    IslandArtwork(source: image, size: inner, radius: 8)
                } else {
                    Image(systemName: content.icon ?? "app.dashed")
                        .font(.system(size: inner * 0.42, weight: .semibold))
                        .foregroundStyle(Color(islandHex: content.tint) ?? .white)
                        .frame(width: inner, height: inner)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                if let subtitle = content.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: size.width, height: size.height)
        .background(Color(white: 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

/// A faint, slow light that breathes out from under the bare notch while the pointer rests on it and nothing runs.
/// The black notch covers its middle, so only a soft rim shows around the edge. Cool and quiet: it must not draw the eye.
struct IslandIdleGlow: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.62, green: 0.70, blue: 0.86), Color(red: 0.74, green: 0.68, blue: 0.90)],
                    startPoint: UnitPoint(x: 0.5 + 0.35 * cos(t * 0.7), y: 0), endPoint: UnitPoint(x: 0.5 - 0.35 * cos(t * 0.7), y: 1)))
                .blur(radius: 9)
                .offset(y: 3)
                .opacity(active ? 0.26 + 0.06 * sin(t * 1.3) : 0)
                .scaleEffect(active ? 1 : 0.85, anchor: .top)
                .animation(.easeInOut(duration: 0.5), value: active)
        }
        .allowsHitTesting(false)
    }
}

/// An activity's picture: a cover (a song's) fills the box; an app's icon (Productive's) sits inside it at a symbol's size.
struct IslandMark: View {
    let source: String
    let cover: Bool
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        if cover {
            IslandArtwork(source: source, size: size, radius: radius)
        } else {
            IslandArtwork(source: source, size: (size * 0.66).rounded(), radius: radius * 0.7)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.08)))
        }
    }
}

extension View {
    /// Right-click shows the island's own menu (`IslandMenuPanel`) instead of the system one.
    func islandMenu(appID: UUID?, store: AppStore, extra: [IslandMenuPanel.Entry] = []) -> some View {
        overlay { IslandRightClick { IslandMenuPanel.show(appID: appID, store: store, extra: extra) } }
    }
}

/// Tells `changed` how tall a view lays itself out, whenever that changes: a native page asks the island for exactly
/// the room it needs.
struct IslandHeightReporter: ViewModifier {
    let changed: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content.background(GeometryReader { proxy in
            Color.clear
                .onAppear { changed(proxy.size.height) }
                .onChange(of: proxy.size.height) { changed($0) }
        })
    }
}

/// An activity's progress, redrawn each second while it moves with time (a countdown of known length).
struct IslandLiveProgress<Content: View>: View {
    let content: IslandContent
    var frozen = false
    @ViewBuilder let draw: (Double) -> Content

    var body: some View {
        if content.drawsOwnProgress, !frozen {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                draw(content.progress(at: context.date) ?? 0)
            }
        } else {
            draw(content.progress(at: Date()) ?? 0)
        }
    }
}
