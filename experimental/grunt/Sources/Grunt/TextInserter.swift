import AppKit
import ApplicationServices

/// Inserts text into the focused field of the frontmost app. Needs Accessibility permission.
enum TextInserter {
    static func insert(_ text: String) {
        if Config.tryAccessibility, insertViaAX(text) { return }
        pasteViaClipboard(text)
    }

    /// Replaces the current selection (= inserts at caret). Some apps report success but ignore it, hence opt-in.
    private static func insertViaAX(_ text: String) -> Bool {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused else { return false }
        let err = AXUIElementSetAttributeValue(el as! AXUIElement, kAXSelectedTextAttribute as CFString, text as CFString)
        return err == .success
    }

    private static func pasteViaClipboard(_ text: String) {
        let pb = NSPasteboard.general
        // Save all items/types so we can restore the user's clipboard.
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        pb.clearContents()
        pb.setString(text, forType: .string)

        let src = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9 // 'v'
        let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)

        // Give the target app time to read the pasteboard before restoring.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            pb.clearContents()
            for item in saved {
                let n = NSPasteboardItem()
                for (t, d) in item { n.setData(d, forType: t) }
                pb.writeObjects([n])
            }
        }
    }
}
