import AVFoundation
import Foundation
import MuralCore
import Observation

/// Settings-only playback. It never uses the conversation transport or microphone.
@MainActor @Observable
final class GeminiVoicePreview {
    private(set) var loading = false
    private(set) var playing = false
    private(set) var message: String?

    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var urlSession: URLSession?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var playbackEnd: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var audioBeforeSample: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    @ObservationIgnored private let cache = GeminiVoiceSampleCache(directory:
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MuralGeminiVoiceSamples", isDirectory: true))

    private enum PlaybackFailure: Error { case unavailable }

    func play(voice: GeminiLiveVoice, model: String, key: String, permitted: @escaping () -> Bool) {
        guard !loading, !playing, permitted() else { return }
        stop()
        if let cached = cache.sample(for: voice, model: model) {
            do {
                try playWave(cached, generation: generation)
            } catch {
                message = "The saved sample could not play. Check your audio output and media volume."
            }
            return
        }
        guard var components = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent") else { return }
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        guard let url = components.url else { return }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.urlCache = nil
        let urlSession = URLSession(configuration: configuration)
        let socket = urlSession.webSocketTask(with: url)
        socket.maximumMessageSize = GeminiLiveVoicePreview.maximumFrameBytes
        self.urlSession = urlSession
        self.socket = socket
        let id = generation
        loading = true
        socket.resume()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self, generation == id else { return }
            stop()
            message = "The voice sample timed out. Try again."
        }
        request = Task { [weak self] in
            do {
                let wave = try await Self.readPreview(socket: socket, model: model, voice: voice, permitted: permitted)
                guard let self, generation == id, !Task.isCancelled else { return }
                guard permitted() else { stop(); return }
                finishDownload()
                cache.store(wave, for: voice, model: model)
                try playWave(wave, generation: id)
            } catch is CancellationError {
                guard let self, generation == id else { return }
                stop()
            } catch {
                guard let self, generation == id, !Task.isCancelled else { return }
                stop()
                if error is PlaybackFailure {
                    message = "The sample arrived, but iOS could not play it. Check your audio output and media volume."
                } else if error is GeminiLiveVoicePreview.Failure {
                    message = "Gemini did not return a playable voice sample. Try again."
                } else {
                    message = "Mural couldn’t request a voice sample. Check your connection and Google AI Studio key, then try again."
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        request?.cancel()
        finishDownload()
        playbackEnd?.cancel()
        playbackEnd = nil
        player?.stop()
        player = nil
        restoreAudioSession()
        playing = false
        message = nil
    }

    private func playWave(_ wave: Data, generation id: UUID) throws {
        let player = try startPlayback(wave)
        self.player = player
        playing = true
        playbackEnd = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(player.duration + 0.25)) } catch { return }
            guard let self, generation == id else { return }
            stop()
        }
    }

    private func startPlayback(_ wave: Data) throws -> AVAudioPlayer {
        let audio = AVAudioSession.sharedInstance()
        audioBeforeSample = (audio.category, audio.mode, audio.categoryOptions)
        do {
            // Match normal media playback: the Ring/Silent switch should not mute an explicit sample.
            try audio.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try audio.setActive(true)
            let player = try AVAudioPlayer(data: wave)
            guard player.prepareToPlay(), player.play() else { throw PlaybackFailure.unavailable }
            return player
        } catch {
            restoreAudioSession()
            throw PlaybackFailure.unavailable
        }
    }

    private func restoreAudioSession() {
        guard let (category, mode, options) = audioBeforeSample else { return }
        audioBeforeSample = nil
        let audio = AVAudioSession.sharedInstance()
        // A newly starting call owns the session as soon as its category changes.
        guard audio.category == .playback, audio.mode == .default,
              audio.categoryOptions.contains(.mixWithOthers) else { return }
        try? audio.setActive(false, options: [.notifyOthersOnDeactivation])
        try? audio.setCategory(category, mode: mode, options: options)
    }

    private func finishDownload() {
        request = nil
        deadline?.cancel()
        deadline = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        loading = false
    }

    private static func readPreview(socket: URLSessionWebSocketTask, model: String, voice: GeminiLiveVoice,
                                    permitted: () -> Bool) async throws -> Data {
        guard permitted() else { throw CancellationError() }
        try await socket.send(.string(String(decoding: try GeminiLiveVoicePreview.setup(model: model, voice: voice), as: UTF8.self)))
        var sentSample = false
        var pcm = Data()
        while !Task.isCancelled {
            let data: Data
            switch try await socket.receive() {
            case .string(let text): data = Data(text.utf8)
            case .data(let bytes): data = bytes
            @unknown default: throw GeminiLiveVoicePreview.Failure.invalidReply
            }
            let frame = try GeminiLiveVoicePreview.decode(data)
            if frame.setupComplete && !sentSample {
                guard permitted() else { throw CancellationError() }
                sentSample = true
                try await socket.send(.string(String(decoding: try GeminiLiveVoicePreview.sampleRequest(), as: UTF8.self)))
            }
            guard sentSample else {
                if frame.goAway { throw GeminiLiveVoicePreview.Failure.unavailable }
                continue
            }
            guard frame.audio.count <= GeminiLiveVoicePreview.maximumPCMBytes - pcm.count else {
                throw GeminiLiveVoicePreview.Failure.invalidReply
            }
            pcm.append(frame.audio)
            if frame.turnComplete { return try GeminiLiveVoicePreview.waveFile(pcm: pcm) }
            if frame.goAway { throw GeminiLiveVoicePreview.Failure.unavailable }
        }
        throw CancellationError()
    }
}
