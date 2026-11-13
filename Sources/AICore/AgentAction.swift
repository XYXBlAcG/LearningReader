import Foundation
import CoreFoundation

public enum AgentActionError:String,LocalizedError {
    case invalidJSON,invalidAction,invalidArguments
    public var errorDescription:String? {
        switch self {
        case .invalidJSON:return "模型正文不是有效的 JSON 动作。"
        case .invalidAction:return "模型 JSON 缺少有效工具调用或完成消息。"
        case .invalidArguments:return "模型工具参数不符合工具定义。"
        }
    }
}

public struct AgentAction:Decodable,Sendable {
    public let thought:String?
    public let tool:String?
    public let arguments:[String:String]?
    public let done:Bool?
    public let message:String?
    public static func parse(_ text:String)->Self?{try? decode(text)}
    public static func decode(_ text:String)throws->Self {
        var value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("```json\n"),value.hasSuffix("```") {value=String(value.dropFirst(8).dropLast(3)).trimmingCharacters(in:.whitespacesAndNewlines)}
        guard var object=(try? JSONSerialization.jsonObject(with:Data(value.utf8))) as? [String:Any] else{throw AgentActionError.invalidJSON}
        if let raw=object["arguments"],!(raw is NSNull) {
            guard let args=raw as? [String:Any] else{throw AgentActionError.invalidArguments}
            var normalized:[String:String]=[:]
            for (key,value) in args {
                if let string=value as? String {normalized[key]=string}
                else if let number=value as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID(){normalized[key]=number.stringValue}
                else{throw AgentActionError.invalidArguments}
            }
            object["arguments"]=normalized
        }
        guard let data=try? JSONSerialization.data(withJSONObject:object),let action=try? JSONDecoder().decode(Self.self,from:data) else{throw AgentActionError.invalidAction}
        if action.done==true {
            guard action.tool==nil,(action.arguments ?? [:]).isEmpty,!(action.message?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ?? true) else{throw AgentActionError.invalidAction}
        }else{
            guard let tool=action.tool,!tool.isEmpty else{throw AgentActionError.invalidAction}
            do{try AgentToolDefinition.validate(name:tool,arguments:action.arguments ?? [:])}catch{throw AgentActionError.invalidArguments}
        }
        return action
    }
}
