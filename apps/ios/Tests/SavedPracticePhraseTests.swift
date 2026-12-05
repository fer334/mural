import Foundation
import XCTest
@testable import MuralCore

final class SavedPracticePhraseTests: XCTestCase {
    private func session(language: String = "en", replacement: String = "I went home.") -> (SessionRecord, PracticeReview.Correction) {
        let correction = PracticeReview.Correction(passageID: "learner", quote: "I go home yesterday.",
                                                    replacement: replacement, explanation: "Use the past tense.", kind: .error)
        var session = SessionRecord(languageID: language)
        session.endedAt = .now
        session.practiceReview = PracticeReview(strength: nil, corrections: [correction], practice: nil)
        return (session, correction)
    }

    func testResavingKeepsCardAndDoesNotChangeLearningEvidence() throws {
        let (first, correction) = session()
        let (second, equivalent) = session(replacement: "I  WENT home.")
        var archive = Archive()
        archive.sessions = [first, second]
        XCTAssertTrue(try archive.savePracticePhrase(correction, from: first.id, now: Date(timeIntervalSinceReferenceDate: 1)))
        let cards = archive.savedPracticePhrases
        XCTAssertFalse(try archive.savePracticePhrase(equivalent, from: second.id))
        XCTAssertEqual(archive.savedPracticePhrases, cards)
        XCTAssertTrue(archive.sessions.allSatisfy { $0.assessments.isEmpty })
    }

    func testLanguagesStaySeparateAndBackupsKeepSavedPhrases() throws {
        let (english, first) = session()
        let (spanish, second) = session(language: "es")
        var archive = Archive()
        archive.sessions = [english, spanish]
        XCTAssertTrue(try archive.savePracticePhrase(first, from: english.id))
        XCTAssertTrue(try archive.savePracticePhrase(second, from: spanish.id))
        XCTAssertEqual(try Archive.decode(archive.encoded()).savedPracticePhrases, archive.savedPracticePhrases)
        XCTAssertNil(try Archive.decode(Archive().encoded()).savedPracticePhrases)
    }

    func testMergeDeduplicatesByLanguageAndPhraseKeepingLocalCard() throws {
        let (first, correction) = session()
        let (second, equivalent) = session(replacement: "i went home.")
        var local = Archive()
        var incoming = Archive()
        local.sessions = [first]; incoming.sessions = [second]
        try local.savePracticePhrase(correction, from: first.id)
        try incoming.savePracticePhrase(equivalent, from: second.id)
        XCTAssertEqual(try local.merging(incoming).savedPracticePhrases, local.savedPracticePhrases)
    }

    func testOnlyExistingReportCorrectionsCanBeSaved() {
        let (first, _) = session()
        let (_, unrelated) = session(replacement: "I played basketball.")
        var archive = Archive()
        archive.sessions = [first]
        XCTAssertThrowsError(try archive.savePracticePhrase(unrelated, from: first.id))
        XCTAssertNil(archive.savedPracticePhrases)
    }
}
