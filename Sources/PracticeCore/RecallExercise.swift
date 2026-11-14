import Foundation
import AICore

public struct RecallExercise:Sendable {
    public let title:String
    public let question:String
    public let answer:String
    public let source:StudySource
    public init(title:String,question:String,answer:String,source:StudySource){self.title=title;self.question=question;self.answer=answer;self.source=source}
}
