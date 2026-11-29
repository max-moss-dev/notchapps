import SwiftUI

/// The Player app: what plays on this Mac, with its cover, position and controls, and what played before it.
struct IslandMediaApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var media = NowPlayingService.shared
    @ObservedObject private var shelf = ShelfStore.shared

    private static let accent = Color(red: 1.0, green: 0.45, blue: 0.58)

    var body: some View { page.islandPreviews(service, store) }

    private var page: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // What the page asks room for: the player (or what stands in for it) and the latest recordings.
                VStack(spacing: 12) {
                    player
                    if !shelf.captures(.recording).isEmpty { recordings }
                }
                .modifier(IslandHeightReporter(changed: report))
                if (store.settings.islandMedia ?? true), media.available, media.track != nil, !media.history.isEmpty { earlier }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder private var player: some View {
        if !(store.settings.islandMedia ?? true) {
            message("Player is switched off", action: "Turn on") {
                store.setIslandSwitch(\.islandMedia, on: true)
                media.sync(store: store)
            }
        } else if !media.available {
            message("This macOS does not share what is playing", action: nil) {}
        } else if let track = media.track {
            card(track)
        } else {
            message("Nothing is playing", action: "Open Music") {
                service.close(store: store)
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                }
            }
        }
    }

    private var recordings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Screen recordings").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.42))
            IslandCaptureStrip(capture: .recording, service: service, store: store)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The page asks for the room of what plays now; what played before shows when the island is dragged larger.
    private func report(_ height: CGFloat) {
        if let app = service.app(.media, in: store) { service.resize(app, height: height + 20) }
    }

    private func card(_ track: NowPlayingTrack) -> some View {
        let tint = coverTint
        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                cover(side: 92, radius: 16)
                    .shadow(color: tint.opacity(track.playing ? 0.55 : 0.2), radius: 18, y: 5)
                    .scaleEffect(track.playing ? 1 : 0.94)
                    .animation(OrcMotion.bouncy, value: track.playing)
                    .onTapGesture { open() }
                    .help("Open \(track.appName ?? "the player")")
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let id = track.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 15, height: 15)
                        }
                        Text(track.appName ?? "Now playing").font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(IslandLamp.cream.opacity(0.5)).lineLimit(1)
                        Spacer(minLength: 4)
                        IslandEqualizer(playing: track.playing, tint: tint)
                    }
                    Text(track.title).font(IslandLamp.title(16)).foregroundStyle(IslandLamp.cream).lineLimit(1)
                    Text([track.artist, track.album].compactMap { $0 }.joined(separator: " — "))
                        .font(.system(size: 12)).foregroundStyle(IslandLamp.cream.opacity(0.6)).lineLimit(1)
                    HStack(spacing: 14) {
                        control("backward.fill", "Previous", size: 15) { media.perform(.previous) }
                        control(track.playing ? "pause.fill" : "play.fill", track.playing ? "Pause" : "Play", size: 21) { media.perform(.toggle) }
                        control("forward.fill", "Next", size: 15) { media.perform(.next) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if let duration = track.duration {
                TimelineView(.periodic(from: .now, by: track.playing ? 0.5 : 60)) { context in
                    progress(position: track.position(at: context.date) ?? 0, duration: duration, tint: tint)
                }
            }
        }
    }

    private var coverTint: Color {
        guard let image = media.artwork, let color = Self.average(image) else { return Self.accent }
        return color
    }

    /// The cover's average colour, lifted to read on black.
    private static func average(_ image: NSImage) -> Color? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: saturation < 0.12 ? 0 : min(max(saturation * 1.3, 0.35), 0.8),
                     brightness: max(brightness, 0.85))
    }

    @ViewBuilder private func cover(side: CGFloat, radius: CGFloat) -> some View {
        Group {
            if let image = media.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Self.accent.opacity(0.8), Color(red: 0.55, green: 0.25, blue: 0.75)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: side * 0.36, weight: .bold)).foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The position as a bar that can be clicked or dragged to move in the track.
    private func progress(position: Double, duration: Double, tint: Color) -> some View {
        HStack(spacing: 10) {
            Text(IslandContent.clock(position, roundingUp: false)).frame(minWidth: 34, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(IslandLamp.warm.opacity(0.14))
                    Capsule().fill(tint).frame(width: max(4, proxy.size.width * min(1, position / duration)))
                }
                .frame(height: 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    media.seek(to: duration * min(1, max(0, value.location.x / max(1, proxy.size.width))))
                })
            }
            .frame(height: 16)
            Text("-" + IslandContent.clock(max(0, duration - position))).frame(minWidth: 40, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(IslandLamp.cream.opacity(0.55))
    }

    private func control(_ icon: String, _ title: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        IslandTransportButton(action: .init(id: title, title: title, icon: icon), prominent: size > 18, perform: action)
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Earlier").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(IslandLamp.cream.opacity(0.42))
            ForEach(media.history, id: \.identity) { track in
                HStack(spacing: 8) {
                    Image(systemName: "music.note").font(.system(size: 10)).foregroundStyle(Self.accent)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.accent.opacity(0.14)))
                    Text(track.title).font(.system(size: 12, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.85)).lineLimit(1)
                    if let artist = track.artist {
                        Text(artist).font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.45)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func message(_ text: String, action: String?, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            IslandMascot(mood: .calm).frame(width: 48, height: 37)
            Text(text).font(IslandLamp.title(13, .medium)).foregroundStyle(IslandLamp.cream.opacity(0.7))
            Text("Music, videos and podcasts from any app show here.")
                .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.42))
            if let action {
                Button(action: perform) {
                    Text(action).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 26)
                        .background(Capsule().fill(Self.accent.opacity(0.75)))
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    private func open() {
        service.close(store: store)
        media.openPlayer()
    }
}
