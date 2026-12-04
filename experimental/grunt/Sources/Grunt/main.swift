import AppKit

// Menu-bar-only app (no Dock icon). For a bundled build, also set LSUIElement in Info.plist.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = GruntApp()
app.delegate = delegate
app.run()
