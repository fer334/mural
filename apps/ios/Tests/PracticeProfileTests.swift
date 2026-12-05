import Foundation
import XCTest
@testable import MuralCore

final class PracticeProfileTests: XCTestCase {
    func testProfileWithFieldsSharesNothingUntilEnabled() throws {
        let english = try XCTUnwrap(LanguageRegistry.module(for: "en"))
        var profile = PracticeProfile()
        profile.interests = "Bird watching"
        profile.goal = "Tell short stories"
        profile.level = .b1
        let learner = LearningEngine.project([], languageID: "en", hiddenWords: [])
        func prompt(_ profile: PracticeProfile) -> String {
            TeachingPolicy.voice(language: english, learner: learner, theme: nil, interests: "",
                                 meaningLanguage: "English", profile: profile)
        }
        XCTAssertFalse(prompt(profile).contains("Bird watching"))
        XCTAssertFalse(prompt(profile).contains("Self-selected level"))
        profile.sharesWithProvider = true
        XCTAssertTrue(prompt(profile).contains("Bird watching"))
        XCTAssertTrue(prompt(profile).contains("Tell short stories"))
        XCTAssertTrue(prompt(profile).contains("Self-selected level: B1"))
    }

    func testFieldsAreBoundedAndStoredSeparately() throws {
        var english = PracticeProfile()
        english.interests = String(repeating: "a", count: 1_000)
        english.goal = "More speaking\npractice"
        let profiles = ["en": english.bounded(), "es": PracticeProfile()]
        let restored = try JSONDecoder().decode([String: PracticeProfile].self, from: JSONEncoder().encode(profiles))
        XCTAssertEqual(restored["en"]?.interests.count, 160)
        XCTAssertEqual(restored["en"]?.goal, "More speaking practice")
        XCTAssertEqual(restored["es"], PracticeProfile())
    }
}
