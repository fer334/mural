import Foundation

/// The Gemini Live text-only preview wire format. It never accepts conversation or device data.
public enum GeminiLiveVoicePreview {
    public static let rate = 24_000
    public static let maximumPCMBytes = 8 * rate * 2
    public static let maximumFrameBytes = 256 * 1_024
    public static let minimumPCMBytes = rate / 3 * 2

    public enum Failure: Error {
        case unsupportedVoice, invalidReply, unavailable
    }

    public static func setup(model: String, voice: GeminiLiveVoice) throws -> Data {
        guard GeminiLiveVoice.choices(for: model).contains(voice) else { throw Failure.unsupportedVoice }
        return try JSONSerialization.data(withJSONObject: ["setup": [
            "model": "models/\(model)",
            "generationConfig": ["responseModalities": ["AUDIO"], "speechConfig": voice.speechConfig],
            "systemInstruction": ["parts": [["text": "Read the supplied sample aloud exactly once in clear English, then stop. Do not introduce, comment on, or repeat it."]]]
        ]])
    }

    public static func sampleRequest() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["realtimeInput": [
            "text": "Hello! A little practice every day makes a big difference."
        ]])
    }

    public struct Frame: Sendable {
        public let setupComplete: Bool
        public let audio: Data
        public let turnComplete: Bool
        public let goAway: Bool
    }

    private struct Event: Decodable {
        struct Content: Decodable {
            struct Turn: Decodable {
                struct Part: Decodable {
                    struct Blob: Decodable {
                        let mimeType: String
                        let data: Data
                    }
                    let inlineData: Blob?
                }
                let parts: [Part]?
            }
            let modelTurn: Turn?
            let turnComplete: Bool?
            let interrupted: Bool?
        }
        struct Shape: Decodable {}
        let setupComplete: Shape?
        let serverContent: Content?
        let error: Shape?
        let goAway: Shape?
    }

    public static func decode(_ data: Data) throws -> Frame {
        guard data.count <= maximumFrameBytes else { throw Failure.invalidReply }
        let event = try JSONDecoder().decode(Event.self, from: data)
        guard event.error == nil, event.serverContent?.interrupted != true else { throw Failure.unavailable }
        var audio = Data()
        for part in event.serverContent?.modelTurn?.parts ?? [] {
            guard let blob = part.inlineData else { continue }
            let fields = blob.mimeType.lowercased().split(separator: ";").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard fields.first == "audio/pcm", fields.contains("rate=\(rate)"),
                  blob.data.count.isMultiple(of: 2), blob.data.count <= maximumPCMBytes - audio.count
            else { throw Failure.invalidReply }
            audio.append(blob.data)
        }
        return Frame(setupComplete: event.setupComplete != nil, audio: audio,
                     turnComplete: event.serverContent?.turnComplete == true, goAway: event.goAway != nil)
    }

    public static func waveFile(pcm: Data) throws -> Data {
        guard (minimumPCMBytes...maximumPCMBytes).contains(pcm.count), pcm.count.isMultiple(of: 2) else {
            throw Failure.invalidReply
        }
        // Some successful provider turns contain silence instead of speech.
        let audible = pcm.withUnsafeBytes { bytes -> Bool in
            let u = bytes.bindMemory(to: UInt8.self)
            for i in stride(from: 0, to: u.count, by: 2) {
                let value = Int16(bitPattern: UInt16(u[i]) | (UInt16(u[i + 1]) << 8))
                if value > 32 || value < -32 { return true }
            }
            return false
        }
        guard audible else { throw Failure.unavailable }

        func littleEndian<T: FixedWidthInteger>(_ value: T) -> Data {
            var le = value.littleEndian
            return withUnsafeBytes(of: &le) { Data($0) }
        }
        var wav = Data("RIFF".utf8)
        wav += littleEndian(UInt32(36 + pcm.count))
        wav += Data("WAVEfmt ".utf8)
        wav += littleEndian(UInt32(16))
        wav += littleEndian(UInt16(1)) // PCM
        wav += littleEndian(UInt16(1)) // mono
        wav += littleEndian(UInt32(rate))
        wav += littleEndian(UInt32(rate * 2))
        wav += littleEndian(UInt16(2)) // block alignment
        wav += littleEndian(UInt16(16))
        wav += Data("data".utf8)
        wav += littleEndian(UInt32(pcm.count))
        wav += pcm
        return wav
    }
}
