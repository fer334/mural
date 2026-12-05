import Foundation

/// RAM-only PCM16 captured after the existing Gemini mute and echo gates.
public struct LocalReviewAudio {
    public static let sampleRate = 16_000
    public static let maxSeconds = 60
    public static let maxBytes = sampleRate * maxSeconds * 2
    public static let minimumBytes = sampleRate
    public private(set) var pcm = Data()
    public private(set) var reachedLimit = false
    public init() {}

    public mutating func append(_ packet: Data) {
        guard !reachedLimit, packet.count.isMultiple(of: 2), !packet.isEmpty else { return }
        pcm.append(packet.prefix(Self.maxBytes - pcm.count))
        reachedLimit = pcm.count == Self.maxBytes
    }

    public static func floats(_ data: Data) -> [Float] {
        guard (minimumBytes...maxBytes).contains(data.count), data.count.isMultiple(of: 2) else { return [] }
        return data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            return stride(from: 0, to: bytes.count, by: 2).map { index in
                let word = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                return Float(Int16(bitPattern: word)) / 32_768
            }
        }
    }
}
