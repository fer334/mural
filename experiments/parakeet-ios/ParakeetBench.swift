import AVFoundation
import Combine
import CryptoKit
import Foundation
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

    static func words(_ text: String) -> [String] {
        text.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    static func distance(_ reference: [String], _ actual: [String]) -> Int {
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
                    NavigationLink("Compare with your voice") { ReadAloudView(variant: variant) }.disabled(!installed)
                    Button("Delete model files", role: .destructive) { remove() }
                } footer: {
                    Text("Separate from Mural. Compare with your voice uses the microphone only while recording. No audio is saved or uploaded.")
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

private struct ReadPrompt: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let reference: String

    static let all = [
        Self(id: "morning", label: "English · Daily routine", reference: "I usually take the bus to work, but today I walked through the park."),
        Self(id: "coffee", label: "English · Ordering", reference: "Could I have a cup of coffee and a glass of water, please?"),
        Self(id: "trip", label: "English · Past tense", reference: "Last weekend we visited a small town and watched the sunset by the river."),
        Self(id: "hello", label: "English + Spanish · Greeting", reference: "My friend said buenos días when we arrived at the station."),
        Self(id: "address", label: "English + Spanish · Directions", reference: "She told me sigue derecho and then pointed to the library."),
        Self(id: "lunch", label: "Spanish + English · Lunch", reference: "Después de clase dijimos let's grab lunch y fuimos a la cafetería."),
    ]
}

private enum ReadAloudError: LocalizedError {
    case missingInput, tooShort
    var errorDescription: String? {
        switch self {
        case .missingInput: return "No compatible microphone input. Disconnect external audio and try again."
        case .tooShort: return "Read the whole phrase before you stop recording."
        }
    }
}

/// Only the audio tap uses this from a non-main thread. It never writes audio to a file.
private final class MicWindow: @unchecked Sendable {
    static let limit: Double = 15
    let rate: Double
    private let maxFrames: Int
    private let lock = NSLock()
    private var accepting = true
    private var frames: [Float] = []

    init(rate: Double) {
        self.rate = rate
        maxFrames = Int(rate * Self.limit)
        frames.reserveCapacity(maxFrames)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.format.sampleRate == rate, !buffer.format.isInterleaved,
              let channel = buffer.floatChannelData?[0] else { return }
        lock.lock()
        defer { lock.unlock() }
        guard accepting else { return }
        let count = min(maxFrames - frames.count, Int(buffer.frameLength))
        if count > 0 { frames.append(contentsOf: UnsafeBufferPointer(start: channel, count: count)) }
    }

    func finish(discard: Bool) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        accepting = false
        let result = discard ? [] : frames
        frames.removeAll(keepingCapacity: false)
        return result
    }
}

private struct ReadResult: Sendable {
    let transcript: String
    let loadSeconds: Double
    let transcriptionSeconds: Double

    static func run(_ input: [Float], rate: Double, variant: Variant) async throws -> Self {
        try Task.checkCancellation()
        guard Bench.installed(variant) else { throw BenchError.invalidDownload }
        let audio = try AudioConverter().resample(input, from: rate)
        try Task.checkCancellation()
        let loadStart = ProcessInfo.processInfo.systemUptime
        let models = try AsrModels.loadLocal(from: variant.folder, version: variant.version)
        let manager = AsrManager(models: models)
        do {
            try Task.checkCancellation()
            let start = ProcessInfo.processInfo.systemUptime
            var state = try TdtDecoderState(decoderLayers: variant.version.decoderLayers)
            let result = try await manager.transcribe(audio, decoderState: &state)
            let finished = ProcessInfo.processInfo.systemUptime
            try Task.checkCancellation()
            await manager.cleanup()
            return Self(transcript: result.text, loadSeconds: start - loadStart, transcriptionSeconds: finished - start)
        } catch {
            await manager.cleanup()
            throw error
        }
    }
}

@MainActor
private struct ReadAloudView: View {
    let variant: Variant
    @Environment(\.scenePhase) private var scenePhase
    @State private var prompt = ReadPrompt.all[0]
    @State private var engine: AVAudioEngine?
    @State private var capture: MicWindow?
    @State private var deadline: Task<Void, Never>?
    @State private var worker: Task<ReadResult, Error>?
    @State private var generation = UUID()
    @State private var requestingPermission = false
    @State private var result: ReadResult?
    @State private var gemini = ""
    @State private var status = "Choose a phrase, then tap Record."
    private var busy: Bool { requestingPermission || capture != nil || worker != nil }

