import AppKit

/// The flight a Claude artifact or miniapp asks for: a card lifts off under the pointer and flies into the notch.
/// It is only an animation. The island keeps its size, its status and its open page, and no miniapp is needed.
/// The page decides when it happens (`fly_to_notch`, or `flight` beside a state write); nothing is guessed from state.
@MainActor
enum ClaudeArtifactFlight {
    private static let contentKeys: Set<String> = ["title", "subtitle", "icon", "tint", "endsAt", "trailing"]

    /// The card's content from a page's options; nil when they cannot be drawn.
    static func content(options: [String: Any], fallbackTitle: String) -> IslandContent? {
        var params = options.filter { contentKeys.contains($0.key) && !($0.value is NSNull) }
        let title = (params["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if title.isEmpty { params["title"] = fallbackTitle }
        return try? IslandContent(params: params)
    }

    /// Where the card starts: centred on the pointer and kept on its screen. A pointer in the notch (or so close that
    /// there is nothing to see) starts it just below.
    nonisolated static func origin(pointer: CGPoint, screen: CGRect, notch: CGRect, size: CGSize) -> CGRect {
        let x = min(screen.maxX - size.width, max(screen.minX, pointer.x - size.width / 2))
        var y = min(screen.maxY - size.height, max(screen.minY, pointer.y - size.height / 2))
        let rect = CGRect(x: x, y: y, width: size.width, height: size.height)
        if rect.intersects(notch) { y = notch.minY - size.height - 40 }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// False when nothing flew: the island is off, Reduce Motion is on, or several cards are in the air already.
    static func play(options: [String: Any], fallbackTitle: String, store: AppStore) -> Bool {
        guard let content = content(options: options, fallbackTitle: fallbackTitle) else { return false }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return false }
        let geometry = IslandService.shared.geometry
        let source = origin(pointer: pointer, screen: screen.frame, notch: geometry.screenRect(for: geometry.notch),
                            size: FlightSource.cardSize)
        return IslandFlight.intoNotch(from: source, content: content, store: store)
    }
}
