import SwiftUI

/// The launcher behind + in the open island: every island app as a tile. A tile opens the app's island page (or card)
/// right here, to start something. Apps already running something are not offered.
/// Right-click a tile: Keep in the island / Remove from the island (the app hears `orc.island.tracked()` / `track`).
struct IslandLauncher: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    @State private var problem: String?

    private func delete(_ app: MiniAppDefinition) {
        do {
            try withAnimation(OrcMotion.snappy) { try store.deleteClaudeApp(app) }
            service.deleteCandidate = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    var body: some View {
        let apps = service.launcherApps(in: store)
        let running = Set(service.runningApps(in: store).map(\.id))
        Group {
            if apps.isEmpty {
                Text("No apps in the island")
                    .font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.45))
                    .frame(maxWidth: .infinity, minHeight: IslandGeometry.launcherTile)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: IslandGeometry.launcherColumns), spacing: 6) {
                    ForEach(apps, id: \.id) { app in
                        let tracked = service.isTracked(app.id, in: store)
                        if service.deleteCandidate == app.id {
                            IslandDeleteTile(name: app.name, problem: problem,
                                             confirm: { delete(app) },
                                             cancel: { withAnimation(OrcMotion.snappy) { service.deleteCandidate = nil } })
                        } else {
                            IslandLauncherTile(app: app, running: running.contains(app.id), tracked: tracked,
                                               delete: store.isDeletable(app) ? {
                                                   problem = nil
                                                   withAnimation(OrcMotion.snappy) { service.deleteCandidate = app.id }
                                               } : nil) {
                                withAnimation(IslandMotion.swipe) { service.launch(app.id, store: store) }
                            }
                            .islandMenu(appID: app.id, store: store)
                        }
                    }
                }
                // The tiles keep their size, centred, however wide the island is.
                .frame(maxWidth: 400)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 18)
    }
}

struct IslandLauncherTile: View {
    let app: MiniAppDefinition
    let running: Bool
    var tracked = false
    /// Set for apps that can be deleted: a small cross shows on the tile under the pointer.
    var delete: (() -> Void)?
    let perform: () -> Void
    @State private var hovering = false
    @State private var hoverStart = Date()

    private var glyph: IslandAppGlyph { IslandAppGlyph(app: app) }

    var body: some View {
        let glyph = glyph
        Button(action: perform) {
            VStack(spacing: 6) {
                // No plate behind it: the icon itself carries the app's colours, and plays under the pointer.
                IslandAnimatedIcon(glyph: glyph, symbol: app.icon.isEmpty ? "app.dashed" : app.icon, animating: hovering, since: hoverStart,
                                   colored: running)
                    .frame(width: 32, height: 32)
                    .shadow(color: glyph.colors[0].opacity(hovering || running ? 0.5 : 0), radius: 8, y: 1)
                    .frame(width: 38, height: 38)
                    .scaleEffect(hovering ? 1.16 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
                .overlay(alignment: .bottomTrailing) {
                    if running { Circle().fill(Color.green).frame(width: 8, height: 8).overlay(Circle().stroke(Color.black, lineWidth: 1.5)) }
                }

                // The title stays put: only its brightness changes under the pointer, with no spring.
                Text(app.name).font(.system(size: 10.5, weight: running ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(hovering ? 1 : running ? 0.95 : 0.5)).lineLimit(1)
                    .animation(nil, value: hovering)
            }
            .frame(maxWidth: .infinity, minHeight: IslandGeometry.launcherTile)
            // A running app stands on a plate of its own colour; one that is not running is only its quiet mark.
            .background {
                if running {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(glyph.colors[0].opacity(hovering ? 0.22 : 0.14))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(glyph.colors[0].opacity(0.32), lineWidth: 0.8))
                }
            }
            .opacity(running || hovering ? 1 : 0.72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(running ? "\(app.name) is running" : "Open \(app.name)")
        .accessibilityValue(running ? "Running" : "")
        .overlay(alignment: .topTrailing) {
            if let delete, hovering {
                Button(action: delete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color(red: 0.93, green: 0.30, blue: 0.30)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .padding(.trailing, 14)
                .help("Delete \(app.name)")
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .onHover { inside in
            if inside { hoverStart = Date() }
            hovering = inside
        }
    }
}

/// The tile of an app about to be deleted: it asks once, in its own place.
struct IslandDeleteTile: View {
    let name: String
    var problem: String?
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                circle("trash.fill", Color(red: 0.93, green: 0.30, blue: 0.30), "Move \(name) to the Trash", confirm)
                circle("arrow.uturn.backward", Color.white.opacity(0.18), "Keep \(name)", cancel)
            }
            .frame(height: 38)
            Text(problem ?? "Delete?")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: IslandGeometry.launcherTile)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.93, green: 0.30, blue: 0.30).opacity(0.13)))
        .help(problem ?? "\(name) goes to the Trash with what it saved")
    }

