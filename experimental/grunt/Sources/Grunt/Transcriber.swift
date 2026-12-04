import Foundation
import WhisperKit

/// Wraps WhisperKit. Model is downloaded from Hugging Face on first run (cached afterwards).
final class Transcriber {
    private var pipe: WhisperKit?

    func load() async throws {
        pipe = try await WhisperKit(WhisperKitConfig(model: Config.model))
    }

    func transcribe(_ audio: [Float]) async throws -> String {
        guard let pipe else { throw NSError(domain: "Grunt", code: 2, userInfo: [NSLocalizedDescriptionKey: "model not loaded"]) }
        let options = DecodingOptions(
            task: .transcribe,
            language: Config.language,
            detectLanguage: Config.language == nil
        )
        let results = try await pipe.transcribe(audioArray: audio, decodeOptions: options)
        return results.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
