import Foundation

/// Preset speech voices offered by this app for the verified Google AI Studio live model.
public enum GeminiLiveVoice: String, CaseIterable, Sendable {
    case kore = "Kore"
    case aoede = "Aoede"
    case charon = "Charon"
    case fenrir = "Fenrir"
    case leda = "Leda"
    case orus = "Orus"
    case puck = "Puck"
    case zephyr = "Zephyr"

    // Google documents prebuilt_voice_config for 3.8 Live:
    // https://aistudio.google.com/docs/live-api/capabilities#change-voice-and-language
    // Preset names: https://docs.cloud.google.com/gemini-enterprise-agent-platform/models/live-api/configure-language-voice#voices
    public static func choices(for model: String) -> [Self] {
        model == "gemini-3.8-live" ? allCases : []
    }

    public static func selected(for model: String, defaults: UserDefaults = .standard) -> Self? {
        let voices = choices(for: model)
        guard let fallback = voices.first else { return nil }
        guard let value = defaults.string(forKey: preferenceKey(for: model)),
              let voice = Self(rawValue: value), voices.contains(voice) else { return fallback }
        return voice
    }

    @discardableResult
    public func save(for model: String, defaults: UserDefaults = .standard) -> Bool {
        guard Self.choices(for: model).contains(self) else { return false }
        defaults.set(rawValue, forKey: Self.preferenceKey(for: model))
        return true
    }

    public var speechConfig: [String: [String: [String: String]]] {
        ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": rawValue]]]
    }

    private static func preferenceKey(for model: String) -> String {
        "mural.google-ai-studio.live-voice.\(model)"
    }
}
