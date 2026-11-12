import Foundation
import WebKit

/// Runs an app's tool by calling the handler its page registered with `window.orc.tools.register`.
@MainActor
enum AppToolRunner {
    private final class Weak { weak var webView: WKWebView?; init(_ webView: WKWebView) { self.webView = webView } }
    private static var webViews: [UUID: Weak] = [:]

    static func register(_ webView: WKWebView, for appID: UUID) {
        webViews[appID] = Weak(webView)
    }

    static func webView(for appID: UUID) -> WKWebView? { webViews[appID]?.webView }

}
