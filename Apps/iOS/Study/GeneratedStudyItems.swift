import Foundation

struct AIStudyItemDraft: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: String
    let title: String
    let question: String
    let answer: String
    var sourceQuote: String?

    init(kind: String, title: String, question: String, answer: String, sourceQuote: String? = nil) {
        self.id = UUID()
        self.kind = kind
        self.title = title
        self.question = question
        self.answer = answer
        self.sourceQuote = sourceQuote
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, question, answer, sourceQuote, source_quote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decode(String.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        question = try container.decode(String.self, forKey: .question)
        answer = try container.decode(String.self, forKey: .answer)
        sourceQuote = try container.decodeIfPresent(String.self, forKey: .sourceQuote)
            ?? container.decodeIfPresent(String.self, forKey: .source_quote)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(question, forKey: .question)
        try container.encode(answer, forKey: .answer)
        try container.encodeIfPresent(sourceQuote, forKey: .sourceQuote)
    }
}

private struct AIStudyItemResponse: Decodable {
    let items: [AIStudyItemDraft]
}

enum AIStudyItemError: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

enum AIStudyItemValidator {
    static func parse(_ raw: String, sourceText: String) throws -> [AIStudyItemDraft] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start <= end else {
            throw AIStudyItemError.invalid("AI 没有返回可识别的 JSON。")
        }
        let json = String(trimmed[start...end])
        guard let data = json.data(using: .utf8) else {
            throw AIStudyItemError.invalid("AI 返回的内容无法读取。")
        }
        let response: AIStudyItemResponse
        do {
            response = try JSONDecoder().decode(AIStudyItemResponse.self, from: data)
        } catch {
            throw AIStudyItemError.invalid("AI 返回的闪卡格式无效，请重新生成。")
        }
        guard !response.items.isEmpty else { throw AIStudyItemError.invalid("AI 没有生成任何内容。") }
        guard response.items.count <= 12 else { throw AIStudyItemError.invalid("一次最多加入 12 项。") }
        let normalizedSource = normalize(sourceText)
        var seen = Set<String>()
        var result: [AIStudyItemDraft] = []
        for item in response.items {
            let kind = item.kind.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ["question", "knowledge"].contains(kind) else {
                throw AIStudyItemError.invalid("存在不支持的复习类型。")
            }
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let question = item.question.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = item.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !question.isEmpty, !answer.isEmpty else {
                throw AIStudyItemError.invalid("存在空白的标题、题目或答案。")
            }
            guard title.count <= 120, question.count <= 4000, answer.count <= 8000 else {
                throw AIStudyItemError.invalid("生成内容过长，请减少生成数量。")
            }
            guard seen.insert(normalize(question)).inserted else {
                throw AIStudyItemError.invalid("AI 生成了重复题目。")
            }
            var quote = item.sourceQuote?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = quote, !value.isEmpty, !normalizedSource.contains(normalize(value)) {
                quote = nil
            }
            result.append(AIStudyItemDraft(kind: kind, title: title, question: question, answer: answer, sourceQuote: quote?.isEmpty == true ? nil : quote))
        }
        return result
    }

    private static func normalize(_ value: String) -> String {
        value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
