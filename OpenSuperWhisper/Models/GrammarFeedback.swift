import Foundation
import GRDB

enum GrammarRuleType: String, Codable {
    case tense
    case article
    case preposition
    case agreement
    case wordChoice = "word_choice"
}

struct GrammarMistakeItem: Codable {
    var originalSegment: String
    var replacement: String
    var ruleType: GrammarRuleType
    var explanation: String
    var naturalAlternative: String

    enum CodingKeys: String, CodingKey {
        case originalSegment = "original_segment"
        case replacement
        case ruleType = "rule_type"
        case explanation
        case naturalAlternative = "natural_alternative"
    }
}

struct GrammarAnalysisResult: Codable {
    var correctedText: String
    var positiveReinforcement: String
    var mistakes: [GrammarMistakeItem]

    enum CodingKeys: String, CodingKey {
        case correctedText = "corrected_text"
        case positiveReinforcement = "positive_reinforcement"
        case mistakes
    }
}

struct GrammarFeedbackRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "grammar_feedback"

    var id: UUID
    var recordingID: UUID
    var timestamp: Date
    var originalText: String
    var correctedText: String
    var positiveReinforcement: String?
    var mistakesJSON: String

    enum CodingKeys: String, CodingKey {
        case id
        case recordingID = "recording_id"
        case timestamp
        case originalText = "original_text"
        case correctedText = "corrected_text"
        case positiveReinforcement = "positive_reinforcement"
        case mistakesJSON = "mistakes_json"
    }

    init(id: UUID = UUID(), recordingID: UUID, timestamp: Date = Date(), originalText: String, analysis: GrammarAnalysisResult) throws {
        self.id = id
        self.recordingID = recordingID
        self.timestamp = timestamp
        self.originalText = originalText
        correctedText = analysis.correctedText
        positiveReinforcement = analysis.positiveReinforcement
        let encoded = try JSONEncoder().encode(analysis.mistakes)
        mistakesJSON = String(decoding: encoded, as: UTF8.self)
    }
}

struct GrammarRuleCount: Decodable, FetchableRecord {
    var ruleType: String
    var count: Int

    enum CodingKeys: String, CodingKey {
        case ruleType = "rule_type"
        case count
    }
}
