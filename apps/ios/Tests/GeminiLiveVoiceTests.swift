import Foundation
import XCTest
@testable import MuralCore

final class GeminiLiveVoiceTests: XCTestCase {
    private let model = "gemini-3.8-live"

    func testPresetAllowlistAndSetupPayload() {
        let voices = GeminiLiveVoice.choices(for: model)
        XCTAssertEqual(voices.first, .kore)
        XCTAssertEqual(Set(voices.map(\.rawValue)), Set(["Kore", "Aoede", "Charon", "Fenrir", "Leda", "Orus", "Puck", "Zephyr"]))
        XCTAssertEqual(GeminiLiveVoice.aoede.speechConfig,
                       ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": "Aoede"]]])
        XCTAssertTrue(GeminiLiveVoice.choices(for: "gpt-live-1").isEmpty)
        XCTAssertTrue(GeminiLiveVoice.choices(for: "gemini-3.5-live-translate-preview").isEmpty)
        XCTAssertTrue(GeminiLiveVoice.choices(for: "gemini-future-live").isEmpty)
    }

    func testVoicePersistsAndInvalidOrUnknownModelUsesSafeDefaults() throws {
        let suite = "MuralTests.GeminiLiveVoice.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(GeminiLiveVoice.selected(for: model, defaults: defaults), .kore)
        XCTAssertTrue(GeminiLiveVoice.puck.save(for: model, defaults: defaults))
        let reopenedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(GeminiLiveVoice.selected(for: model, defaults: reopenedDefaults), .puck)
        XCTAssertFalse(GeminiLiveVoice.puck.save(for: "gpt-live-1", defaults: defaults))
        XCTAssertNil(GeminiLiveVoice.selected(for: "gpt-live-1", defaults: defaults))
        defaults.set("not-a-preset", forKey: "mural.google-ai-studio.live-voice.\(model)")
        XCTAssertEqual(GeminiLiveVoice.selected(for: model, defaults: defaults), .kore)
    }
}
