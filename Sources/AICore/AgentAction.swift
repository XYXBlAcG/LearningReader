import Foundation
import CoreFoundation

public enum AgentActionError: String, LocalizedError {
    case invalidJSON, invalidAction, invalidArguments, tooManyCalls

    public var errorDescription: String? {
        switch self {
        case .invalidJSON: "模型正文不是有效的 JSON 动作。"
        case .invalidAction: "模型 JSON 缺少有效工具调用或完成消息。"
        case .invalidArguments: "模型工具参数不符合工具定义。"
        case .tooManyCalls: "单轮最多调用 \(AgentLimits.callsPerTurn) 个工具。"
        }
    }
}

public struct AgentToolCall: Decodable, Sendable, Equatable {
    public let tool: String
    public let arguments: [String: String]
    public let repairID: String?

    public init(tool: String, arguments: [String: String] = [:], repairID: String? = nil) {
        self.tool = tool
        self.arguments = arguments
        self.repairID = repairID
    }
}

public struct AgentCallIssue: Sendable {
    public let path: String
    public let message: String
    public let arguments: [String: String]

    public init(path: String, message: String, arguments: [String: String] = [:]) {
        self.path = path
        self.message = message
        self.arguments = arguments
    }
}

public struct AgentAction: Decodable, Sendable {
    public let thought: String?
    public let calls: [AgentToolCall]
    public let done: Bool?
    public let message: String?

    public static func parse(_ text: String) -> Self? { try? decode(text) }

    public static func decode(_ text: String) throws -> Self {
        let inspected = try inspect(text)
        guard inspected.issues.isEmpty else { throw AgentActionError.invalidArguments }
        return inspected.action
    }

    public static func inspect(_ text: String) throws -> (action: Self, issues: [AgentCallIssue]) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```json\n"), value.hasSuffix("```") {
            value = String(value.dropFirst(8).dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard var object = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any] else {
            throw AgentActionError.invalidJSON
        }
        guard object["tool"] == nil, object["arguments"] == nil else { throw AgentActionError.invalidAction }
        var issues: [AgentCallIssue] = []
        var calls: [[String: Any]] = []
        if let raw = object["calls"], !(raw is NSNull) {
            guard let list = raw as? [Any], !list.isEmpty else { throw AgentActionError.invalidAction }
            guard list.count <= AgentLimits.callsPerTurn else { throw AgentActionError.tooManyCalls }
            for (index, item) in list.enumerated() {
                let prefix = "calls[\(index)]"
                guard let call = item as? [String: Any] else {
                    issues.append(.init(path: prefix, message: "调用必须是对象。", arguments: [:]))
                    continue
                }
                var args: [String: String] = [:]
                var invalidKeys: [String] = []
                if let raw = call["arguments"], !(raw is NSNull) {
                    guard let values = raw as? [String: Any] else {
                        issues.append(.init(path: prefix + ".arguments", message: "参数必须是对象。", arguments: [:]))
                        continue
                    }
                    for (key, value) in values {
                        if let string = value as? String { args[key] = string }
                        else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { args[key] = number.stringValue }
                        else { invalidKeys.append(key) }
                    }
                }
                guard let tool = call["tool"] as? String, !tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    issues.append(.init(path: prefix + ".tool", message: "缺少工具名，请提供工具注册表中的明确名称。", arguments: args))
                    continue
                }
                if let key = invalidKeys.sorted().first {
                    issues.append(.init(path: prefix + ".arguments." + key, message: "\(tool) 的参数值必须是文本或数字。", arguments: args))
                    continue
                }
                var normalized: [String: Any] = ["tool": tool, "arguments": args]
                if let reference = call["repairID"] {
                    guard let id = reference as? String, !id.isEmpty else {
                        issues.append(.init(path: prefix + ".repairID", message: "恢复记录 ID 必须是非空文本。", arguments: args))
                        continue
                    }
                    normalized["repairID"] = id
                }
                calls.append(normalized)
            }
        }
        object["calls"] = calls
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let action = try? JSONDecoder().decode(Self.self, from: data) else { throw AgentActionError.invalidAction }
        if action.done == true {
            guard action.calls.isEmpty, issues.isEmpty,
                  action.message?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { throw AgentActionError.invalidAction }
        } else if action.calls.isEmpty && issues.isEmpty {
            throw AgentActionError.invalidAction
        }
        return (action, issues)
    }
}
