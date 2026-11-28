import Foundation

public struct AgentExerciseParts: Codable, Equatable, Sendable {
    public let question: String
    public let answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

public struct AgentContentRequest: Sendable {
    public static let tool = "create_content"
    public enum Kind: String, Sendable { case note, exercise, flashcard, paper }
    public enum Destination: String, Sendable { case personal, course }
    public enum Payload: Sendable {
        case markdown(title: String, body: String)
        case exercise(title: String, parts: AgentExerciseParts)
        case staged(UUID)
    }

    public let kind: Kind
    public let destination: Destination
    public let payload: Payload
    public let courseID: String?
    public let sourcePath: String?
    public let targetPath: String?

    public init(arguments: [String: String]) throws {
        func value(_ key: String) -> String? {
            guard let value = arguments[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return value
        }
        guard let kind = value("kind").flatMap(Kind.init(rawValue:)),
              let destination = value("destination").flatMap(Destination.init(rawValue:)) else {
            throw AIError.generation("kind 请选择 note/exercise/flashcard/paper，destination 请选择 personal/course。")
        }
        self.kind = kind
        self.destination = destination
        courseID = value("courseID")
        sourcePath = value("sourcePath")
        targetPath = value("targetPath")
        if destination == .course {
            guard kind == .exercise || kind == .paper, sourcePath == nil else {
                throw AIError.generation("课程写入需使用 exercise 或 paper、courseID 与新建的 targetPath。")
            }
        } else if kind == .paper || targetPath != nil || kind == .note && (sourcePath != nil || courseID != nil) {
            throw AIError.generation("个人库不接受 targetPath；仅个人练习与闪卡可引用 courseID 和 sourcePath。")
        }
        if let identifier = value("artifactID") {
            guard let id = UUID(uuidString: identifier), ["title", "body", "question", "answer"].allSatisfy({ arguments[$0] == nil }) else {
                throw AIError.generation("使用 artifactID 时不要重复传入标题或正文；需要有效的暂存 ID。")
            }
            payload = .staged(id)
        } else if let title = value("title") {
            if kind == .note || kind == .paper {
                guard let body = value("body"), arguments["question"] == nil, arguments["answer"] == nil else {
                    throw AIError.generation("笔记和试卷需要 title 与 body。")
                }
                payload = .markdown(title: title, body: body)
            } else if let question = value("question"), let answer = value("answer"), arguments["body"] == nil {
                payload = .exercise(title: title, parts: .init(question: question, answer: answer))
            } else {
                throw AIError.generation("练习和闪卡需要 title、question 与 answer。")
            }
        } else {
            throw AIError.generation("提供 title 和正文，或提供已暂存的 artifactID。")
        }
    }

    public static func canonicalToolCall(_ call: AgentToolCall) -> AgentToolCall {
        let kind: Kind
        let destination: Destination
        switch call.tool {
        case "create_note": (kind, destination) = (.note, .personal)
        case "create_exercise": (kind, destination) = (.exercise, .personal)
        case "create_flashcard": (kind, destination) = (.flashcard, .personal)
        case "create_course_exercise", "publish_staged_exercise": (kind, destination) = (.exercise, .course)
        default: return call
        }
        var arguments = call.arguments
        arguments["kind"] = kind.rawValue
        arguments["destination"] = destination.rawValue
        return .init(tool: tool, arguments: arguments, repairID: call.repairID)
    }
}