    private func circle(_ icon: String, _ color: Color, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(color))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(title)
    }
}

/// Which drawn, moving icon an app has on the launcher, and its colours. The bundled apps each have their own;
/// anything else keeps its SF Symbol, which bounces.
enum IslandAppGlyph: Equatable {
    case claude, media, files, gauge, symbol(seed: Int)

    init(app: MiniAppDefinition) {
        switch app.runtimeID {
        case "claude": self = .claude
        case "media": self = .media
        case "files": self = .files
        case "running-apps": self = .gauge
        default: self = .symbol(seed: app.name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 })
        }
    }

    var colors: [Color] {
        switch self {
        case .claude: [Color(red: 0.97, green: 0.66, blue: 0.47), Color(red: 0.80, green: 0.38, blue: 0.27)]
        case .media: [Color(red: 1.0, green: 0.45, blue: 0.60), Color(red: 0.78, green: 0.30, blue: 0.92)]
        case .files: [Color(red: 1.0, green: 0.84, blue: 0.40), Color(red: 0.96, green: 0.58, blue: 0.22)]
        case .gauge: [Color(red: 0.45, green: 0.55, blue: 1.0), Color(red: 0.66, green: 0.36, blue: 0.96)]
        case .symbol(let seed):
            [Color(hue: Double(seed) / 360, saturation: 0.65, brightness: 0.95),
             Color(hue: (Double(seed) + 40).truncatingRemainder(dividingBy: 360) / 360, saturation: 0.75, brightness: 0.8)]
        }
    }
}

/// An app's icon drawn stroke by stroke, so it can move: checks tick themselves off, the timer's hand goes round, the
/// gauge's needle swings. Still, it rests in one pose; under the pointer it plays in a loop.
struct IslandAnimatedIcon: View {
    let glyph: IslandAppGlyph
    let symbol: String
    let animating: Bool
    let since: Date
    /// Drawn in the app's colours even while still (an active app on the launcher).
    var colored = false

