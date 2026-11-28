import AppKit
import WebKit

/// Whether what is under the pointer can still scroll one way, so the island knows if a vertical swipe belongs to it or
/// to the island (the apps list).
@MainActor
enum IslandScrollProbe {
    /// `view` is the view the scroll event lands on, `point` the event's place in its window. `towardTop` is the way the
    /// content would move to show what is above. A web page answers a moment later, anything else at once.
    static func canScroll(from view: NSView?, at point: NSPoint, towardTop: Bool, answer: @escaping @MainActor (Bool) -> Void) {
        var current = view
        while let view = current {
            if let web = view as? WKWebView {
                // Page coordinates: from the top left, before the page's zoom.
                let local = web.convert(point, from: nil)
                let x = local.x / web.pageZoom, y = (web.isFlipped ? local.y : web.bounds.height - local.y) / web.pageZoom
                web.evaluateJavaScript("(\(script))(\(x), \(y), \(towardTop))") { result, _ in
                    MainActor.assumeIsolated { answer((result as? Bool) ?? false) }
                }
                return
            }
            if let scroll = view as? NSScrollView, canScroll(scroll, towardTop: towardTop) { return answer(true) }
            current = view.superview
        }
        answer(false)
    }

    static func canScroll(_ scroll: NSScrollView, towardTop: Bool) -> Bool {
        guard let document = scroll.documentView else { return false }
        let visible = scroll.contentView.bounds, content = document.frame, insets = scroll.contentView.contentInsets
        // What is hidden past each edge. In a flipped clip view the top is at the smallest y.
        let flipped = scroll.contentView.isFlipped
        let low = visible.minY - (content.minY - (flipped ? insets.top : insets.bottom))
        let high = content.maxY + (flipped ? insets.bottom : insets.top) - visible.maxY
        let (above, below) = flipped ? (low, high) : (high, low)
        return (towardTop ? above : below) > 1
    }

    /// The element under the point and everything around it, then the page itself.
    private static let script = """
    (x, y, up) => {
      const can = e => up ? e.scrollTop > 0.5 : e.scrollTop + e.clientHeight < e.scrollHeight - 1;
      const scrolls = e => /(auto|scroll|overlay)/.test(getComputedStyle(e).overflowY) && e.scrollHeight > e.clientHeight;
      let e = document.elementFromPoint(x, y);
      while (e && e.shadowRoot) {
        const inner = e.shadowRoot.elementFromPoint(x, y);
        if (!inner || inner === e) break;
        e = inner;
      }
      const root = document.scrollingElement || document.documentElement;
      for (; e && e !== root; e = e.parentElement || e.getRootNode().host) {
        if (scrolls(e) && can(e)) return true;
      }
      const locked = [document.documentElement, document.body].some(n => n && getComputedStyle(n).overflowY === 'hidden');
      return !locked && root.scrollHeight > root.clientHeight && can(root);
    }
    """
}
