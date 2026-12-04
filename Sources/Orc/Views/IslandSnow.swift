import SwiftUI

/// A few soft flakes drifting down inside the open island. Cheap on purpose: 28 dots at 20 fps,
/// computed from the clock (no state), and the view exists only while the island is open.
struct IslandSnow: View {
    private static let count = 28

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for i in 0..<Self.count {
                    let seed = Double(i) * 12.9898
                    let r1 = Self.unit(seed), r2 = Self.unit(seed + 7.31), r3 = Self.unit(seed + 3.17)
                    let radius = 0.7 + r1 * 1.1
                    let speed = 9 + r2 * 13                       // points per second: slow
                    let travel = size.height + 12
                    let y = (r3 * travel + t * speed).truncatingRemainder(dividingBy: travel) - 6
                    let sway = sin(t * (0.4 + r1 * 0.5) + seed) * 5
                    let x = r2 * size.width + sway
                    let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.18 + r3 * 0.3)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func unit(_ x: Double) -> Double {
        let v = sin(x) * 43758.5453
        return v - v.rounded(.down)
    }
}
