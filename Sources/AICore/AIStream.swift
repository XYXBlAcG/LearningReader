import Foundation

public struct SSEParser {
    private var line: [UInt8] = []
    private var data: [String] = []
    private var eventSize = 0
    public init() { }
    public mutating func append(_ bytes: Data) throws -> [String] {
        var result: [String] = []
        for byte in bytes {
            if byte == 10 {
                if line.last == 13 { line.removeLast() }
                guard let text = String(bytes: line, encoding: .utf8) else { throw AIError.invalidStream }
                line.removeAll(keepingCapacity: true)
                if text.isEmpty {
                    if !data.isEmpty { result.append(data.joined(separator: "\n")); data.removeAll(keepingCapacity: true) }
                    eventSize = 0
                } else if text.hasPrefix("data:") {
                    let value = text.dropFirst(5)
                    data.append(String(value.first == " " ? value.dropFirst() : value))
                    eventSize += text.utf8.count
                }
            } else { line.append(byte) }
            guard line.count + eventSize <= 2_000_000 else { throw AIError.invalidStream }
        }
        return result
    }
    public mutating func finish() throws -> [String] { try append(Data("\n\n".utf8)) }
}

public enum AIStreamEvent: Equatable, Sendable { case text(String), thinking(String), usage(AIUsage), completed }

