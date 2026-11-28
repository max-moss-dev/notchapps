import Foundation

/// A cursor-following pool of light. The notch's silhouette, contents and input geometry never change.
struct IslandHoverLight: Equatable {
    var anchor = CGPoint(x: 0.5, y: 1)
    var intensity: CGFloat = 0
    static let zero = IslandHoverLight()
    static let reach: CGFloat = 110
    var isVisible: Bool { intensity > 0 }

    static func response(to point: CGPoint, rect: CGRect, enabled: Bool = true, reduceMotion: Bool = false) -> Self {
        guard enabled, !reduceMotion, rect.width > 0, rect.height > 0,
              point.x.isFinite, point.y.isFinite, point.y <= rect.maxY else { return .zero }
        let x = min(max(point.x, rect.minX), rect.maxX)
        let y = min(max(point.y, rect.minY), rect.maxY)
        let distance = hypot(point.x - x, point.y - y)
        guard distance < reach else { return .zero }
        let t = 1 - distance / reach
        let beside = point.x < rect.minX || point.x > rect.maxX
        return Self(anchor: CGPoint(x: (x - rect.minX) / rect.width,
                                    y: beside ? min(1, max(0.35, (rect.maxY - y) / rect.height)) : 1),
                    intensity: t * t * (3 - 2 * t))
    }
}
