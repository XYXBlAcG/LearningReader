import Foundation
import LearningCore
import PracticeCore

@MainActor
enum EnglishPaperRepair {
    struct Checkpoint: Codable {
        var markdown: String
        var repairs = 0
        var exhausted = false
    }

    struct Correction {
        let draft: String
        let issue: String
    }

    struct Unresolved: LocalizedError {
        let markdown: String
        let issue: String
        var errorDescription: String? { issue + "。已保留草稿，可继续修正。" }
    }

    static func prepare(id: UUID, mode: EnglishPaper.Mode, counts: [String: Int], previous: String?,
                        excluded: Set<String> = [], organization: EnglishPaperOrganization? = nil,
                        store: AssistantResumeStore = .shared,
                        request: (Correction?) async throws -> String) async throws -> EnglishPaper {
        var checkpoint: Checkpoint
        if let saved = try store.response(Checkpoint.self, id: id) {
            checkpoint = saved
            if checkpoint.exhausted {
                checkpoint.repairs = 0
                checkpoint.exhausted = false
            }
        } else if let previous, !previous.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            checkpoint = Checkpoint(markdown: markdown(from: previous, id: id, mode: mode))
        } else {
            let output = try await request(nil)
            try Task.checkCancellation()
            checkpoint = Checkpoint(markdown: markdown(from: output, id: id, mode: mode))
        }
        try store.saveResponse(checkpoint, id: id)
        while true {
            try Task.checkCancellation()
            let issue: String
            do { return try validate(checkpoint.markdown, mode: mode, counts: counts, excluded: excluded, organization: organization) }
            catch { issue = error.localizedDescription }

            guard checkpoint.repairs < 2 else {
                checkpoint.exhausted = true
                try store.saveResponse(checkpoint, id: id)
                throw Unresolved(markdown: checkpoint.markdown, issue: issue)
            }
            let next = try await request(.init(draft: checkpoint.markdown, issue: issue))
            try Task.checkCancellation()
            checkpoint.markdown = markdown(from: next, id: id, mode: mode)
            checkpoint.repairs += 1
            try store.saveResponse(checkpoint, id: id)
        }
    }

    static func markdown(from reply: String, id: UUID, mode: EnglishPaper.Mode) -> String {
        let lines = reply.components(separatedBy: .newlines)
        var body = reply
        if let begin = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "```paper" }),
           let end = lines.indices.dropFirst(begin + 1).first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "```" }) {
            body = lines[(begin + 1)..<end].joined(separator: "\n")
        }
        if var object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] {
            object["id"] = "ai-" + id.uuidString.lowercased()
            object["mode"] = mode.rawValue
            if mode == .practice { object.removeValue(forKey: "parts") }
            if var sections = object["sections"] as? [[String: Any]] {
                for index in sections.indices {
                    guard var items = sections[index]["items"] as? [[String: Any]] else { continue }
                    for item in items.indices {
                        let kind = items[item]["kind"] as? String
                        if (kind == "multiple-choice" || kind == "single-choice"),
                           let key = items[item]["correctChoiceID"] as? String,
                           items[item]["correctChoiceIDs"] == nil,
                           let choices = items[item]["choices"] as? [[String: Any]],
                           choices.filter({ $0["id"] as? String == key }).count == 1 {
                            items[item]["kind"] = "singleChoice"
                        }
                        if items[item]["kind"] as? String != "singleChoice",
                           (items[item]["choices"] as? [Any])?.isEmpty == true {
                            items[item].removeValue(forKey: "choices")
                        }
                    }
                    if !items.contains(where: { ["bankChoice", "bank-choice"].contains($0["kind"] as? String ?? "") }),
                       (sections[index]["choices"] as? [Any])?.isEmpty == true {
                        sections[index].removeValue(forKey: "choices")
                    }
                    sections[index]["items"] = items
                }
                object["sections"] = sections
            }
            if let normalized = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
                body = String(decoding: normalized, as: UTF8.self)
            }
        }
        return "# " + mode.title + "\n\n```paper\n" + body + "\n```\n"
    }

    static func validate(_ markdown: String, mode: EnglishPaper.Mode, counts: [String: Int],
                         excluded: Set<String> = [], organization: EnglishPaperOrganization? = nil) throws -> EnglishPaper {
        let paper = try EnglishPaperGeneration.validated(markdown)
        let actual = Dictionary(grouping: paper.questions, by: { $0.item.kind.rawValue }).mapValues(\.count)
        guard paper.contentMode == mode else { throw ReaderError.course("试卷模式应为 " + mode.rawValue) }
        if actual != counts {
            let differences = Set(actual.keys).union(counts.keys).sorted().filter { actual[$0, default: 0] != counts[$0, default: 0] }
            let detail = differences.map { "\($0) 要求 \(counts[$0, default: 0]) 题，实际 \(actual[$0, default: 0]) 题" }.joined(separator: "；")
            throw ReaderError.course("题量不一致：" + detail)
        }
        if let organization { try validateOrganization(paper, organization) }
        try validateDistractors(paper)
        if let material = (paper.materials ?? []).first(where: { material in
            materialKey(material).map(excluded.contains) == true
        }) {
            throw ReaderError.course("材料 \(material.id) 与已有阅读材料重复，请替换这一题组的文章并核对其答案")
        }
        var seen = excluded
        if let repeated = paper.questions.first(where: { !seen.insert(questionKey($0, in: paper)).inserted }) {
            throw ReaderError.course("题目 \(repeated.id) 与已有题干重复，请更换考查情境")
        }
        return paper
    }

    private static let extremeWords: Set<String> = ["always", "only", "never", "must", "all", "none", "entirely", "completely"]

    private static func validateDistractors(_ paper: EnglishPaper) throws {
        let materialText = (paper.materials ?? []).compactMap { material in
            [material.markdown, material.imageAlt].compactMap { $0 }.joined(separator: " ")
        }.joined(separator: " ").lowercased()
        for question in paper.questions where question.item.kind == .singleChoice {
            let choices = question.item.choices ?? []
            for choice in choices where choice.id != question.item.correctChoiceID {
                let text = (choice.text ?? "").lowercased()
                guard !text.isEmpty else { continue }
                let words = text.split { !$0.isLetter }.map(String.init)
                let extreme = words.filter { extremeWords.contains($0) }
                guard !extreme.isEmpty else { continue }
                let allowed = extreme.allSatisfy { materialText.contains($0) }
                guard !allowed else { continue }
                throw ReaderError.course("题目 \(question.id) 的干扰项 \(choice.label) 使用了极端词「\(extreme.joined(separator: "、"))」，请改成表面合理、只交换一处限定的干扰项")
            }
        }
    }

    private static func validateOrganization(_ paper: EnglishPaper, _ organization: EnglishPaperOrganization) throws {
        guard organization == .sharedReading else { return }
        let materials = paper.materials ?? []
        guard materials.count == 1, let material = materials.first else {
            throw ReaderError.course("共用一套阅读时只能有一篇阅读材料，请把题目合并到同一材料下")
        }
        guard paper.sections.filter({ !$0.items.isEmpty }).allSatisfy({ $0.materialID == material.id }) else {
            throw ReaderError.course("共用一套阅读时所有题目都必须引用同一篇材料")
        }
    }

    nonisolated static func fingerprints(_ papers: [EnglishPaper]) -> Set<String> {
        var result = Set<String>()
        for paper in papers {
            result.formUnion((paper.materials ?? []).compactMap(materialKey))
            result.formUnion(paper.questions.map { questionKey($0, in: paper) })
        }
        return result
    }

    private nonisolated static func questionKey(_ question: EnglishPaper.Question, in paper: EnglishPaper) -> String {
        let material = paper.materials?.first { $0.id == question.section.materialID }.flatMap(materialKey)
        return "question:" + normalized(question.item.prompt) + "|" + (material ?? "")
    }

    private nonisolated static func materialKey(_ material: EnglishPaper.Material) -> String? {
        guard let markdown = material.markdown else { return nil }
        let body = markdown.replacingOccurrences(of: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+.*$"#, with: "", options: .regularExpression)
        let text = normalized(body.replacingOccurrences(of: #"\{\{[^{}]+\}\}"#, with: "", options: .regularExpression))
        return text.isEmpty ? nil : "material:" + text
    }

    private nonisolated static func normalized(_ value: String) -> String {
        String(value.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
