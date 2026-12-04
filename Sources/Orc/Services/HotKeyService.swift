import AppKit
import Carbon
import Foundation

/// A global shortcut: a key and Carbon modifiers (`controlKey | optionKey | cmdKey | shiftKey`).
struct HotKeyCombo: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// Stored for a shortcut the user cleared, so the default does not come back.
    static let cleared = HotKeyCombo(keyCode: .max, modifiers: 0)
    var isCleared: Bool { keyCode == .max }

    /// Carbon modifiers for an event's flags.
    static func modifiers(of flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    var label: String {
        if isCleared { return "Not set" }
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    private static func keyName(_ code: UInt32) -> String {
        let special: [Int: String] = [
            kVK_Space: "␣", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = special[Int(code)] { return name }
        let letters: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        ]
        return letters[Int(code)] ?? "Key \(code)"
    }
}

/// The shortcuts that work in every app, by name. Each name has a default, a place in the settings and a handler.
enum HotKeyAction: String, CaseIterable, Identifiable {
    case island, screenshot, recorder
    var id: String { rawValue }

    var title: String {
        switch self {
        case .island: "Open the notch"
        case .screenshot: "Screenshot"
        case .recorder: "Recorder"
        }
    }

    var detail: String {
        switch self {
        case .island: "Opens and closes the notch."
        case .screenshot: "Drag over an area; Space picks a window."
        case .recorder: "Opens the choice of what to record: screen, window or area."
        }
    }

    var defaultCombo: HotKeyCombo {
        let both = UInt32(controlKey | optionKey)
        switch self {
        case .island: return HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: both)
        case .screenshot: return HotKeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: both)
        case .recorder: return HotKeyCombo(keyCode: UInt32(kVK_ANSI_R), modifiers: both)
        }
    }
}

extension AppSettings {
    /// The shortcut for an action: the user's, else the default; nil when cleared (or, for the notch, switched off).
    func hotKey(_ action: HotKeyAction) -> HotKeyCombo? {
        if action == .island, !hotKeyEnabled { return nil }
        let combo = hotKeyBindings?[action.rawValue] ?? action.defaultCombo
        return combo.isCleared ? nil : combo
    }
}

final class HotKeyService {
    static let shared = HotKeyService()

    /// What happens when an action's shortcut is pressed.
    var handler: ((HotKeyAction) -> Void)?

    private var refs: [HotKeyAction: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private static let signature = "ORC1".fourCharCode

    private init() {}

    /// Installs the Carbon handler once and registers each action's shortcut; call again after a setting changed.
    func apply(_ settings: AppSettings) {
        installHandler()
        for (_, ref) in refs { UnregisterEventHotKey(ref) }
        refs = [:]
        for (index, action) in HotKeyAction.allCases.enumerated() {
            guard let combo = settings.hotKey(action) else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers,
                                             EventHotKeyID(signature: Self.signature, id: UInt32(index + 1)),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs[action] = ref }
            else { AppLog.info("Hotkey \(action.rawValue) \(combo.label) not registered (\(status))", source: "hotkey") }
        }
    }

    private func installHandler() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let index = Int(id.id) - 1
            if HotKeyAction.allCases.indices.contains(index) {
                let action = HotKeyAction.allCases[index]
                HotKeyService.shared.handler?(action)
            }
            return noErr
        }, 1, &eventType, nil, &handlerRef)
    }
}

private extension String {
    var fourCharCode: FourCharCode {
        var result: FourCharCode = 0
        for scalar in unicodeScalars.prefix(4) { result = (result << 8) + FourCharCode(scalar.value) }
        return result
    }
}
