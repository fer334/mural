import Foundation
import XCTest
@testable import MuralCore

final class PracticeLevelReviewTests: XCTestCase {
    private func session(_ topic: String, language: String = "en", provider: String = "gemini-live",
                         ended: Bool = true, typed: Bool = false) -> SessionRecord {
        var record = SessionRecord(languageID: language)
        record.providerID = provider
        if ended { record.endedAt = .now }
        record.append(Fragment(speaker: .user,
                               text: "We talked about \(topic) during the afternoon because my classmates wanted to exchange ideas.",
                               startMS: 10, endMS: 100, typed: typed))
        record.append(Fragment(speaker: .assistant, text: "Assistant marker should never be shared.",
                               startMS: 400, endMS: 2_800))
        record.append(Fragment(speaker: .user,
                               text: "Afterwards I wrote down a few suggestions about \(topic) that I can try next week.",
                               startMS: 3_000, endMS: 3_600, typed: typed))
        return record
    }

    func testEvidenceNeedsDistinctCompletedSpokenEnglishCalls() throws {
        let good = session("shipping")
        let limited = PracticeLevelReviewInput(sessions: [
            good, good, session("shipping"), session("music", typed: true),
            session("sports", language: "es"), session("gardening", ended: false),
            session("drawing", provider: "openai")
        ])
        XCTAssertFalse(limited.hasEnoughEvidence)
        XCTAssertEqual(limited.samples.count, 1)
        let input = PracticeLevelReviewInput(sessions: [good, session("design"), session("photography"),
                                                        session("books"), session("cookery")])
        XCTAssertEqual(input.samples.count, 4)
        XCTAssertTrue(input.hasEnoughEvidence)
        let payload = try input.payload
        XCTAssertFalse(payload.contains(good.id.uuidString))
        XCTAssertFalse(payload.contains("Assistant marker"))
    }

    func testSuggestionIsAnchoredToThreeDifferentSamples() throws {
        let input = PracticeLevelReviewInput(sessions: [session("shipping"), session("design"), session("books")])
        guard input.samples.count == 3 else { XCTFail("Expected three distinct samples"); return }
        let evidence: [[String: Any]] = input.samples.map {
            ["sampleID": $0.id, "quote": $0.excerpts[0]]
        }
        func response(level: String = "B1", evidence: [[String: Any]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["level": level, "reason": "You linked reasons and events clearly.", "evidence": evidence])
        }
        XCTAssertEqual(try PracticeLevelSuggestion.decode(response(evidence: evidence), input: input)?.level, .b1)
        XCTAssertNil(try PracticeLevelSuggestion.decode(response(level: "insufficient", evidence: []), input: input))
        XCTAssertThrowsError(try PracticeLevelSuggestion.decode(response(evidence: Array(evidence.prefix(2))), input: input))
        var invalid = evidence
        invalid[0]["quote"] = "An unspoken and invented quote."
        XCTAssertThrowsError(try PracticeLevelSuggestion.decode(response(evidence: invalid), input: input))
        invalid = evidence
        invalid[0]["sampleID"] = evidence[1]["sampleID"]
        XCTAssertThrowsError(try PracticeLevelSuggestion.decode(response(evidence: invalid), input: input))
    }
}