    var body: some View {
        // White at rest; the app's colours while the pointer is on it, or while the app is active.
        let lit = animating || colored
        let gradient = lit ? AnyShapeStyle(LinearGradient(colors: glyph.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                 : AnyShapeStyle(Color.white.opacity(0.82))
        if case .symbol = glyph {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { timeline in
                let t = animating ? timeline.date.timeIntervalSince(since) : 0
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold)).foregroundStyle(gradient)
                    .rotationEffect(.degrees(animating ? sin(t * 5) * 9 * exp(-t * 0.6) : 0))
                    .offset(y: animating ? -abs(sin(t * 4)) * 2.5 * exp(-t * 0.8) : 0)
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animating)) { timeline in
                let t = animating ? max(0, timeline.date.timeIntervalSince(since)) : nil
                Canvas { context, size in
                    // Drawn on a 22 pt grid, in the app's own two colours.
                    context.scaleBy(x: size.width / 22, y: size.height / 22)
                    let ink = lit
                        ? GraphicsContext.Shading.linearGradient(Gradient(colors: glyph.colors), startPoint: CGPoint(x: 2, y: 2), endPoint: CGPoint(x: 20, y: 20))
                        : GraphicsContext.Shading.color(.white.opacity(0.82))
                    switch glyph {
                    case .claude: Self.drawClaude(&context, t: t, ink: ink)
                    case .media: Self.drawMedia(&context, t: t, ink: ink)
                    case .files: Self.drawFiles(&context, t: t, ink: ink)
                    case .gauge: Self.drawGauge(&context, t: t, ink: ink)
                    case .symbol: break
                    }
                }
            }
        }
    }

    private static let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)

    /// 0…1 inside `from…to`, eased.
    private static func ramp(_ value: Double, _ from: Double, _ to: Double) -> Double {
        let x = min(1, max(0, (value - from) / (to - from)))
        return x * x * (3 - 2 * x)
    }

    /// Claude: a burst of rays that turns slowly and breathes, ray by ray.
    private static func drawClaude(_ context: inout GraphicsContext, t: Double?, ink: GraphicsContext.Shading) {
        let center = CGPoint(x: 11, y: 11)
        let turn = t.map { $0 * 0.5 } ?? 0
        for index in 0..<10 {
            let angle = Double(index) / 10 * 2 * .pi - .pi / 2 + turn
            let beat = t.map { 1.4 * sin($0 * 4.2 + Double(index) * 1.9) } ?? 0
            let length = (index % 2 == 0 ? 9.2 : 7.2) + beat
            var ray = Path()
            ray.move(to: CGPoint(x: center.x + cos(angle) * 2.2, y: center.y + sin(angle) * 2.2))
            ray.addLine(to: CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length))
            context.stroke(ray, with: ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }

    /// A play triangle inside a record that sends out rings while it plays.
    private static func drawMedia(_ context: inout GraphicsContext, t: Double?, ink: GraphicsContext.Shading) {
        let center = CGPoint(x: 11, y: 11)
        let radius = 8.6
        context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                       with: ink, style: stroke)
        if let t {
            let p = (t / 1.3).truncatingRemainder(dividingBy: 1)
            let ring = radius + 2.6 * p
            context.opacity = 1 - p
            context.stroke(Path(ellipseIn: CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)),
                           with: ink, style: StrokeStyle(lineWidth: 1.2))
            context.opacity = 1
        }
        let pop = t.map { 1 + 0.12 * sin($0 * 6) } ?? 1
        var play = Path()
        play.move(to: CGPoint(x: 9, y: 11 - 4 * pop))
        play.addLine(to: CGPoint(x: 9 + 6.2 * pop, y: 11))
        play.addLine(to: CGPoint(x: 9, y: 11 + 4 * pop))
        play.closeSubpath()
        context.fill(play, with: ink)
    }

    /// A tray that a sheet drops into, again and again.
    private static func drawFiles(_ context: inout GraphicsContext, t: Double?, ink: GraphicsContext.Shading) {
        var tray = Path()
        tray.move(to: CGPoint(x: 2.6, y: 12.4))
        tray.addLine(to: CGPoint(x: 2.6, y: 17))
        tray.addQuadCurve(to: CGPoint(x: 5, y: 19.4), control: CGPoint(x: 2.6, y: 19.4))
        tray.addLine(to: CGPoint(x: 17, y: 19.4))
        tray.addQuadCurve(to: CGPoint(x: 19.4, y: 17), control: CGPoint(x: 19.4, y: 19.4))
        tray.addLine(to: CGPoint(x: 19.4, y: 12.4))
        tray.addLine(to: CGPoint(x: 15, y: 12.4))
        tray.addQuadCurve(to: CGPoint(x: 7, y: 12.4), control: CGPoint(x: 11, y: 17.6))
        tray.closeSubpath()
        context.stroke(tray, with: ink, style: stroke)
        let p = t.map { ($0 / 1.5).truncatingRemainder(dividingBy: 1) }
        let drop = p.map { -5 + 5 * ramp($0, 0, 0.55) } ?? 0
        context.opacity = p.map { ramp($0, 0, 0.15) * (1 - ramp($0, 0.8, 1)) } ?? 1
        let sheet = Path(roundedRect: CGRect(x: 7.4, y: 2.4 + drop, width: 7.2, height: 8.2), cornerRadius: 1.6)
        context.stroke(sheet, with: ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        context.opacity = 1
    }

    /// A gauge: the needle swings up under load and settles back, the arc lighting up to where it points.
    private static func drawGauge(_ context: inout GraphicsContext, t: Double?, ink: GraphicsContext.Shading) {
        let center = CGPoint(x: 11, y: 13), radius = 8.0
        let start = 150.0, sweep = 240.0
        // 0…1 along the arc: a restless load.
        var level: Double = 0.62
        if let t {
            let slow: Double = 0.34 * sin(t * 2.6)
            let quick: Double = 0.12 * sin(t * 7.3 + 1)
            level = 0.5 + slow + quick
        }
        var arc = Path()
        arc.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        context.opacity = t == nil ? 1 : 0.4
        context.stroke(arc, with: ink, style: stroke)
        context.opacity = 1
        if t != nil { context.stroke(arc.trimmedPath(from: 0, to: min(1, max(0, level))), with: ink, style: stroke) }
        let angle = (start + sweep * level) * .pi / 180
        var needle = Path()
        needle.move(to: center)
        needle.addLine(to: CGPoint(x: center.x + cos(angle) * 5.2, y: center.y + sin(angle) * 5.2))
        context.stroke(needle, with: ink, style: stroke)
        context.fill(Path(ellipseIn: CGRect(x: center.x - 1.5, y: center.y - 1.5, width: 3, height: 3)), with: ink)
    }
}

/// One activity on the overview: cover or icon, title and subtitle, live time or equalizer, the app's buttons as icons,
