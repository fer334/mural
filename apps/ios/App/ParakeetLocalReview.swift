import CryptoKit
import FluidAudio
import Foundation
import MuralCore
import Observation
import SwiftUI

/// An optional diagnostic transcript, isolated from the conversation and learning archive.
@MainActor @Observable
final class ParakeetLocalReview {
    private(set) var modelInstalled = UltraModel.installed
    private(set) var downloading = false
    private(set) var armed = false
    private(set) var capturing = false
    private(set) var ready = false
    private(set) var processing = false
    private(set) var result: String?
    private(set) var originalExcerpt: String?
    private(set) var note: String?
    @ObservationIgnored private var window = LocalReviewAudio()
    @ObservationIgnored private var expires: Task<Void, Never>?
    @ObservationIgnored private var inference: Task<String, Error>?
    @ObservationIgnored private var generation = UUID()

    func refreshModel() { if !downloading { modelInstalled = UltraModel.installed } }

    func downloadModel() {
        guard !downloading, !processing, !capturing else { return }
        downloading = true
        note = "Downloading Parakeet Ultra. Keep Mural open on Wi-Fi."
        Task {
            do {
                try await Task.detached(priority: .utility) { try await UltraModel.download() }.value
                note = "Model ready. You can enable local review for your next call."
            } catch {
                note = "Model download could not be verified. Try again on Wi-Fi, or delete partial model files."
            }
            downloading = false
            refreshModel()
        }
    }

    func removeModel() {
        guard !downloading, !processing, !capturing else { return }
        discard()
        do {
            try UltraModel.remove()
            note = "Local model files removed."
        } catch { note = "Could not delete all model files. Try again." }
        refreshModel()
    }

    func arm() {
        guard modelInstalled, !downloading, !capturing, !processing else { return }
        discard()
        armed = true
        note = "Armed for one Gemini call. Finish it, then return here."
    }

    /// Consumes the one-call opt-in; a regular call does not change capture behavior.
    func begin(eligible: Bool) -> Bool {
        let wanted = armed
        discard()
        guard wanted, eligible, !processing, !downloading, UltraModel.installed else { return false }
        capturing = true
        return true
    }

    func append(_ bytes: Data) {
        guard capturing else { return }
        window.append(bytes)
    }

    func finish(original: String) {
        guard capturing else { return }
        capturing = false
        guard window.pcm.count >= LocalReviewAudio.minimumBytes else {
            discard()
            note = "Not enough microphone audio to review. The original transcript is unchanged."
            return
        }
        originalExcerpt = String(original.prefix(1_400))
        ready = true
        note = window.reachedLimit ? "The first 60 seconds of microphone input are ready to review." : "Microphone audio is ready to review. It expires in three minutes."
        expires = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(180)) } catch { return }
            guard let self, ready else { return }
            discard()
            note = "The audio expired. The original transcript is unchanged."
        }
    }

    func run() {
        guard ready, !processing else { return }
        let bytes = window.pcm
        let id = generation
        expires?.cancel(); expires = nil
        window = LocalReviewAudio()
        ready = false
        processing = true
        note = "Loading Ultra and transcribing on this iPhone…"
        let task = Task.detached(priority: .utility) { try await UltraModel.transcript(bytes) }
        inference = task
        Task {
            let output = await task.result
            inference = nil
            processing = false
            guard generation == id else { return }
            switch output {
            case .success(let transcript):
                result = transcript
                note = "Local preview only. Mural did not change your saved transcript."
            case .failure:
                note = "Local review could not finish. Your original Gemini transcript is unchanged."
            }
        }
    }

    func discard() {
        generation = UUID()
        expires?.cancel(); expires = nil
        inference?.cancel()
        window = LocalReviewAudio()
        armed = false; capturing = false; ready = false
        result = nil; originalExcerpt = nil; note = nil
    }
}

private enum UltraModel {
    static let revision = "95eaa59a39d4394f047a4dc5cce480388a60d1b6"
    static let repo: Repo = .parakeetUltra
    static var root: URL { URL.cachesDirectory.appending(path: "MuralParakeet").appending(path: revision) }
    static var folder: URL { root.appending(path: repo.folderName) }
    static var marker: URL { root.appending(path: ".installed") }
    static var installed: Bool {
        FileManager.default.fileExists(atPath: marker.path) && AsrModels.modelsExist(at: folder, version: .ultra)
    }

    enum Failure: Error { case invalidDownload, noAudio }

