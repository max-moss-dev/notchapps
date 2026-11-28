import AppKit

/// The flight a Claude artifact or miniapp asks for: a card lifts off under the pointer and flies into the notch, and
/// what it announces appears there as it arrives. Until then the notch waits: the status the miniapp publishes on
/// hearing of the same press is held, and the card turns into it. A flight nobody publishes anything for lands as a
/// notice of its own. The page decides when it happens (`fly_to_notch`, or `flight` beside a state write); nothing is
/// guessed from state.
@MainActor
enum ClaudeArtifactFlight {
    private static let contentKeys: Set<String> = ["title", "subtitle", "icon", "tint", "endsAt", "trailing"]

    /// The source of a card no miniapp speaks for.
    static let noticeSource = UUID(uuidString: "C1A0DE00-0000-4000-8000-00000000F11E")!
    static let noticeKey = "flight"
    /// How long a miniapp has to publish its status before the card takes off without it.
    private static let patience: TimeInterval = 0.25
    /// How long a landed notice stays, when it counts down to nothing.
    static let noticeSeconds: TimeInterval = 8
    private static var noticeEnd: Task<Void, Never>?

    /// The card's content from a page's options; nil when they cannot be drawn.
    static func content(options: [String: Any], fallbackTitle: String) -> IslandContent? {
        var params = options.filter { contentKeys.contains($0.key) && !($0.value is NSNull) }
        let title = (params["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if title.isEmpty { params["title"] = fallbackTitle }
        if params["icon"] == nil { params["icon"] = "sparkles" }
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

    /// The miniapps whose news wait for the card: the one that asked, or, for a flight nobody paired with a miniapp,
    /// every miniapp Claude made (any of them may be about to say the same thing).
    static func waiting(for appID: UUID?, in store: AppStore) -> [UUID] {
        appID.map { [$0] } ?? store.runtimeWebApps.filter { ClaudeMiniApps.owns($0.runtimeID) }.map(\.id)
    }

    /// False when nothing flies: the island is off, Reduce Motion is on, or several cards are in the air already. The
    /// notch then shows whatever the miniapp publishes at once.
    static func play(options: [String: Any], fallbackTitle: String, appID: UUID? = nil) -> Bool {
        guard IslandFlight.canFly, let content = content(options: options, fallbackTitle: fallbackTitle) else { return false }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return false }
        let service = IslandService.shared
        let geometry = service.geometry
        let source = origin(pointer: pointer, screen: screen.frame, notch: geometry.screenRect(for: geometry.idleSize),
                            size: FlightSource.cardSize)
        // Held from this moment: the pages hear of the change right after this returns.
        let holds = waiting(for: appID, in: .shared).map { (app: $0, token: service.holdForFlight($0)) }
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(patience)
            var speaker: UUID?
            while speaker == nil, Date() < deadline {
                speaker = holds.first { service.hasHeldNews($0.app) }?.app
                if speaker == nil { try? await Task.sleep(nanoseconds: 30_000_000) }
            }
            // Nothing new was said: the card lands on what the asking miniapp already shows, else as a notice.
            let standing = appID.flatMap { service.activity(for: $0)?.appID }
            let target = speaker ?? standing ?? noticeSource
            let notice = speaker == nil && standing == nil
                ? service.holdForFlight(noticeSource, landing: (noticeKey, content)) : nil
            IslandFlight.land(content: content, from: source, into: target) {
                holds.forEach { service.releaseFlight($0.app, token: $0.token) }
                if let notice {
                    service.releaseFlight(noticeSource, token: notice)
                    expireNotice(content)
                }
            }
        }
        return true
    }

    /// A countdown stays until it runs out; anything else has said its piece after a few seconds.
    static func noticeDuration(_ content: IslandContent, now: Date = Date()) -> TimeInterval {
        max(noticeSeconds, content.endsAt.map { $0.timeIntervalSince(now) + noticeSeconds } ?? 0)
    }

    private static func expireNotice(_ content: IslandContent) {
        noticeEnd?.cancel()
        let seconds = noticeDuration(content)
        noticeEnd = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            IslandService.shared.end(appID: noticeSource, key: noticeKey, announceStop: false)
        }
    }
}
