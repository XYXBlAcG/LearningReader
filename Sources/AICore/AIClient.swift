import Foundation

public enum AIConnectionEvent:Sendable {
    case connected(status:Int,requestID:String?)
    case keepAlive
}

public final class AIClient: Sendable {
    private let session: URLSession
    private let ownsSession: Bool
    public init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 300
        #if DEBUG
        if AIDebugStub.isEnabled { configuration.protocolClasses = [AIDebugStub.self] }
        #endif
        self.session = session ?? URLSession(configuration: configuration, delegate: AIRedirectPolicy(), delegateQueue: nil)
        ownsSession = session == nil
    }
    deinit { if ownsSession { session.invalidateAndCancel() } }

    @discardableResult
    public func generate(_ request: AIRequest, onThinking: @Sendable (String) async -> Void = { _ in }, onConnection: @Sendable (AIConnectionEvent) async -> Void = { _ in }, onText: @Sendable (String) async -> Void) async throws -> AIUsage? {
        let started = Date()
        var outcome = await stream(request, onThinking: onThinking, onConnection: onConnection, onText: onText)
        if AITaskDebugStore.shared.isEnabled {
            AITaskDebugStore.shared.record(.init(kind: outcome.error == nil ? .request : .failure,
                                                 model: request.profile.model, system: request.system,
                                                 input: Self.describe(request.messages),
                                                 output: outcome.output, reasoning: outcome.reasoning,
                                                 duration: Date().timeIntervalSince(started),
                                                 error: outcome.error?.localizedDescription,
                                                 usage: outcome.usage.map(Self.describe)),
                                           session: request.sessionID)
        }
        if let error = outcome.error { throw error }
        return outcome.usage
    }

    private struct Outcome {
        var output = ""
        var reasoning = ""
        var usage: AIUsage?
        var error: Error?
    }

    private static func describe(_ messages: [AIMessage]) -> String {
        messages.map { message in
            let text = message.image == nil ? message.text : (message.text + "\n[图片]")
            return message.role.rawValue + ": " + (text ?? "")
        }.joined(separator: "\n\n")
    }

    private static func describe(_ usage: AIUsage) -> String {
        [("输入", usage.inputTokens), ("输出", usage.outputTokens), ("推理", usage.reasoningTokens)]
            .compactMap { name, value in value.map { (name, $0) } }
            .filter { $0.1 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: "，")
    }

    private func stream(_ request: AIRequest, onThinking: @Sendable (String) async -> Void,
                        onConnection: @Sendable (AIConnectionEvent) async -> Void,
                        onText: @Sendable (String) async -> Void) async -> Outcome {
        var outcome = Outcome()
        func reasoning(_ text: String) async {
            outcome.reasoning += text
            await onThinking(text)
        }
        func text(_ value: String) async throws {
            outcome.output += value
            guard outcome.output.count <= 160_000 else { throw AIError.outputLimit }
        }
        do {
            let (bytes, response) = try await session.bytes(for: request.urlRequest())
            guard let http = response as? HTTPURLResponse else { throw AIError.invalidStream }
            await onConnection(.connected(status:http.statusCode,requestID:http.value(forHTTPHeaderField:"x-request-id") ?? http.value(forHTTPHeaderField:"request-id")))
            guard (200..<300).contains(http.statusCode) else {
                let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                guard contentType.contains("application/json") else { throw AIError.service(http.statusCode) }
                var data = Data()
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= 65_536 { break }
                }
                if let message = Self.errorMessage(data) { throw AIError.serviceMessage(http.statusCode, message) }
                throw AIError.service(http.statusCode)
            }
            guard http.value(forHTTPHeaderField: "Content-Type")?.lowercased().contains("text/event-stream") == true else { throw AIError.invalidStream }
            var parser = SSEParser()
            var line = Data()
            var published = Date.distantPast
            var completed = false
            for try await byte in bytes {
                try Task.checkCancellation()
                line.append(byte)
                guard line.count <= 2_000_000 else { throw AIError.invalidStream }
                if byte != 10 { continue }
                if line.first == 58 {await onConnection(.keepAlive)}
                for data in try parser.append(line) {
                    for event in try AIStream.decode(data, api: request.profile.api) {
                        switch event {
                        case .text(let value):
                            try await text(value)
                        case .thinking(let value):
                            await reasoning(value)
                        case .usage(let value): outcome.usage = outcome.usage?.merging(value) ?? value
                        case .completed: completed = true
                        }
                    }
                }
                line.removeAll(keepingCapacity: true)
                if Date().timeIntervalSince(published) >= 0.12 || completed {
                    await onText(outcome.output); published = Date()
                }
                if completed { break }
            }
            if !completed {
                for data in try parser.append(line) + parser.finish() {
                    for event in try AIStream.decode(data, api: request.profile.api) {
                        switch event {
                        case .text(let value): try await text(value)
                        case .thinking(let value): await reasoning(value)
                        case .usage(let value): outcome.usage = outcome.usage?.merging(value) ?? value
                        case .completed: completed = true
                        }
                    }
                }
            }
            try Task.checkCancellation()
            await onText(outcome.output)
            guard completed else { throw AIError.streamDisconnected }
            guard !outcome.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.empty }
        } catch {
            outcome.error = error
        }
        return outcome
    }

    private static func errorMessage(_ data: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String, !message.isEmpty { return message }
            if let message = object["message"] as? String, !message.isEmpty { return message }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(300))
    }
}

private final class AIRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
