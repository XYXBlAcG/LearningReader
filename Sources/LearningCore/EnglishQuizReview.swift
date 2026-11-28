import Foundation

public struct EnglishQuizReview: Codable, Equatable, Sendable, Identifiable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public enum Kind: String, Codable, Sendable { case word, phrase }
        public enum Origin: String, Codable, Sendable { case teacher, passage, practice }
        public let id: String
        public let kind: Kind
        public let term: String
        public let meaning: String
        public let paraphrase: String
        public let example: String
        public let origin: Origin
        public let source: String?
        public let forms: [String]?
        public let cloze: String?
        public let accepted: [String]?
    }

    public struct Quiz: Codable, Equatable, Sendable, Identifiable {
        public struct Target: Codable, Equatable, Sendable {
            public enum Skill: String, Codable, CaseIterable, Sendable {
                case meaning, phrase, form
                public var title: String {
                    switch self { case .meaning: "词义"; case .phrase: "搭配"; case .form: "词形" }
                }
            }
            public let entryID: String
            public let skill: Skill
        }
        public let paper: EnglishPaper
        public let targets: [String: Target]
        public var id: String { paper.id }
    }

    public let schemaVersion: Int
    public let id: String
    public let title: String
    public let source: String?
    public let entries: [Entry]
    public let quizzes: [Quiz]

    public func phraseHints(for paper: EnglishPaper) -> [String: String] {
        guard let quiz = quizzes.first(where: { $0.id == paper.id && $0.paper.revision == paper.revision }) else { return [:] }
        let vocabulary = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.paraphrase) })
        return quiz.targets.reduce(into: [:]) { hints, item in
            if item.value.skill == .phrase { hints[item.key] = vocabulary[item.value.entryID] }
        }
    }

    static let indexName = "english-quiz-reviews.json"

    public static func read(markdown: String) throws -> Self? {
        guard let data = try MarkdownDataBlock.read("quiz-review", in: markdown) else { return nil }
        let review: Self
        do { review = try JSONDecoder().decode(Self.self, from: data) }
        catch { throw ReaderError.course("复习包 JSON 无效：\(error)") }
        try review.validate()
        return review
    }

    public static func catalog(in course: IndexedCourse) throws -> [String: Self] {
        if let index = course.indices[indexName] { return try JSONDecoder().decode([String: Self].self, from: index) }
        return try catalog(course.documents, reserved: Set(EnglishPaper.catalog(in: course).values.map(\.id)))
    }

    static func catalog(_ documents: [CourseDocument], reserved: Set<String>) throws -> [String: Self] {
        var result: [String: Self] = [:]
        for document in documents {
            do {
                guard let review = try read(markdown: document.source) else { continue }
                result[document.path] = review
            } catch { throw ReaderError.course(document.path + " · " + error.localizedDescription) }
        }
        try validateCatalog(result, reserved: reserved)
        return result
    }

    public static func validateImport(_ review: Self, replacing path: String, in course: IndexedCourse) throws {
        var reviews = try catalog(in: course)
        reviews[path] = review
        try validateCatalog(reviews, reserved: Set(EnglishPaper.catalog(in: course).values.map(\.id)))
    }

    private static func validateCatalog(_ reviews: [String: Self], reserved: Set<String>) throws {
        var courseIDs = Set<String>()
        var quizIDs = reserved
        var terms: [String: Entry] = [:]
        for (path, review) in reviews.sorted(by: { $0.key < $1.key }) {
            guard courseIDs.insert(review.id).inserted else { throw ReaderError.course(path + " · 课文 ID 重复：" + review.id) }
            for entry in review.entries {
                if let prior = terms[entry.id],
                   prior.term.caseInsensitiveCompare(entry.term) != .orderedSame || prior.kind != entry.kind {
                    throw ReaderError.course(path + " · 同一词条 ID 对应不同的词语：" + entry.id)
                }
                terms[entry.id] = entry
            }
            for quiz in review.quizzes where !quizIDs.insert(quiz.id).inserted {
                throw ReaderError.course(path + " · 试卷 ID 重复：" + quiz.id)
            }
        }
    }

    var searchMarkdown: String {
        (["# " + title, source ?? ""] + entries.flatMap { [$0.term, $0.meaning, $0.paraphrase, $0.example] }).joined(separator: "\n\n")
    }

    private func validate() throws {
        let validID: (String) -> Bool = { $0.range(of: #"^[a-z0-9][a-z0-9._-]{0,79}$"#, options: .regularExpression) != nil }
        let populated: (String) -> Bool = { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let ids = Set(entries.map(\.id))
        guard schemaVersion == 1, validID(id), populated(title), !entries.isEmpty, entries.count <= 120,
              ids.count == entries.count, !quizzes.isEmpty, quizzes.count <= 8, Set(quizzes.map(\.id)).count == quizzes.count else {
            throw ReaderError.course("复习包的版本、课文 ID、词条或试卷数量无效。")
        }
        for entry in entries {
            guard validID(entry.id), [entry.term, entry.meaning, entry.paraphrase, entry.example].allSatisfy(populated),
                  (entry.forms ?? []).allSatisfy(populated), (entry.accepted ?? []).allSatisfy(populated),
                  entry.cloze.map({ $0.components(separatedBy: "{{answer}}").count == 2 }) ?? true else {
                throw ReaderError.course("词条 \(entry.id) 缺少词义、例句，或遮空格式无效。")
            }
        }
        var covered = Set<String>()
        for quiz in quizzes {
            guard quiz.paper.contentMode == .practice,
                  (quiz.paper.materials ?? []).allSatisfy({ $0.markdownPath == nil && $0.imagePath == nil }) else {
                throw ReaderError.course("Quiz \(quiz.id) 必须使用 practice 模式及内嵌材料。")
            }
            try quiz.paper.validate()
            let questions = quiz.paper.questions
            let required = Set(questions.filter { $0.item.kind != .readingResponse }.map(\.id))
            let actual = Set(quiz.targets.keys)
            guard required.isSubset(of: actual), actual.isSubset(of: Set(questions.map(\.id))) else {
                throw ReaderError.course("Quiz \(quiz.id) 每道题须关联一个考点。")
            }
            for (question, target) in quiz.targets {
                guard ids.contains(target.entryID) else {
                    throw ReaderError.course("Quiz \(quiz.id) 的题目 \(question) 引用了未知词条 \(target.entryID)。")
                }
                covered.insert(target.entryID)
            }
        }
        let missing = entries.filter { $0.origin == .teacher && !covered.contains($0.id) }.map(\.id)
        guard missing.isEmpty else { throw ReaderError.course("未覆盖的教师考点：" + missing.joined(separator: "、")) }
    }
}
