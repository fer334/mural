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
    func testPracticeUsesSpokenLearnerEvidenceAndRoundTrips() throws {
        let (first, correction) = session()
        let (second, other) = session(replacement: "I played basketball.")
        var archive = Archive()
        archive.sessions = [first, second]
        let saved = Date(timeIntervalSinceReferenceDate: 10)
        try archive.savePracticePhrase(correction, from: first.id, now: saved)
        try archive.savePracticePhrase(other, from: second.id, now: saved)
        let targets = SavedPhraseConversation.targets(from: try XCTUnwrap(archive.savedPracticePhrases), languageID: "en")
        XCTAssertEqual(targets.count, 2)
        XCTAssertTrue(SavedPhraseConversation.targets(from: targets, languageID: "es").isEmpty)

        var practice = SessionRecord(languageID: "en")
        practice.append(Fragment(speaker: .assistant, text: "I played basketball.", startMS: 10, endMS: 30))
        practice.append(Fragment(speaker: .user, text: "I played basketball.", startMS: 40, endMS: 60, typed: true))
        practice.append(Fragment(speaker: .assistant, text: "What happened next?", startMS: 70, endMS: 100))
        practice.append(Fragment(speaker: .user, text: "Then I WENT", startMS: 110, endMS: 130))
        practice.append(Fragment(speaker: .user, text: " home!", startMS: 131, endMS: 150))
        let now = saved.addingTimeInterval(60)
        XCTAssertEqual(archive.recordPractice(targets, in: practice, now: now), 0)
        practice.endedAt = now
        XCTAssertEqual(archive.recordPractice(targets, in: practice, now: now), 1)
        XCTAssertEqual(archive.savedPracticePhrases?.first?.lastPracticedAt, now)
        XCTAssertNil(archive.savedPracticePhrases?.last?.lastPracticedAt)
        let restored = try Archive.decode(archive.encoded())
        XCTAssertEqual(restored.savedPracticePhrases, archive.savedPracticePhrases)
        XCTAssertEqual(SavedPhraseConversation.targets(from: try XCTUnwrap(restored.savedPracticePhrases), languageID: "en").first?.phrase, other.replacement)
    }

    func testPhraseMatchingChecksWholeTokens() {
        XCTAssertTrue(SavedPhraseConversation.matches("I don't agree", in: "Actually, I don’t agree."))
        XCTAssertFalse(SavedPhraseConversation.matches("I went home", in: "I went homeless."))
        XCTAssertFalse(SavedPhraseConversation.matches("I went home", in: "I went back home."))
    }
}
