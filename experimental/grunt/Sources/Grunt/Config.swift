import Foundation

/// Settings via environment variables (experimental: no settings UI).
///   GRUNT_MODEL    WhisperKit model name, default "openai_whisper-base"
///                  (also: openai_whisper-tiny, openai_whisper-tiny.en, openai_whisper-small ...)
///   GRUNT_LANGUAGE ISO code ("en", "uk") or empty/unset = auto-detect
///   GRUNT_AX       "1" = try Accessibility insertion before paste
///   GRUNT_HOLD_MS  hold threshold, default 250
enum Config {
    static let env = ProcessInfo.processInfo.environment
    static let model = env["GRUNT_MODEL"] ?? "openai_whisper-base"
    static let language: String? = {
        guard let l = env["GRUNT_LANGUAGE"], !l.isEmpty else { return nil }
        return l
    }()
    static let tryAccessibility = env["GRUNT_AX"] == "1"
    static let holdSeconds = (Double(env["GRUNT_HOLD_MS"] ?? "") ?? 250) / 1000
}
