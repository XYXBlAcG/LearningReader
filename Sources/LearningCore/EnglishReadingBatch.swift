import Foundation

public struct EnglishReadingBatch: Encodable, Sendable {
    public struct Response: Encodable, Sendable {
        public let item: EnglishPaper.Item
        public let instructions: String?
        public let answer: String
        public let wordCount: Int
    }

    public struct Result: Codable, Sendable {
        public let questionID: String
        public let grade: EnglishGrade

        public init(questionID: String, grade: EnglishGrade) {
            self.questionID = questionID
            self.grade = grade
        }
    }

    public let materialID: String
    public let passage: String
    public let responses: [Response]

    public var answers: [String: String] {
        Dictionary(uniqueKeysWithValues: responses.map { ($0.item.id, $0.answer) })
    }

    public func validate(_ results: [Result]) throws -> [Result] {
        guard results.map(\.questionID).sorted() == responses.map(\.item.id).sorted() else {
            throw ReaderError.course("批改结果必须包含本批每道题且只出现一次。")
        }
        let returned = Dictionary(uniqueKeysWithValues: results.map { ($0.questionID, $0.grade) })
        return try responses.map { response in
            let id = response.item.id
            guard let grade = returned[id] else { throw ReaderError.invalidIndex }
            do { return .init(questionID: id, grade: try grade.validated(item: response.item, response: response.answer)) }
            catch { throw ReaderError.course("题目 \(id)：\(error.localizedDescription)") }
        }
    }
}

public extension EnglishAttempt {
    func readingBatch(materialID: String, includeGraded: Bool = false, questionIDs: Set<String>? = nil) -> EnglishReadingBatch? {
        guard let material = paper.materials?.first(where: { $0.id == materialID }),
              let passage = material.markdown else { return nil }
        let group = paper.questions.filter { $0.item.kind == .readingResponse && $0.section.materialID == materialID }
        guard !group.contains(where: editable) else { return nil }
        let content = group.compactMap { question -> EnglishReadingBatch.Response? in
            guard questionIDs?.contains(question.id) != false,
                  includeGraded || grades[question.id]?.last == nil,
                  let answer = responses[question.id], !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .init(item: question.item, instructions: question.section.instructions, answer: answer,
                         wordCount: EnglishWordCount.count(answer))
        }
        guard !content.isEmpty else { return nil }
        return EnglishReadingBatch(materialID: materialID, passage: passage, responses: content)
    }
}
