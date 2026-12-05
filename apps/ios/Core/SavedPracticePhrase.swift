import Foundation

/// Explicitly saved by the learner, never counted as evidence of recall.
public struct SavedPracticePhrase: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let languageID: String
    public let original: String
    public let phrase: String
    public let explanation: String
    public let savedAt: Date

    init(correction: PracticeReview.Correction, languageID: String, savedAt: Date) {
        id = UUID()
        self.languageID = languageID
        original = correction.quote
        phrase = correction.replacement
        explanation = correction.explanation
        self.savedAt = savedAt
    }

    var key: String { Self.key(phrase: phrase, languageID: languageID) }
    static func key(phrase: String, languageID: String) -> String {
        let normalized = phrase.precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        return languageID + "|" + normalized
    }

    var isBounded: Bool {
        LanguageRegistry.module(for: languageID) != nil
            && !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && original.count <= 300
            && !phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && phrase.count <= 300
            && !explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && explanation.count <= 500
            && savedAt >= .distantPast && savedAt <= .distantFuture
    }

    public enum SaveError: LocalizedError {
        case unavailable, libraryFull
        public var errorDescription: String? {
            switch self {
            case .unavailable: "This correction is no longer available."
            case .libraryFull: "Your saved-phrase library is full. Remove a phrase to save another."
            }
        }
    }
}

public extension Archive {
    static var maximumSavedPracticePhrases: Int { 2_000 }

    func hasSavedPracticePhrase(_ phrase: String, languageID: String) -> Bool {
        let key = SavedPracticePhrase.key(phrase: phrase, languageID: languageID)
        return savedPracticePhrases?.contains(where: { $0.key == key }) == true
    }

    /// Saving again keeps the original card and its identity, even across conversations.
    @discardableResult
    mutating func savePracticePhrase(_ correction: PracticeReview.Correction, from sessionID: UUID,
                                     now: Date = .now) throws -> Bool {
        guard let session = sessions.first(where: { $0.id == sessionID }), session.endedAt != nil,
              session.practiceReview?.corrections.contains(correction) == true else {
            throw SavedPracticePhrase.SaveError.unavailable
        }
        guard !hasSavedPracticePhrase(correction.replacement, languageID: session.languageID) else { return false }
        var cards = savedPracticePhrases ?? []
        guard cards.count < Self.maximumSavedPracticePhrases else { throw SavedPracticePhrase.SaveError.libraryFull }
        let card = SavedPracticePhrase(correction: correction, languageID: session.languageID, savedAt: now)
        guard card.isBounded else { throw SavedPracticePhrase.SaveError.unavailable }
        cards.append(card)
        savedPracticePhrases = cards
        return true
    }
}
