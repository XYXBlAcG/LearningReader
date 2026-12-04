import Foundation
import AICore

public struct VocabularyDetails: Codable, Sendable, Equatable {
    public let paraphrase: String
    public let example: String
    public let forms: [String]
    public let sourceLabel: String?

    public init(paraphrase: String, example: String, forms: [String], sourceLabel: String?) {
        self.paraphrase = paraphrase
        self.example = example
        self.forms = forms
        self.sourceLabel = sourceLabel
    }
}

public struct RecallExercise:Sendable {
    public let title:String
    public let question:String
    public let answer:String
    public let source:StudySource
    public let vocabulary: VocabularyDetails?
    public init(title:String,question:String,answer:String,source:StudySource,vocabulary: VocabularyDetails? = nil){
        self.title=title;self.question=question;self.answer=answer;self.source=source;self.vocabulary=vocabulary
    }
}
