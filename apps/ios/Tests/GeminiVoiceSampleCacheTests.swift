import Foundation
import XCTest
@testable import MuralCore

final class GeminiVoiceSampleCacheTests: XCTestCase {
    private let model = "gemini-3.8-live"

    func testReopenedCacheReusesSampleOnlyForMatchingVoiceAndModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let wav = try GeminiLiveVoicePreview.waveFile(pcm: Data(repeating: 7, count: GeminiLiveVoicePreview.minimumPCMBytes))
        let cache = GeminiVoiceSampleCache(directory: directory)
        XCTAssertNil(cache.sample(for: .kore, model: model))
        cache.store(wav, for: .kore, model: model)
        let reopened = GeminiVoiceSampleCache(directory: directory)
        XCTAssertEqual(reopened.sample(for: .kore, model: model), wav)
        XCTAssertNil(reopened.sample(for: .aoede, model: model))
        XCTAssertNil(reopened.sample(for: .kore, model: "gemini-other"))
    }

    func testInvalidCacheDoesNotPlayOrReplaceValidSample() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let wav = try GeminiLiveVoicePreview.waveFile(pcm: Data(repeating: 17, count: GeminiLiveVoicePreview.minimumPCMBytes))
        let cache = GeminiVoiceSampleCache(directory: directory)
        cache.store(wav, for: .kore, model: model)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let invalid = Data(repeating: 99, count: wav.count)
        cache.store(invalid, for: .kore, model: model)
        XCTAssertEqual(cache.sample(for: .kore, model: model), wav)
        try invalid.write(to: file)
        XCTAssertNil(cache.sample(for: .kore, model: model))
        cache.store(wav, for: .kore, model: model)
        XCTAssertEqual(cache.sample(for: .kore, model: model), wav)
    }
}
