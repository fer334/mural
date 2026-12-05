import Foundation

/// Bounded English speech samples for estimating a useful practice difficulty, not proficiency.
public struct PracticeLevelReviewInput: Equatable, Sendable {
    public struct Sample: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let excerpts: [String]
    }

    public let samples: [Sample]
    private let sourceIDs: [UUID]
    public var hasEnoughEvidence: Bool { samples.count >= 3 }

    public init(sessions: [SessionRecord]) {
        var examples: [[String]] = []
        var ids: [UUID] = []
        var seenSessions = Set<UUID>()
        var seenExcerpts = Set<[String]>()
        let recentGeminiCalls = sessions.filter {
            $0.languageID == "en" && $0.providerID == "gemini-live" && $0.endedAt != nil
        }.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt > $1.startedAt }
            return $0.id.uuidString < $1.id.uuidString
        }.prefix(24)
        for session in recentGeminiCalls {
            guard seenSessions.insert(session.id).inserted else { continue }
            var snippets: [String] = []
            for passage in session.passages where passage.speaker == .user && passage.fragments.allSatisfy({ !$0.typed }) {
                let text = passage.text.split(whereSeparator: \.isWhitespace)
                guard text.count >= 8 else { continue }
                let excerpt = String(text.prefix(40).joined(separator: " ").prefix(360))
                guard excerpt.split(whereSeparator: \.isWhitespace).count >= 8,
                      !snippets.contains(excerpt) else { continue }
                snippets.append(excerpt)
                if snippets.count == 3 { break }
            }
            guard snippets.count >= 2,
                  snippets.reduce(0, { $0 + $1.split(whereSeparator: \.isWhitespace).count }) >= 24,
                  seenExcerpts.insert(snippets.map { $0.lowercased() }.sorted()).inserted else { continue }
            examples.append(snippets); ids.append(session.id)
            if examples.count == 4 { break }
        }
        samples = examples.enumerated().map { Sample(id: $0.offset + 1, excerpts: $0.element) }
        sourceIDs = ids
    }

    public var payload: String {
        get throws {
            // No internal conversation IDs, timestamps, profile, assistant text, or audio.
            String(decoding: try JSONEncoder().encode(samples), as: UTF8.self)
        }
    }
}

public struct PracticeLevelSuggestion: Equatable, Sendable {
    public struct Evidence: Decodable, Equatable, Identifiable, Sendable {
        public let sampleID: Int
        public let quote: String
        public var id: Int { sampleID }
    }

    public let level: PracticeLevel
    public let reason: String
    public let evidence: [Evidence]

    private struct Response: Decodable {
        let level: String
        let reason: String
        let evidence: [Evidence]
    }

    public static func decode(_ data: Data, input: PracticeLevelReviewInput) throws -> Self? {
        guard input.hasEnoughEvidence, data.count <= 12_000 else { throw ReviewError.invalid }
        let result = try JSONDecoder().decode(Response.self, from: data)
        if result.level == "insufficient" { return nil }
        let reason = result.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let level = PracticeLevel(rawValue: result.level), !reason.isEmpty, reason.count <= 360,
              (3...4).contains(result.evidence.count), Set(result.evidence.map(\.sampleID)).count == result.evidence.count
        else { throw ReviewError.invalid }
        var uniqueQuotes = Set<String>()
        for item in result.evidence {
            let quote = item.quote
            guard quote == quote.trimmingCharacters(in: .whitespacesAndNewlines), quote.count <= 180,
                  quote.split(whereSeparator: \.isWhitespace).count >= 4,
                  uniqueQuotes.insert(quote.lowercased()).inserted,
                  let sample = input.samples.first(where: { $0.id == item.sampleID }) else { throw ReviewError.invalid }
            let escaped = NSRegularExpression.escapedPattern(for: quote)
            let pattern = "(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])"
            guard sample.excerpts.contains(where: { $0.range(of: pattern, options: .regularExpression) != nil })
            else { throw ReviewError.invalid }
        }
        return Self(level: level, reason: reason, evidence: result.evidence)
    }

    public enum ReviewError: LocalizedError {
        case invalid, changed
        public var errorDescription: String? {
            switch self {
            case .invalid: "Mural couldn’t verify the level suggestion against your examples."
            case .changed: "Your conversations or settings changed. Review the examples again before requesting a suggestion."
            }
        }
    }
}
