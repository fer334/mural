import Foundation

/// A text-only review tied to a saved conversation, separate from learning evidence.
public struct PracticeReview: Codable, Equatable, Sendable {
    public struct Observation: Codable, Equatable, Sendable {
        public let passageID: String
        public let quote: String
        public let explanation: String
    }

    public struct Correction: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Equatable, Sendable { case error, naturalness }
        public let passageID: String
        public let quote: String
        public let replacement: String
        public let explanation: String
        public let kind: Kind
    }

    public let strength: Observation?
    public let corrections: [Correction]
    public let practice: String?

    public var isEmpty: Bool { strength == nil && corrections.isEmpty && practice == nil }
    var isBounded: Bool {
        func bounded(_ value: String?, _ limit: Int) -> Bool {
            value.map { !$0.isEmpty && $0.count <= limit } ?? true
        }
        return corrections.count <= 3 && bounded(practice, 400)
            && (strength.map { bounded($0.passageID, 128) && bounded($0.quote, 300) && bounded($0.explanation, 500) } ?? true)
            && corrections.allSatisfy {
                bounded($0.passageID, 128) && bounded($0.quote, 300)
                    && bounded($0.replacement, 300) && bounded($0.explanation, 500)
            }
    }

    private struct Result: Decodable {
        let strength: Observation?
        let corrections: [Correction]
        let practice: String?
    }

    /// Only keep feedback anchored to what the learner actually said in the supplied snapshot.
    public static func decode(_ data: Data, input: PracticeReviewInput) throws -> Self {
        guard data.count <= 32_000 else { throw ReviewError.invalidResponse }
        let result = try JSONDecoder().decode(Result.self, from: data)
        func clean(_ value: String?, maximum: Int) -> String? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count <= maximum else { return nil }
            return text
        }
        func evidence(_ id: String, _ quote: String) -> String? {
            guard let quote = clean(quote, maximum: 300), quote.count >= 6,
                  let text = input.turns.first(where: { $0.id == id })?.text else { return nil }
            // Match whole words without accepting punctuation or wording changes in the quote.
            let escaped = NSRegularExpression.escapedPattern(for: quote)
            return text.range(of: "(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])",
                              options: .regularExpression) == nil ? nil : quote
        }

        var strength: Observation?
        if let item = result.strength, let quote = evidence(item.passageID, item.quote),
           let explanation = clean(item.explanation, maximum: 500) {
            strength = Observation(passageID: item.passageID, quote: quote, explanation: explanation)
        }
        var seen = Set<String>()
        let corrections = result.corrections.prefix(24).compactMap { item -> Correction? in
            guard let quote = evidence(item.passageID, item.quote),
                  let replacement = clean(item.replacement, maximum: 300),
                  let explanation = clean(item.explanation, maximum: 500),
                  replacement != quote, seen.insert(item.passageID + "|" + quote).inserted else { return nil }
            return Correction(passageID: item.passageID, quote: quote, replacement: replacement,
                              explanation: explanation, kind: item.kind)
        }
        let practice = strength == nil && corrections.isEmpty ? nil : clean(result.practice, maximum: 400)
        return Self(strength: strength, corrections: Array(corrections.prefix(3)), practice: practice)
    }

    public enum ReviewError: LocalizedError {
        case invalidResponse, conversationChanged
        public var errorDescription: String? {
            switch self {
            case .invalidResponse: "Mural couldn’t read the practice review. You can try again."
            case .conversationChanged: "This conversation changed while the review was being prepared. You can request a new one."
            }
        }
    }
}

/// The bounded learner-only text actually sent for review; no audio or assistant transcript.
public struct PracticeReviewInput: Codable, Equatable, Sendable {
    public struct Turn: Codable, Equatable, Sendable {
        public let id: String
        public let text: String
    }

    public let turns: [Turn]

    public init(session: SessionRecord) {
        var newestFirst: [Turn] = []
        var remaining = 8_000
        for passage in session.passages.reversed() where passage.speaker == .user {
            let text = passage.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Keep sentences intact where possible; incomplete excerpts should not be treated as errors.
            let excerpt = String(text.prefix(min(700, remaining)))
            guard !excerpt.isEmpty, passage.id.count <= 128 else { continue }
            newestFirst.append(Turn(id: passage.id, text: excerpt))
            remaining -= excerpt.count
            if remaining == 0 || newestFirst.count == 40 { break }
        }
        turns = Array(newestFirst.reversed())
    }

    public var hasEnoughEvidence: Bool {
        turns.contains { $0.text.count >= 12 }
            && turns.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count } >= 5
    }
}


// Selecting a review does not request or generate one.
public enum PracticeReviewEntryPoints {
    public static func canOpen(_ session: SessionRecord) -> Bool {
        session.endedAt != nil && session.providerID == "gemini-live"
            && (session.practiceReview != nil || PracticeReviewInput(session: session).hasEnoughEvidence)
    }

    public static func latestEligible(
        in sessions: [SessionRecord], languageID: String, matching permits: (SessionRecord) -> Bool = { _ in true }
    ) -> SessionRecord? {
        sessions.filter { $0.languageID == languageID && $0.endedAt != nil && $0.providerID == "gemini-live" }
            .sorted {
                let left = $0.endedAt ?? $0.startedAt
                let right = $1.endedAt ?? $1.startedAt
                if left != right { return left > right }
                return $0.id.uuidString < $1.id.uuidString
            }
            .first { permits($0) && canOpen($0) }
    }
}