    var body: some View {
        Form {
            Section("Read this exact phrase") {
                Picker("Phrase", selection: $prompt) {
                    ForEach(ReadPrompt.all) { Text($0.label).tag($0) }
                }.disabled(busy)
                Text(prompt.reference).font(.headline).textSelection(.enabled)
                if capture != nil {
                    Button("Stop and transcribe", systemImage: "stop.circle") { stopAndTranscribe() }
                } else if !busy {
                    Button("Record", systemImage: "mic") { requestRecording() }
                }
                if busy {
                    Button("Cancel", role: .cancel) {
                        cancel()
                        status = "Canceled. No audio was saved."
                    }
                }
                Text(status).foregroundStyle(.secondary)
            }
            Section("Parakeet \(variant.rawValue)") {
                if let result {
                    Text(result.transcript.isEmpty ? "No speech recognized." : result.transcript).textSelection(.enabled)
                    Text(score(result.transcript))
                    Text(String(format: "Model load %.2f s · Transcription %.2f s", result.loadSeconds, result.transcriptionSeconds))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("This is processed on the iPhone. Recording is limited to 15 seconds and is never saved or sent.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                TextField("Paste Gemini's transcript", text: $gemini, axis: .vertical)
                    .lineLimit(2...5)
                if !gemini.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(score(gemini))
                }
            } header: {
                Text("Gemini comparison (optional)")
            } footer: {
                Text("Read the same displayed phrase in Mural and paste the learner’s transcript here. They are separate readings, not the same recording. This benchmark does not call Gemini.")
            }
        }
        .navigationTitle("Compare your voice")
        .onChange(of: prompt) {
            result = nil
            gemini = ""
            status = "Read the new phrase when you’re ready."
        }
        .onChange(of: gemini) {
            if gemini.count > 500 { gemini = String(gemini.prefix(500)) }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background, busy {
                cancel()
                status = "Canceled when the app went to the background."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if capture != nil,
               (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                cancel()
                status = "The microphone was interrupted. Record again."
            }
        }
        .onDisappear { cancel() }
    }

    private func score(_ text: String) -> String {
        let reference = Bench.words(prompt.reference)
        let edits = Bench.distance(reference, Bench.words(text))
        return String(format: "%.1f%% WER (%d edits / %d words)", Double(edits) * 100 / Double(max(1, reference.count)), edits, reference.count)
    }

    private func requestRecording() {
        guard !busy, Bench.installed(variant) else { return }
        let id = UUID()
        generation = id
        requestingPermission = true
        result = nil
        status = "Waiting for microphone permission…"
        Task { @MainActor in
            let granted = await AVAudioApplication.requestRecordPermission()
            guard generation == id, scenePhase != .background else { return }
            requestingPermission = false
            guard granted else {
                status = "Microphone permission is off. You can enable it in iPhone Settings."
                return
            }
            do { try startRecording(id: id) }
            catch { status = "Couldn’t record: \(error.localizedDescription)" }
        }
    }

    private func startRecording(id: UUID) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let newEngine = AVAudioEngine()
        let input = newEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate.isFinite, (8_000...96_000).contains(format.sampleRate),
              format.channelCount > 0, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw ReadAloudError.missingInput
        }
        let window = MicWindow(rate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in window.append(buffer) }
        do {
            newEngine.prepare()
            try newEngine.start()
        } catch {
            input.removeTap(onBus: 0)
            _ = window.finish(discard: true)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        engine = newEngine
        capture = window
        status = "Recording locally. Read the phrase, then stop."
        deadline = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard generation == id else { return }
            stopAndTranscribe()
        }
    }

    private func stopAndTranscribe() {
        guard let window = capture else { return }
        let samples = releaseMicrophone(discard: false)
        guard samples.count >= Int(window.rate / 2) else {
            status = ReadAloudError.tooShort.localizedDescription
            return
        }
        let choice = variant
        let rate = window.rate
        let id = generation
        status = "Loading the model and transcribing on this iPhone…"
        let task = Task.detached(priority: .userInitiated) {
            try await ReadResult.run(samples, rate: rate, variant: choice)
        }
        worker = task
        Task { @MainActor in
            let outcome = await task.result
            worker = nil
            guard generation == id else { return }
            switch outcome {
            case .success(let report):
                result = report
                status = "Done. The audio was not saved."
            case .failure(let error):
                status = "Couldn’t transcribe: \(error.localizedDescription)"
            }
        }
    }

    private func releaseMicrophone(discard: Bool) -> [Float] {
        deadline?.cancel()
        deadline = nil
        let samples = capture?.finish(discard: discard) ?? []
        capture = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        return samples
    }

    private func cancel() {
        generation = UUID()
        requestingPermission = false
        _ = releaseMicrophone(discard: true)
        // Wait for the existing inference to unwind before permitting a second large model load.
        worker?.cancel()
    }
}
