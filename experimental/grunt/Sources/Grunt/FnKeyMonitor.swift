import AppKit
import CoreGraphics

/// Detects Fn (globe) press/release. Primary: CGEventTap on flagsChanged (needs Input Monitoring).
/// Fallback: NSEvent global monitor (also needs Input Monitoring on recent macOS).
final class FnKeyMonitor {
    var onDown: (() -> Void)?
    var onUp: (() -> Void)?

    private var tap: CFMachPort?
    private var monitor: Any?
    private var isDown = false

    func start() {
        if !startTap() {
            NSLog("Grunt: CGEventTap unavailable (grant Input Monitoring); falling back to NSEvent monitor")
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
                self?.handle(fn: e.modifierFlags.contains(.function))
            }
        }
    }

    private func startTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let me = Unmanaged<FnKeyMonitor>.fromOpaque(refcon!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
            } else if type == .flagsChanged {
                me.handle(fn: event.flags.contains(.maskSecondaryFn))
            }
            return Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func handle(fn: Bool) {
        guard fn != isDown else { return }
        isDown = fn
        DispatchQueue.main.async { fn ? self.onDown?() : self.onUp?() }
    }
}
