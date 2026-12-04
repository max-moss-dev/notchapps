import AppKit

final class GruntApp: NSObject, NSApplicationDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let fn = FnKeyMonitor()
    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private let indicator = Indicator()

    private var holdTimer: Timer?
    private var recording = false
    private var modelReady = false

    func applicationDidFinishLaunching(_ n: Notification) {
        setIcon("🗿")
        let menu = NSMenu()
        menu.addItem(withTitle: "Grunt — hold Fn to dictate (\(Config.model))", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        // Trigger the permission prompts up front.
        AudioRecorder.requestPermission { ok in if !ok { NSLog("Grunt: microphone denied") } }
        let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        if !AXIsProcessTrusted() { _ = AXIsProcessTrustedWithOptions(opts) }
        CGRequestListenEventAccess()

        fn.onDown = { [weak self] in self?.fnDown() }
        fn.onUp = { [weak self] in self?.fnUp() }
        fn.start()

        setIcon("⏳"); indicator.show("Loading model…")
        Task {
            do {
                try await transcriber.load()
                modelReady = true
                await MainActor.run { self.setIcon("🗿"); self.indicator.hide() }
            } catch {
                NSLog("Grunt: model load failed: \(error)")
                await MainActor.run { self.setIcon("⚠️"); self.indicator.show("Model failed") ; DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.indicator.hide() } }
            }
        }
    }

    private func setIcon(_ s: String) { item.button?.title = s }

    private func fnDown() {
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: Config.holdSeconds, repeats: false) { [weak self] _ in
            self?.beginRecording()
        }
    }

    private func beginRecording() {
        guard modelReady, !recording else { return }
        do {
            try recorder.start()
            recording = true
            setIcon("🔴"); indicator.show("● Listening")
        } catch {
            NSLog("Grunt: mic start failed: \(error)")
        }
    }

    private func fnUp() {
        holdTimer?.invalidate(); holdTimer = nil
        guard recording else { return } // released before threshold: plain Fn tap, ignore
        recording = false
        let audio = recorder.stop()
        setIcon("⏳"); indicator.show("Thinking…")
        guard audio.count > 16_000 / 4 else { reset(); return } // < 0.25 s of audio
        Task {
            let text = (try? await transcriber.transcribe(audio)) ?? ""
            await MainActor.run {
                self.reset()
                if !text.isEmpty { TextInserter.insert(text) }
            }
        }
    }

    private func reset() { setIcon("🗿"); indicator.hide() }
}
