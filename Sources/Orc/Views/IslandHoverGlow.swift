import SwiftUI

/// A soft light around the closed island that gathers toward a nearby pointer (after Orc). It is drawn from the
/// island's own outline in the island's own frame, so it grows and shrinks exactly with it.
struct IslandHoverGlow: View {
    var light: IslandHoverLight
    var shape: IslandShape
    var still = false

    /// The light as drawn. It eases after the pointer in a transaction of its own: an animation attached to this view
    /// would also take over the island's change of size, and the light would run ahead of it.
    @State private var shown = IslandHoverLight.zero

    private static let coolWhite = Color(red: 0.78, green: 0.88, blue: 1)

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            // The pointer's side of the outline, in the frame's own proportions (the shoulders stick out on each side).
            let focus = UnitPoint(x: (shape.flare + shown.anchor.x * (width - shape.flare * 2)) / width, y: shown.anchor.y)
            ZStack {
                // A continuous halo stays around the whole visible perimeter, even with no nearby pointer.
                shape.stroke(Self.coolWhite.opacity(0.23), lineWidth: 7).blur(radius: 6.5)
                shape.stroke(Color.white.opacity(0.30), lineWidth: 1.5).blur(radius: 0.9)
                // A thicker, brighter section of that same contour blends into the uniform halo; no detached spot.
                shape.stroke(RadialGradient(colors: [Self.coolWhite.opacity(0.30), .clear], center: focus, startRadius: 0, endRadius: 55),
                             lineWidth: 13)
                    .blur(radius: 5.5)
                    .opacity(shown.intensity)
                shape.stroke(RadialGradient(stops: [.init(color: .white.opacity(0.44), location: 0),
                                                    .init(color: Self.coolWhite.opacity(0.18), location: 0.42),
                                                    .init(color: .clear, location: 1)],
                                            center: focus, startRadius: 0, endRadius: 55), lineWidth: 2.4)
                    .blur(radius: 0.8)
                    .opacity(shown.intensity)
            }
        }
        .onAppear { shown = light }
        .onChange(of: light) { next in withAnimation(still ? nil : .easeOut(duration: 0.18)) { shown = next } }
    }
}
