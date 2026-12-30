import FoundationModels
import SlopcordCore

/// The AI that is built into macOS. Free, private, and works offline.
enum AppleAI {
    /// What the user has to do before the AI can be used, or nil when it's ready.
    static var problem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.appleIntelligenceNotEnabled):
            "Turn on Apple Intelligence in System Settings > Apple Intelligence & Siri."
        case .unavailable(.modelNotReady):
            "macOS is still getting its AI ready. Leave your Mac on Wi-Fi and power for a while."
        case .unavailable(.deviceNotEligible): "This Mac can't run Apple's built-in AI."
        case .unavailable: "Apple's built-in AI isn't available right now."
        }
    }

    /// Loads the AI ahead of time, so the first reply isn't slow.
    static func warmUp() { LanguageModelSession().prewarm() }

    /// Returns nil when Apple's safety filter or language support rules out an answer.
    static func reply(to messages: [AIMessage]) async throws -> String? {
        guard let newest = messages.last, newest.role == "user" else { return nil }
        let entries: [Transcript.Entry] = messages.dropLast().map { message in
            let segments = [Transcript.Segment.text(.init(content: message.content))]
            switch message.role {
            case "system": return .instructions(.init(segments: segments, toolDefinitions: []))
            case "user": return .prompt(.init(segments: segments))
            default: return .response(.init(assetIDs: [], segments: segments))
            }
        }
        let session = LanguageModelSession(transcript: Transcript(entries: entries))
        do {
            let options = GenerationOptions(temperature: 0.8, maximumResponseTokens: 80)
            return Prompt.clean(try await session.respond(to: newest.content, options: options).content)
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: return nil
            default: throw error
            }
        }
    }
}