public enum AIStream {
    public static func decode(_ data: String, api: AIProtocol) throws -> [AIStreamEvent] {
        if data == "[DONE]" { return [.completed] }
        guard let object = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { throw AIError.invalidStream }
        if object["error"] != nil || object["type"] as? String == "error" { throw AIError.generation("服务报告生成失败。请检查模型、权限或图片格式后重试。") }
        switch api {
        case .chatCompletions:
            let usage = decodeUsage(object["usage"], opencode: object["opencode"])
            guard let choices = object["choices"] as? [[String: Any]], let choice = choices.first else { return usage.map { [.usage($0)] } ?? [] }
            var result: [AIStreamEvent] = []
            if let delta=choice["delta"] as? [String:Any], let reasoning=delta["reasoning_content"] as? String,!reasoning.isEmpty {result.append(.thinking(reasoning))}
            if let delta = choice["delta"] as? [String: Any], let text = delta["content"] as? String { result.append(.text(text)) }
            if let reason = choice["finish_reason"] as? String {
                guard reason == "stop" else { throw AIError.incomplete }
                if let usage { result.append(.usage(usage)) }
                result.append(.completed)
            } else if let usage {
                result.append(.usage(usage))
            }
            return result
        case .responses:
            switch object["type"] as? String {
            case "response.reasoning_summary_text.delta", "response.reasoning_text.delta": return [.thinking(object["delta"] as? String ?? "")]
            case "response.output_text.delta": return [.text(object["delta"] as? String ?? "")]
            case "response.refusal.delta": return [.text(object["delta"] as? String ?? "")]
            case "response.completed":
                let response = object["response"] as? [String: Any]
                let usage = decodeUsage(response?["usage"], opencode: object["opencode"] ?? response?["opencode"])
                return (usage.map { [.usage($0)] } ?? []) + [.completed]
            case "response.failed", "response.incomplete": throw AIError.incomplete
            default: return []
            }
        case .anthropic:
            switch object["type"] as? String {
            case "content_block_delta":
                let delta = object["delta"] as? [String: Any]
                if delta?["type"] as? String == "thinking_delta" {return [.thinking(delta?["thinking"] as? String ?? "")]}
                return delta?["type"] as? String == "text_delta" ? [.text(delta?["text"] as? String ?? "")] : []
            case "message_delta":
                if let delta = object["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String, !["end_turn", "stop_sequence"].contains(reason) { throw AIError.incomplete }
                return decodeUsage(object["usage"], opencode: object["opencode"]).map { [.usage($0)] } ?? []
            case "message_stop": return [.completed]
            default: return []
            }
        case .gemini:
            if let feedback = object["promptFeedback"] as? [String: Any], feedback["blockReason"] != nil { throw AIError.generation("服务未接受此问题，请检查输入后重试。") }
            guard let candidates = object["candidates"] as? [[String: Any]], let candidate = candidates.first else {
                return decodeUsage(object["usageMetadata"], opencode: object["opencode"]).map { [.usage($0)] } ?? []
            }
            let content = candidate["content"] as? [String: Any]
            let parts = content?["parts"] as? [[String: Any]] ?? []
            let thoughts = parts.filter { $0["thought"] as? Bool == true }.compactMap { $0["text"] as? String }
            var result: [AIStreamEvent] = thoughts.isEmpty ? [] : [.thinking(thoughts.joined())]
            result += parts.filter { $0["thought"] as? Bool != true }.compactMap { ($0["text"] as? String).map(AIStreamEvent.text) }
            if let reason = candidate["finishReason"] as? String {
                guard reason == "STOP" else { throw AIError.incomplete }
                if let usage = decodeUsage(object["usageMetadata"], opencode: object["opencode"]) { result.append(.usage(usage)) }
                result.append(.completed)
            } else if let usage = decodeUsage(object["usageMetadata"], opencode: object["opencode"]) {
                result.append(.usage(usage))
            }
            return result
        }
    }

    private static func decodeUsage(_ value: Any?, opencode: Any? = nil) -> AIUsage? {
        guard let values = value as? [String: Any] else { return nil }
        let opencodeValues = (opencode as? [String: Any]) ?? (values["opencode"] as? [String: Any])
        let tokens = opencodeValues?["tokens"] as? [String: Any]
        let inputDetails = values["input_tokens_details"] as? [String: Any]
        let outputDetails = values["output_tokens_details"] as? [String: Any]
        let input = integer(values["prompt_tokens"]) ?? integer(values["input_tokens"]) ?? integer(values["promptTokenCount"]) ?? integer(tokens?["input"])
        let output = integer(values["completion_tokens"]) ?? integer(values["output_tokens"]) ?? integer(values["candidatesTokenCount"]) ?? integer(tokens?["output"])
        let total = integer(values["total_tokens"]) ?? integer(values["totalTokenCount"]) ?? ((input != nil && output != nil) ? input! + output! : nil)
        let reasoning = integer(outputDetails?["reasoning_tokens"]) ?? integer(values["thoughtsTokenCount"]) ?? integer(values["reasoning_tokens"]) ?? integer(tokens?["reasoning"])
        let cacheRead = integer(values["cache_read_input_tokens"]) ?? integer(values["cache_read_tokens"]) ?? integer(values["cachedContentTokenCount"]) ?? integer(inputDetails?["cached_tokens"]) ?? integer(tokens?["cache_read"])
        let cacheWrite = integer(values["cache_creation_input_tokens"]) ?? integer(values["cache_write_tokens"]) ?? cacheWriteTotal(tokens)
        let cost = decimal(values["cost"]) ?? decimal(opencodeValues?["cost"])
        let listCost = decimal(opencodeValues?["list_cost"])
        let allowance = decimal(opencodeValues?["allowance"])
        let billing = opencodeValues?["billing_source"] as? String
        guard input != nil || output != nil || total != nil || cost != nil || billing != nil else { return nil }
        return AIUsage(inputTokens: input, outputTokens: output, totalTokens: total, reasoningTokens: reasoning, cacheReadTokens: cacheRead, cacheWriteTokens: cacheWrite, costUSD: cost, listCostUSD: listCost, allowanceUSD: allowance, billingSource: billing)
    }

    private static func cacheWriteTotal(_ tokens: [String: Any]?) -> Int? {
        guard let tokens, tokens["cache_write_5m"] != nil || tokens["cache_write_1h"] != nil else { return nil }
        return (integer(tokens["cache_write_5m"]) ?? 0) + (integer(tokens["cache_write_1h"]) ?? 0)
    }

    private static func integer(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func decimal(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? String { return Double(value) }
        return nil
    }
}
