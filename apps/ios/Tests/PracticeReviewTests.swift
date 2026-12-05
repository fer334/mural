import Foundation
import XCTest
@testable import MuralCore

final class PracticeReviewTests: XCTestCase {
    private func conversation() -> SessionRecord {
        var session = SessionRecord(languageID: "en")
        session.endedAt = .now
        session.fragments = [
            Fragment(id: "l1", speaker: .user, text: "I go to the market yesterday.", startMS: 100, endMS: 200),
            Fragment(id: "a1", speaker: .assistant, text: "That sounds like a good day.", startMS: 500, endMS: 600)
        ]
        return session
    }

    func testOnlyLearnerTextIsSentAndShortSessionsNeedNoReview() throws {
        let input = PracticeReviewInput(session: conversation())
        XCTAssertTrue(input.hasEnoughEvidence)
        XCTAssertEqual(input.turns.map(\.id), ["l1"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(input), as: UTF8.self).contains("good day"))
        XCTAssertFalse(PracticeReviewInput(session: SessionRecord()).hasEnoughEvidence)
    }

    func testFiltersUnfoundedAndDuplicateCorrections() throws {
        let json = """
        {"strength":{"passageID":"l1","quote":"to the market","explanation":"Detalle concreto."},
         "corrections":[
           {"passageID":"a1","quote":"a good day","replacement":"a great day","explanation":"Sin evidencia.","kind":"naturalness"},
           {"passageID":"l1","quote":"I go to the market yesterday.","replacement":"I went to the market yesterday.","explanation":"Usá el pasado.","kind":"error"},
           {"passageID":"l1","quote":"I go to the market yesterday.","replacement":"I went to the market yesterday.","explanation":"Duplicado.","kind":"error"},
           {"passageID":"l1","quote":"e market","replacement":"the market","explanation":"Cita incompleta.","kind":"error"}],
         "practice":"Contá qué hiciste ayer."}
        """
        let result = try PracticeReview.decode(Data(json.utf8), input: PracticeReviewInput(session: conversation()))
        XCTAssertEqual(result.strength?.quote, "to the market")
        XCTAssertEqual(result.corrections.map(\.replacement), ["I went to the market yesterday."])
        XCTAssertEqual(result.corrections.first?.kind, .error)
        XCTAssertEqual(result.practice, "Contá qué hiciste ayer.")
    }

    func testEmptyReportDoesNotKeepUngroundedPracticeOrRequireArchiveMigration() throws {
        var archive = Archive()
        archive.sessions = [conversation()]
        // Previously saved sessions have no practiceReview key.
        let old = try Archive.decode(archive.encoded())
        XCTAssertNil(old.sessions.first?.practiceReview)
        let json = Data(#"{"corrections":[],"practice":"Practica esto."}"#.utf8)
        let report = try PracticeReview.decode(json, input: PracticeReviewInput(session: conversation()))
        XCTAssertTrue(report.isEmpty)
        archive.sessions[0].practiceReview = report
        archive = try Archive.decode(archive.encoded())
        XCTAssertEqual(archive.sessions.first?.practiceReview, report)
        archive.sessions[0].correctFragment(id: "l1", text: "I went to the market yesterday.")
        XCTAssertNil(archive.sessions.first?.practiceReview)
    }

    func testShortcutSelectsLatestEligibleCompletedConversationInCurrentLanguage() {
        var earlier = conversation()
        earlier.providerID = "gemini-live"
        earlier.endedAt = Date(timeIntervalSince1970: 10)
        var latest = conversation()
        latest.providerID = "gemini-live"
        latest.endedAt = Date(timeIntervalSince1970: 20)
        var tooShort = SessionRecord(languageID: "en")
        tooShort.providerID = "gemini-live"
        tooShort.endedAt = Date(timeIntervalSince1970: 30)
        var ongoing = conversation()
        ongoing.providerID = "gemini-live"
        ongoing.endedAt = nil
        var otherProvider = conversation()
        otherProvider.providerID = "other-provider"
        var otherLanguage = SessionRecord(languageID: "es")
        otherLanguage.providerID = "gemini-live"
        otherLanguage.fragments = [
            Fragment(id: "l2", speaker: .user, text: "Ayer fui al mercado de mi barrio.", startMS: 0, endMS: 100)
        ]
        otherLanguage.endedAt = Date(timeIntervalSince1970: 40)
        let archive = [earlier, tooShort, otherProvider, latest, ongoing, otherLanguage]

        XCTAssertEqual(PracticeReviewEntryPoints.latestEligible(in: archive, languageID: "en")?.id, latest.id)
        XCTAssertEqual(PracticeReviewEntryPoints.latestEligible(in: archive, languageID: "es")?.id, otherLanguage.id)
        XCTAssertFalse(PracticeReviewEntryPoints.canOpen(ongoing))
        XCTAssertFalse(PracticeReviewEntryPoints.canOpen(otherProvider))
        XCTAssertFalse(PracticeReviewEntryPoints.canOpen(tooShort))
        let next = PracticeReviewEntryPoints.latestEligible(in: archive, languageID: "en") { $0.id != latest.id }
        XCTAssertEqual(next?.id, earlier.id)
    }

    func testMalformedResponseIsRejected() {
        XCTAssertThrowsError(try PracticeReview.decode(Data("not JSON".utf8), input: PracticeReviewInput(session: conversation())))
    }
}
