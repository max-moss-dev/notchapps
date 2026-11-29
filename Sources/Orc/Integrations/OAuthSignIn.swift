import AppKit
import CryptoKit
import Foundation

/// "Sign in with X": opens the service in the browser through Chubi' auth server, which holds the client secret.
/// The token comes back once, bound to a random verifier only this app knows (PKCE style), so a copied link is useless.
/// See server/ and docs/integrations.md.
@MainActor
final class OAuthSignIn: ObservableObject {
    static let shared = OAuthSignIn()
    static let scheme = "chubi"

    /// The auth server. Override with the `CHUBI_AUTH_URL` environment variable or the `AuthServerURL` default
    /// when testing against `wrangler dev`. The `.invalid` address is a placeholder until Chubi has a domain.
    static var serverURL: URL {
        let text = ProcessInfo.processInfo.environment["CHUBI_AUTH_URL"]
            ?? UserDefaults.standard.string(forKey: "AuthServerURL")
            ?? "https://auth.chubi.invalid"
        return URL(string: text) ?? URL(string: "https://auth.chubi.invalid")!
    }

    /// Whether there is an auth server to sign in through. Until there is, services connect with a token only.
    static var isConfigured: Bool { serverURL.host?.hasSuffix(".invalid") == false }

    private struct Pending { let integrationID: String; let provider: String; let verifier: String; let startedAt: Date }
    private var pending: [String: Pending] = [:]
    /// Integration ids with a sign-in in progress (the browser is open).
    @Published private(set) var waiting: Set<String> = []

    private init() {}

    // MARK: Pure helpers (tested)

    nonisolated static func randomString(bytes: Int = 32) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return base64url(data)
    }

    nonisolated static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    nonisolated static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    nonisolated static func startURL(server: URL, provider: String, challenge: String, state: String) -> URL {
        var components = URLComponents(url: server.appendingPathComponent("start/\(provider)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "challenge", value: challenge), URLQueryItem(name: "state", value: state)]
        return components.url!
    }

    /// `chubi://oauth/<provider>?handoff=…&state=…`
    nonisolated static func parseCallback(_ url: URL) -> (provider: String, handoff: String, state: String)? {
        guard url.scheme == scheme, url.host == "oauth",
              let provider = url.pathComponents.dropFirst().first, !provider.isEmpty,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let handoff = items.first(where: { $0.name == "handoff" })?.value,
              let state = items.first(where: { $0.name == "state" })?.value else { return nil }
        return (provider, handoff, state)
    }

    // MARK: Flow

    /// Opens the browser. The answer arrives in `handle(url:)`.
    func begin(integrationID: String, provider: String) {
        let verifier = Self.randomString()
        let state = Self.randomString(bytes: 16)
        pending[state] = Pending(integrationID: integrationID, provider: provider, verifier: verifier, startedAt: Date())
        // Older attempts that never came back.
        pending = pending.filter { Date().timeIntervalSince($0.value.startedAt) < 900 }
        waiting.insert(integrationID)
        let url = Self.startURL(server: Self.serverURL, provider: provider, challenge: Self.challenge(for: verifier), state: state)
        NSWorkspace.shared.open(url)
    }

    func cancel(_ integrationID: String) { waiting.remove(integrationID) }

    /// The browser sent the user back (`chubi://oauth/…`).
    func handle(url: URL) {
        guard let callback = Self.parseCallback(url), let attempt = pending.removeValue(forKey: callback.state),
              attempt.provider == callback.provider else { return }
        Task { @MainActor in
            defer { waiting.remove(attempt.integrationID) }
            do {
                var request = URLRequest(url: Self.serverURL.appendingPathComponent("handoff"), timeoutInterval: 20)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "content-type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["handoff": callback.handoff, "verifier": attempt.verifier])
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let token = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["access_token"] as? String else {
                    throw IntegrationError.server("The sign-in expired. Try again.")
                }
                try IntegrationCredentials.save(token, for: attempt.integrationID)
                IntegrationRegistry.shared.setError(nil, for: attempt.integrationID)
                AppLog.info("Signed in to \(attempt.integrationID)", source: "integration")
            } catch {
                IntegrationRegistry.shared.setError(error.localizedDescription, for: attempt.integrationID)
            }
            IntegrationRunner.shared.refreshAll()
            // Brings the Settings window back in front of the browser.
            OrcSettings.open(.integrations)
        }
    }
}
