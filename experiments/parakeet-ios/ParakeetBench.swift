import AVFoundation
import CryptoKit
import FluidAudio
import SwiftUI

private enum Variant: String, CaseIterable, Identifiable, Sendable {
    case ultra = "Ultra", redux = "Redux"
    var id: Self { self }
    var version: AsrModelVersion { self == .ultra ? .ultra : .redux }
    var repo: Repo { self == .ultra ? .parakeetUltra : .parakeetRedux }
    var revision: String { self == .ultra ? "95eaa59a39d4394f047a4dc5cce480388a60d1b6" : "8c5ef97a29cd120dc76b354b3f22b7fec3b486f9" }
    var size: String { self == .ultra ? "about 630 MB" : "about 220 MB" }
    var root: URL {
        URL.cachesDirectory.appending(path: "ParakeetBench").appending(path: revision)
    }
    var folder: URL { root.appending(path: repo.folderName) }
}

private enum BenchError: LocalizedError {
    case invalidDownload, missingFixtures, badFixture
    var errorDescription: String? {
        switch self {
        case .invalidDownload: return "Download incomplete or failed integrity checks."
        case .missingFixtures: return "Synthetic fixtures are not bundled. Run generate-fixtures.sh before building."
        case .badFixture: return "Invalid synthetic clip. Expected a short mono 16 kHz clip."
        }
    }
}

private struct Fixture: Decodable, Sendable {
    let id: String
    let label: String
    let reference: String
}

private enum Bench {
    static func installed(_ variant: Variant) -> Bool {
        let marker = variant.root.appending(path: ".installed")
        return FileManager.default.fileExists(atPath: marker.path)
            && AsrModels.modelsExist(at: variant.folder, version: variant.version)
    }

    static func download(_ variant: Variant) async throws {
        ModelRegistry.baseURL = "https://huggingface.co"
        ModelRegistry.revisionOverrides = [variant.repo.remotePath: variant.revision]
        try await ModelHub.download(variant.repo, to: variant.root)

        // AsrModels' legacy vocabulary fallback uses main. Stage this file from the exact revision instead.
        let vocabularyURL = try ModelRegistry.resolveModel(variant.repo.remotePath, "parakeet_vocab.json", revision: variant.revision)
        let (data, response) = try await URLSession.shared.data(from: vocabularyURL)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              digest == "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735" else {
            throw BenchError.invalidDownload
        }
        try data.write(to: variant.folder.appending(path: "parakeet_vocab.json"), options: .atomic)
        guard AsrModels.modelsExist(at: variant.folder, version: variant.version) else { throw BenchError.invalidDownload }
        try Data().write(to: variant.root.appending(path: ".installed"), options: .atomic)
    }

    static func remove(_ variant: Variant) throws {
        if FileManager.default.fileExists(atPath: variant.root.path) {
            try FileManager.default.removeItem(at: variant.root)
        }
    }

    static func run(_ variant: Variant) async throws -> String {
        guard installed(variant) else { throw BenchError.invalidDownload }
        let manifest = Bundle.main.resourceURL?.appending(path: "BenchFixtures/fixtures.json")
        guard let manifest, let data = try? Data(contentsOf: manifest) else { throw BenchError.missingFixtures }
        let fixtures = try JSONDecoder().decode([Fixture].self, from: data)
        guard fixtures.count == 3 else { throw BenchError.missingFixtures }
        let started = ProcessInfo.processInfo.systemUptime
        let thermalStart = thermalLabel
        // This pinned API loads from disk directly. It cannot retry by going online.
        let models = try AsrModels.loadLocal(from: variant.folder, version: variant.version)
        let manager = AsrManager(models: models)
        let loaded = ProcessInfo.processInfo.systemUptime - started
        let audio = try fixtures.map { fixture -> [Float] in
            let resourceDirectory = manifest.deletingLastPathComponent()
            return try readSamples(resourceDirectory.appending(path: fixture.id + ".wav"))
        }
        var report: [String] = [
            "\(variant.rawValue) · \(variant.revision.prefix(8))",
            "Model load: \(seconds(loaded))",
        ]
        for pass in 1...2 {
            var edits = 0, totalWords = 0
            let start = ProcessInfo.processInfo.systemUptime
            for (index, fixture) in fixtures.enumerated() {
                var state = try TdtDecoderState(decoderLayers: variant.version.decoderLayers)
                let result = try await manager.transcribe(audio[index], decoderState: &state)
                let reference = words(fixture.reference)
                edits += distance(reference, words(result.text))
                totalWords += reference.count
                if pass == 1 { report.append("\(fixture.label)\nRef: \(fixture.reference)\nASR: \(result.text)") }
            }
            let duration = ProcessInfo.processInfo.systemUptime - start
            let percent = totalWords == 0 ? 0 : Double(edits) * 100 / Double(totalWords)
            report.append(String(format: "Pass %d: %@ · %.1f%% WER (%d edits / %d words)", pass, seconds(duration), percent, edits, totalWords))
        }
        await manager.cleanup()
        report.append("Thermal: \(thermalStart) → \(thermalLabel)")
        return report.joined(separator: "\n\n")
    }

