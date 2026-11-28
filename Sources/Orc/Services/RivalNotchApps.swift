import AppKit
import Foundation

/// Other apps that draw their own panel at the notch, and who gets to draw it.
///
/// Chubi and Orc are two builds of the same island and honour each other: the owner chosen in either app's menu bar
/// menu is sent to the other (distributed notification), the newest choice wins, and the one that is not the owner keeps
/// running (timers, music, integrations) but draws no notch. Other notch apps (NotchNook, Alcove, ...) cannot be told:
/// choosing one of them as the owner makes this app give way while that app runs.
///
/// Rule: draw unless the owner is another app that is running now. With no owner chosen, or the owner not running, the
/// app that runs draws.
@MainActor
final class RivalNotchApps: ObservableObject {
    static let shared = RivalNotchApps()

    struct Rival: Equatable, Identifiable {
        var id: pid_t
        var name: String
        /// Lowercased: what the owner setting holds.
        var key: String { name.lowercased() }
    }

    /// This app, as the owner setting names it.
    nonisolated static let selfKey = "chubi"
    nonisolated static let selfName = "Chubi"
    /// This app's key while it was called NotchApps: still in saved settings, and still Orc's default owner.
    nonisolated static let legacyKey = "notchapps"
    nonisolated static let channel = Notification.Name("app.notchapps.notchOwner")
    /// Who draws when nobody has chosen and both run: this app (Orc is told so, see `current`).
    nonisolated static let defaultOwner: String? = nil

    /// Bundle IDs known by name; an app that is not listed is still found by its name.
    nonisolated static let bundleIDs: Set<String> = [
        "lo.cafe.NotchNook", "com.henrikruscon.Alcove", "theboringteam.boringnotch", "ai.orc.pm",
        "com.mrkai77.Notchmeister", "com.iconfactory.Notchmeister",
    ]
    nonisolated static let names: Set<String> = ["notchnook", "alcove", "boring.notch", "boring notch", "the boring notch", "orc", "notchmeister", "notchnest", "notchy"]

    @Published private(set) var running: [Rival] = []
    private var observers: [NSObjectProtocol] = []
    private var store: AppStore { .shared }

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // The list can still hold an app that is quitting when its notification arrives: look again a moment later.
                MainActor.assumeIsolated {
                    self?.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { self?.refresh() } }
                }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Self.channel, object: nil, queue: .main) { [weak self] note in
            let owner = note.userInfo?["owner"] as? String
            let at = (note.userInfo?["at"] as? NSNumber)?.doubleValue ?? 0
            MainActor.assumeIsolated { self?.received(owner: owner, at: at, from: note.userInfo?["from"] as? String) }
        })
        adoptNewName()
        // Tell a peer that is already running what we know, so both agree after either one starts.
        broadcast()
    }

    func refresh() {
        let me = ProcessInfo.processInfo.processIdentifier
        let found = NSWorkspace.shared.runningApplications.compactMap { app -> Rival? in
            guard !app.isTerminated, app.processIdentifier != me, app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  Self.isRival(bundleID: app.bundleIdentifier, name: app.localizedName) else { return nil }
            return Rival(id: app.processIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "App")
        }
        if found != running {
            running = found
            // A peer that just started may have missed what we know.
            broadcast()
        }
    }

    // MARK: Owner

    /// Whose notch is drawn: nil until the user chooses.
    var owner: String? { store.settings.islandNotchOwner }

    /// The owner is this app, nobody was chosen, or the chosen one is not running.
    func isYielding(in store: AppStore) -> Bool {
        Self.yields(owner: store.settings.islandNotchOwner, running: running.map(\.name))
    }

    /// Pure rule. The chosen owner counts while it is this app or runs; otherwise the default owner does (Chubi over
    /// Orc), so two apps never both draw. Give way when the one that counts is another app that runs.
    nonisolated static func yields(owner: String?, running: [String]) -> Bool {
        let running = Set(running.map { $0.lowercased() })
        let chosen = owner?.lowercased().nilIfEmpty.map { $0 == legacyKey ? selfKey : $0 }
        let counts = chosen.flatMap { $0 == selfKey || running.contains($0) ? $0 : nil } ?? defaultOwner
        guard let counts, counts != selfKey else { return false }
        return running.contains(counts)
    }

    /// Whether `key` is the notch that shows now (this app counts as chosen when nobody else that runs was).
    func isOwner(_ key: String) -> Bool {
        if key == Self.selfKey { return !isYielding(in: store) }
        return (store.settings.islandNotchOwner ?? Self.defaultOwner) == key && isYielding(in: store)
    }

    /// The user chose whose notch shows. Sent to the other apps.
    func choose(_ key: String) {
        var updated = store.settings
        updated.islandNotchOwner = key
        updated.islandNotchOwnerAt = Date().timeIntervalSince1970
        store.settings = updated
        broadcast()
    }

    func takeBack() { choose(Self.selfKey) }

    /// A choice as it reads now, for sending and receiving. Orc looks for a running app with the owner's name and by
    /// default expects "notchapps", which no app is called any more. So an old choice of this app is renamed and made
    /// a moment newer, and "nobody chose" is sent as this app with the oldest time, which any real choice beats.
    nonisolated static func current(owner: String?, at: Double?) -> (owner: String, at: Double) {
        guard let owner else { return (selfKey, 1) }
        if owner == legacyKey { return (selfKey, (at ?? 0) + 1) }
        return (owner, at ?? 0)
    }

    /// A saved choice of "notchapps" becomes a choice of "chubi".
    private func adoptNewName() {
        guard store.settings.islandNotchOwner == Self.legacyKey else { return }
        let renamed = Self.current(owner: Self.legacyKey, at: store.settings.islandNotchOwnerAt)
        var updated = store.settings
        updated.islandNotchOwner = renamed.owner
        updated.islandNotchOwnerAt = renamed.at
        store.settings = updated
    }

    private func broadcast() {
        let choice = Self.current(owner: store.settings.islandNotchOwner, at: store.settings.islandNotchOwnerAt)
        DistributedNotificationCenter.default().postNotificationName(
            Self.channel, object: nil,
            userInfo: ["owner": choice.owner, "at": choice.at, "from": Self.selfKey],
            deliverImmediately: true)
    }

    /// A choice from another app: the newest one wins. A peer that is behind gets ours back.
    private func received(owner sent: String?, at sentAt: Double, from: String?) {
        guard from != Self.selfKey, let sent else { return }
        let (owner, at) = Self.current(owner: sent, at: sentAt)
        let mine = store.settings.islandNotchOwnerAt ?? 0
        if at > mine {
            var updated = store.settings
            updated.islandNotchOwner = owner
            updated.islandNotchOwnerAt = at
            store.settings = updated
            // The peer still holds the old name: tell it the new one.
            if owner != sent { broadcast() }
        } else if at < mine {
            broadcast()
        }
    }

    nonisolated static func isRival(bundleID: String?, name: String?) -> Bool {
        if let bundleID, bundleIDs.contains(bundleID) { return true }
        if let name, names.contains(name.lowercased()) { return true }
        return false
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
