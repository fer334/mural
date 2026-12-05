import Foundation

/// A purgeable cache for synthetic preview audio. It does not receive keys or conversation data.
public struct GeminiVoiceSampleCache {
    // Bump when changing the preview prompt, fixed phrase or audio format.
    private static let sampleRevision = 1
    private static let maxEntries = 16
    private let directory: URL?
    private let files = FileManager.default
    private let attributes: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]

    public init(directory: URL?) { self.directory = directory }

    public func sample(for voice: GeminiLiveVoice, model: String) -> Data? {
        guard let url = file(for: voice, model: model),
              let info = try? url.resourceValues(forKeys: attributes),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (44...(44 + GeminiLiveVoicePreview.maximumPCMBytes)).contains(size),
              let wav = try? Data(contentsOf: url), wav.count == size, Self.isValid(wav) else { return nil }
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return wav
    }

    /// Best-effort persistence, so a full disk does not prevent playing a newly downloaded sample.
    public func store(_ wav: Data, for voice: GeminiLiveVoice, model: String) {
        guard let directory, let url = file(for: voice, model: model), Self.isValid(wav) else { return }
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try wav.write(to: url, options: .atomic)
            prune(except: url, in: directory)
        } catch { return }
    }

    private func file(for voice: GeminiLiveVoice, model: String) -> URL? {
        guard GeminiLiveVoice.choices(for: model).contains(voice), model.utf8.count <= 80,
              model.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 })
        else { return nil }
        return directory?.appendingPathComponent("\(model)--\(voice.rawValue)--v\(Self.sampleRevision).wav", isDirectory: false)
    }

    private static func isValid(_ wav: Data) -> Bool {
        guard (44...(44 + GeminiLiveVoicePreview.maximumPCMBytes)).contains(wav.count),
              let expected = try? GeminiLiveVoicePreview.waveFile(pcm: Data(wav.dropFirst(44))) else { return false }
        return expected == wav
    }

    private func prune(except latest: URL, in directory: URL) {
        guard let urls = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(attributes), options: .skipsHiddenFiles) else { return }
        let candidates: [(URL, Date)] = urls.compactMap { url in
            guard url.pathExtension == "wav", url.lastPathComponent != latest.lastPathComponent,
                  let info = try? url.resourceValues(forKeys: attributes),
                  info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
            return (url, info.contentModificationDate ?? .distantPast)
        }
        for (url, _) in candidates.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.maxEntries - 1) {
            try? files.removeItem(at: url)
        }
    }
}