    private static func readSamples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard format.sampleRate == 16_000, format.channelCount == 1,
              file.length >= 16_000, file.length <= 16_000 * 15,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
              else { throw BenchError.badFixture }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { throw BenchError.badFixture }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private static var thermalLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    private static func seconds(_ value: TimeInterval) -> String { String(format: "%.2f s", value) }

    private static func words(_ text: String) -> [String] {
        text.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    private static func distance(_ reference: [String], _ actual: [String]) -> Int {
        var row = Array(0...actual.count)
        for (i, expected) in reference.enumerated() {
            var next = [i + 1]
            for (j, received) in actual.enumerated() {
                next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (expected == received ? 0 : 1)))
            }
            row = next
        }
        return row[actual.count]
    }
}

@main
struct ParakeetBenchApp: App {
    var body: some Scene { WindowGroup { BenchView() } }
}

private struct BenchView: View {
    @State private var variant: Variant = .ultra
    @State private var installed = false
    @State private var busy = false
    @State private var status = "Select a model to get started."
    @State private var confirmDownload = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Model", selection: $variant) {
                        ForEach(Variant.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Button(installed ? "Model downloaded" : "Download model (\(variant.size))") { confirmDownload = true }
                        .disabled(installed)
                    Button("Run offline benchmark") { run() }.disabled(!installed)
                    Button("Delete model files", role: .destructive) { remove() }
                } footer: {
                    Text("Separate from Mural. No microphone or API key. Only the explicit download needs internet.")
                }
                .disabled(busy)
                Section("Result") {
                    if busy { ProgressView() }
                    Text(status).textSelection(.enabled)
                }
            }
            .navigationTitle("Parakeet Bench")
            .onChange(of: variant, initial: true) {
                installed = Bench.installed(variant)
                status = installed ? "Install complete. You can switch to airplane mode before running." : "Select Download model to prepare this experiment."
            }
            .confirmationDialog("Download model?", isPresented: $confirmDownload, titleVisibility: .visible) {
                Button("Download \(variant.size)") { download() }
            } message: {
                Text("Connect to Wi-Fi. Only model files are downloaded from Hugging Face; no audio is uploaded.")
            }
        }
    }

    private func download() {
        let choice = variant
        busy = true
        status = "Downloading model files. Keep the app open."
        Task {
            defer { busy = false; installed = Bench.installed(choice) }
            do {
                try await Bench.download(choice)
                status = "Install complete. You can switch to airplane mode before running."
            } catch { status = "Download failed: \(error.localizedDescription). Retry or delete partial files." }
        }
    }

    private func run() {
        let choice = variant
        busy = true
        status = "Loading model and transcribing synthetic clips on this device…"
        Task {
            defer { busy = false }
            do {
                status = try await Task.detached(priority: .userInitiated) { try await Bench.run(choice) }.value
            } catch { status = "Benchmark failed: \(error.localizedDescription)" }
        }
    }

    private func remove() {
        do { try Bench.remove(variant); installed = false; status = "Downloaded files removed." }
        catch { status = "Delete failed: \(error.localizedDescription)" }
    }
}
