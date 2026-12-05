import Foundation
import XCTest
@testable import MuralCore

final class GeminiLiveVoicePreviewTests: XCTestCase {
    func testSetupUsesSameExactModelAndVoiceAsConversationAndSampleContainsOnlyText() throws {
        let model = "gemini-3.8-live"
        let request = try JSONSerialization.jsonObject(with: GeminiLiveVoicePreview.setup(model: model, voice: .puck)) as? [String: Any]
        let setup = try XCTUnwrap(request?["setup"] as? [String: Any])
        let config = try XCTUnwrap(setup["generationConfig"] as? [String: Any])
        XCTAssertEqual(setup["model"] as? String, "models/\(model)")
        XCTAssertEqual(config["responseModalities"] as? [String], ["AUDIO"])
        XCTAssertEqual(config["speechConfig"] as? [String: [String: [String: String]]], GeminiLiveVoice.puck.speechConfig)
        XCTAssertThrowsError(try GeminiLiveVoicePreview.setup(model: "gemini-3.5-live-translate-preview", voice: .puck))
        let sample = try JSONSerialization.jsonObject(with: GeminiLiveVoicePreview.sampleRequest()) as? [String: [String: String]]
        XCTAssertEqual(Set(try XCTUnwrap(sample).keys), ["realtimeInput"])
        XCTAssertEqual(Set(try XCTUnwrap(sample?["realtimeInput"]).keys), ["text"])
    }

    func testDecodesRelevantLiveEventsAndRejectsMalformedAudio() throws {
        XCTAssertTrue(try GeminiLiveVoicePreview.decode(Data(#"{"setupComplete":{}}"#.utf8)).setupComplete)
        XCTAssertTrue(try GeminiLiveVoicePreview.decode(Data(#"{"goAway":{"timeLeft":"1s"}}"#.utf8)).goAway)
        func event(_ type: String, _ data: String) -> Data {
            Data("""
            {"serverContent":{"turnComplete":true,"modelTurn":{"parts":[{"inlineData":{"mimeType":"\(type)","data":"\(data)"}}]}}}
            """.utf8)
        }
        let frame = try GeminiLiveVoicePreview.decode(event("audio/pcm;rate=24000", "AB0="))
        XCTAssertEqual(frame.audio, Data([0, 29]))
        XCTAssertTrue(frame.turnComplete)
        XCTAssertThrowsError(try GeminiLiveVoicePreview.decode(event("audio/pcm;rate=16000", "AB0=")))
        XCTAssertThrowsError(try GeminiLiveVoicePreview.decode(event("audio/pcm;rate=24000", "AA==")))
        XCTAssertThrowsError(try GeminiLiveVoicePreview.decode(Data(repeating: 0, count: GeminiLiveVoicePreview.maximumFrameBytes + 1)))
        XCTAssertThrowsError(try GeminiLiveVoicePreview.decode(Data(#"{"serverContent":{"interrupted":true}}"#.utf8)))
    }

    func testWAVEncodesMono24kPCMAndRejectsSilenceOrExcessLength() throws {
        let pcm = Data(repeating: 1, count: GeminiLiveVoicePreview.minimumPCMBytes)
        let wav = try GeminiLiveVoicePreview.waveFile(pcm: pcm)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(wav[22..<28], Data([1, 0, 192, 93, 0, 0]))
        XCTAssertEqual(wav.suffix(pcm.count), pcm)
        XCTAssertThrowsError(try GeminiLiveVoicePreview.waveFile(pcm: Data(repeating: 0, count: pcm.count)))
        XCTAssertThrowsError(try GeminiLiveVoicePreview.waveFile(pcm: Data(repeating: 1, count: GeminiLiveVoicePreview.maximumPCMBytes + 2)))
    }
}