    static func download() async throws {
        if installed { return }
        ModelRegistry.baseURL = "https://huggingface.co"
        ModelRegistry.revisionOverrides = [repo.remotePath: revision]
        try await ModelHub.download(repo, to: root)
        let url = try ModelRegistry.resolveModel(repo.remotePath, "parakeet_vocab.json", revision: revision)
        let (data, response) = try await URLSession.shared.data(from: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              digest == "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735" else { throw Failure.invalidDownload }
        try data.write(to: folder.appending(path: "parakeet_vocab.json"), options: .atomic)
        guard AsrModels.modelsExist(at: folder, version: .ultra) else { throw Failure.invalidDownload }
        try Data().write(to: marker, options: .atomic)
    }

    static func remove() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    static func transcript(_ bytes: Data) async throws -> String {
        try Task.checkCancellation()
        guard installed else { throw Failure.invalidDownload }
        let samples = LocalReviewAudio.floats(bytes)
        guard !samples.isEmpty else { throw Failure.noAudio }
        let models = try AsrModels.loadLocal(from: folder, version: .ultra)
        let manager = AsrManager(models: models)
        do {
            try Task.checkCancellation()
            var decoder = try TdtDecoderState(decoderLayers: AsrModelVersion.ultra.decoderLayers)
            let text = try await manager.transcribe(samples, decoderState: &decoder).text
                .trimmingCharacters(in: .whitespacesAndNewlines)
            await manager.cleanup()
            return String(text.prefix(8_000))
        } catch {
            await manager.cleanup()
            throw error
        }
    }
}

struct ParakeetLocalReviewView: View {
    let coordinator: ConversationCoordinator
    @State private var download = false
    @State private var consent = false
    @State private var removing = false
    private var review: ParakeetLocalReview { coordinator.localReview }

    var body: some View {
        Form {
            Section {
                if review.modelInstalled { Label("Ultra downloaded", systemImage: "checkmark.circle") }
                else { Button("Download Ultra (~630 MB)") { download = true }.disabled(review.downloading || coordinator.isRunning) }
                Button("Delete local model files", role: .destructive) { removing = true }
                    .disabled(review.downloading || review.processing || coordinator.isRunning)
            } header: { Text("Parakeet Ultra") } footer: {
                Text("Mural and Parakeet Bench have separate storage. The model is downloaded on request and transcribes offline.")
            }
            Section {
                if review.armed { Label("Armed for your next call", systemImage: "checkmark") }
                if review.capturing { Label("Keeping microphone input in memory", systemImage: "waveform") }
                if !review.armed && !review.capturing {
                    Button("Enable for next Gemini call") { consent = true }
                        .disabled(!coordinator.canArmLocalReview || !review.modelInstalled || review.processing || review.downloading)
                }
                if review.ready { Button("Transcribe locally") { review.run() }.disabled(coordinator.isRunning) }
                if review.processing || review.downloading { ProgressView() }
                if review.armed || review.ready || review.processing || review.capturing || review.result != nil {
                    Button("Discard local review") { coordinator.discardLocalReview() }
                }
                if let note = review.note { Text(note).font(.footnote) }
            } header: { Text("After the call") } footer: {
                Text("Start a normal Gemini call after enabling the option. When it ends, come back here within three minutes. Locking your iPhone or leaving Mural clears the local audio.")
            }
            if let result = review.result {
                Section("Parakeet preview") {
                    Text(result.isEmpty ? "No speech recognized." : result).textSelection(.enabled)
                }
                if let original = review.originalExcerpt, !original.isEmpty {
                    Section {
                        Text(original).textSelection(.enabled)
                    } header: { Text("Gemini transcript excerpt") } footer: {
                        Text("The excerpts may cover different portions of the conversation. The saved transcript and learning reports are unchanged.")
                    }
                }
            }
        }
        .navigationTitle("Local transcript review")
        .onAppear { review.refreshModel() }
        .confirmationDialog("Download Parakeet Ultra?", isPresented: $download, titleVisibility: .visible) {
            Button("Download model") { review.downloadModel() }
        } message: { Text("This downloads about 630 MB of model files from Hugging Face. It does not send audio.") }
        .confirmationDialog("Keep audio for one local review?", isPresented: $consent, titleVisibility: .visible) {
            Button("Enable for one call") { if coordinator.canArmLocalReview { review.arm() } }
        } message: {
            Text("Mural keeps up to 60 seconds of your microphone input in memory for this call only, in addition to sending it to Gemini as usual. Parakeet processes the copy on this device. It never goes to disk or another service. You can discard it at any time.")
        }
        .confirmationDialog("Delete the local Ultra model?", isPresented: $removing, titleVisibility: .visible) {
            Button("Delete model", role: .destructive) { review.removeModel() }
        }
    }
}
