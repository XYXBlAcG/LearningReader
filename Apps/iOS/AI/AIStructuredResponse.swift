import Foundation
import AICore

@MainActor
extension AIWorkspace {
    func structuredResponse(system: String, message: AIMessage, sessionID: UUID) async throws -> String {
        let image = message.image != nil
        guard let profile = settings.profile(forImage: image) else {
            throw image ? AIError.imageUnsupported : AIError.configuration
        }
        let credential = try key(for: profile)
        let budget = UUID()
        func generate(_ format: AIResponseFormat) async throws -> String {
            let buffer = AssistantTextBuffer()
            let request = AIRequest(profile: profile, key: credential, system: system, messages: [message],
                                    sessionID: sessionID.uuidString, responseFormat: format)
            if let usage = try await AIClient().generate(request, onText: { await buffer.set($0) }) {
                recordUsage(usage, profile: profile, sessionID: sessionID, versionID: budget)
            }
            try Task.checkCancellation()
            return await buffer.text
        }
        let format: AIResponseFormat = [.chatCompletions, .responses].contains(profile.api) ? .jsonObject : .text
        var response: String
        do { response = try await generate(format) }
        catch AIError.serviceMessage(let code, let reason) where format == .jsonObject && [400, 422].contains(code)
            && reason.range(of: "response_format|json_object|text.format", options: [.regularExpression, .caseInsensitive]) != nil {
            response = try await generate(.text)
        }
        response = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if response.hasPrefix("```"), response.hasSuffix("```"), let newline = response.firstIndex(of: "\n") {
            response = String(response[response.index(after: newline)...].dropLast(3))
        }
        return response
    }
}
