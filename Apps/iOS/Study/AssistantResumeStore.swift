import AICore
import Foundation
import LearningCore
import PracticeCore

struct AssistantModelInput: Codable, Sendable {
    let profileID: UUID
    let system: String
    let messages: [AIMessage]
    let sessionID: String
    let json: Bool

    init(_ request: AIRequest) {
        profileID = request.profile.id
        system = request.system
        messages = request.messages
        sessionID = request.sessionID
        json = request.responseFormat == .jsonObject
    }

    @MainActor func request(using workspace: AIWorkspace) throws -> AIRequest {
        guard let profile = workspace.settings.profiles.first(where: { $0.id == profileID }) else {
            throw AIError.configuration
        }
        return AIRequest(profile: profile, key: try workspace.key(for: profile), system: system, messages: messages,
                         sessionID: sessionID, responseFormat: json ? .jsonObject : .text)
    }
}

enum AssistantModelResult: Codable, Sendable {
    case report
    case classroomChat(prefix: String)
    case studyItems(source: StudySource?, sourceText: String)
}

enum AssistantResumeInput: Codable, Sendable {
    case model(AssistantModelInput, AssistantModelResult)
    case classroomDraft(ClassroomLesson, selected: Set<UUID>)
    case englishOCR(pageID: UUID, original: String)
    case englishGrade(questionID: String, answer: String)
    case englishReadingGrade(materialID: String, answers: [String: String])
    case englishGeneration(courseID: String, theme: String, difficulty: String, counts: [String: Int], evidence: [String], mode: EnglishPaper.Mode? = nil, randomTheme: Bool? = nil, organization: EnglishPaperOrganization? = nil)
    case integral(revision: Int)
    case learningMemory(text: String)
}

struct AssistantResumeStore: Sendable {
    let directory: URL
    static let shared = Self(directory: URL.applicationSupportDirectory.appendingPathComponent("LearningReader/AssistantTasks"))

    func save(_ value: AssistantResumeInput, id: UUID) throws {
        try write(value, id: id, extension: "input")
    }

    func load(_ id: UUID) throws -> AssistantResumeInput? {
        try read(AssistantResumeInput.self, id: id, extension: "input")
    }

    func response<Value: Decodable>(_ type: Value.Type, id: UUID) throws -> Value? {
        try read(type, id: id, extension: "response")
    }

    func saveResponse<Value: Encodable>(_ value: Value, id: UUID) throws {
        try write(value, id: id, extension: "response")
    }

    func removeResponse(_ id: UUID) throws {
        let file = url(id, extension: "response")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    func remove(_ id: UUID) throws {
        let files = ["input", "response"].map { url(id, extension: $0) }
        for file in files where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func read<Value: Decodable>(_ type: Value.Type, id: UUID, extension suffix: String) throws -> Value? {
        let file = url(id, extension: suffix)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: file))
    }

    private func write<Value: Encodable>(_ value: Value, id: UUID, extension suffix: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url(id, extension: suffix),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func url(_ id: UUID, extension suffix: String) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(suffix)
    }
}

@MainActor
enum AssistantModelJob {
    static func run(_ input: AssistantModelInput, result: AssistantModelResult, id: UUID, ai: AIWorkspace) async throws {
        let output: String
        if let saved = try AssistantResumeStore.shared.response(String.self, id: id) {
            output = saved
        } else {
            let buffer = AssistantTextBuffer(snapshotID: result.partialOutput ? id : nil, prefix: result.prefix)
            let request = try input.request(using: ai)
            if let usage = try await AIClient().generate(request, onText: { await buffer.set($0) }) {
                ai.recordUsage(usage, profile: request.profile, sessionID: UUID(uuidString: input.sessionID) ?? id, versionID: id)
            }
            output = await buffer.text
            try Task.checkCancellation()
            AITaskDebugStore.shared.mirror(from: input.sessionID, to: id.uuidString)
            try AssistantResumeStore.shared.saveResponse(output, id: id)
        }
        try Task.checkCancellation()
        switch result {
        case .report:
            try AssistantResultStore.shared.save(output, id: id)
        case .classroomChat:
            try AssistantResultStore.shared.save(result.prefix + output, id: id)
        case .studyItems(let source, let sourceText):
            let items = try AIStudyItemValidator.parse(output, sourceText: sourceText)
            try AssistantResultStore.shared.save(AssistantStudyItems(items: items, source: source), id: id)
        }
    }
}

private extension AssistantModelResult {
    var partialOutput: Bool {
        switch self {
        case .report, .classroomChat: true
        case .studyItems: false
        }
    }

    var prefix: String {
        if case .classroomChat(let prefix) = self { return prefix }
        return ""
    }
}
