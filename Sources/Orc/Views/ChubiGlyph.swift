import AppKit

/// Chubi's silhouette for the menu bar: the round body with its forelock and two eyes cut out. A template image, so
/// macOS tints it for light, dark and highlighted menu bars. The app icon is drawn from `Assets/Chubi.svg`.
enum ChubiGlyph {
    static let menuBar: NSImage = {
        // Drawn on an 18×18 point grid, y upward.
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let unit = rect.width / 18
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * unit, y: y * unit) }
            func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: x * unit, y: y * unit, width: width * unit, height: height * unit))
            }
            NSColor.black.setFill()
            oval(1.5, 0.75, 15, 12).fill()
            let forelock = NSBezierPath()
            forelock.move(to: point(7.2, 12))
            forelock.curve(to: point(10.2, 17.4), controlPoint1: point(6.4, 14.6), controlPoint2: point(7.6, 17.1))
            forelock.curve(to: point(14.2, 13.8), controlPoint1: point(12.5, 17.6), controlPoint2: point(14.1, 16.1))
            forelock.curve(to: point(11.2, 14.7), controlPoint1: point(13.3, 15.0), controlPoint2: point(12.1, 15.3))
            forelock.curve(to: point(10.8, 12), controlPoint1: point(10.3, 14.1), controlPoint2: point(10.3, 13.1))
            forelock.close()
            forelock.fill()
            // The eyes are holes in the silhouette.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            oval(5.1, 5.0, 2.5, 3.4).fill()
            oval(10.4, 5.0, 2.5, 3.4).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = AppIdentity.name
        return image
    }()
}
