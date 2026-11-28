import SwiftUI

/// A soft light around the closed island that gathers toward a nearby pointer (after Orc). It is drawn from the
/// island's own outline in the island's own frame, so it grows and shrinks exactly with it.
struct IslandHoverGlow: View {
    var light: IslandHoverLight
    var shape: IslandShape

    private static let coolWhite = Color(red: 0.78, green: 0.88, blue: 1)

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            // The pointer's side of the outline, in the frame's own proportions (the shoulders stick out on each side).
            let focus = UnitPoint(x: (shape.flare + light.anchor.x * (width - shape.flare * 2)) / width, y: light.anchor.y)
            ZStack {
                // A continuous halo stays around the whole visible perimeter, even with no nearby pointer.
                shape.stroke(Self.coolWhite.opacity(0.23), lineWidth: 7).blur(radius: 6.5)
                shape.stroke(Color.white.opacity(0.30), lineWidth: 1.5).blur(radius: 0.9)
                // A thicker, brighter section of that same contour blends into the uniform halo; no detached spot.
                shape.stroke(RadialGradient(colors: [Self.coolWhite.opacity(0.30), .clear], center: focus, startRadius: 0, endRadius: 55),
                             lineWidth: 13)
                    .blur(radius: 5.5)
                    .opacity(light.intensity)
                shape.stroke(RadialGradient(stops: [.init(color: .white.opacity(0.44), location: 0),
                                                    .init(color: Self.coolWhite.opacity(0.18), location: 0.42),
                                                    .init(color: .clear, location: 1)],
                                            center: focus, startRadius: 0, endRadius: 55), lineWidth: 2.4)
                    .blur(radius: 0.8)
                    .opacity(light.intensity)
            }
        }
    }
}
