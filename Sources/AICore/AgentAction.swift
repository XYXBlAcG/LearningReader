import Foundation
import CoreFoundation

public enum AgentActionError:String,LocalizedError {
    case invalidJSON,invalidAction,invalidArguments,tooManyCalls
    public var errorDescription:String? {
        switch self {
        case .invalidJSON:return "模型正文不是有效的 JSON 动作。"
        case .invalidAction:return "模型 JSON 缺少有效工具调用或完成消息。"
        case .invalidArguments:return "模型工具参数不符合工具定义。"
        case .tooManyCalls:return "单轮最多调用 \(AgentLimits.callsPerTurn) 个工具。"
        }
    }
}

public struct AgentToolCall:Decodable,Sendable,Equatable {
    public let tool:String
    public let arguments:[String:String]
    public init(tool:String,arguments:[String:String]=[:]){self.tool=tool;self.arguments=arguments}
}

public struct AgentAction:Decodable,Sendable {
    public let thought:String?
    public let calls:[AgentToolCall]
    public let done:Bool?
    public let message:String?
    public static func parse(_ text:String)->Self?{try? decode(text)}
    public static func decode(_ text:String)throws->Self {
        var value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("```json\n"),value.hasSuffix("```") {value=String(value.dropFirst(8).dropLast(3)).trimmingCharacters(in:.whitespacesAndNewlines)}
        guard var object=(try? JSONSerialization.jsonObject(with:Data(value.utf8))) as? [String:Any] else{throw AgentActionError.invalidJSON}
        let calls:[AgentToolCall]
        if let raw=object["calls"],!(raw is NSNull) {
            guard object["tool"]==nil,object["arguments"]==nil else{throw AgentActionError.invalidAction}
            guard let list=raw as? [Any],!list.isEmpty else{throw AgentActionError.invalidAction}
            guard list.count<=AgentLimits.callsPerTurn else{throw AgentActionError.tooManyCalls}
            calls=try list.map { item in
                guard let call=item as? [String:Any],let tool=call["tool"] as? String,!tool.isEmpty else{throw AgentActionError.invalidAction}
                return .init(tool:tool,arguments:try normalize(call["arguments"]))
            }
        } else {
            calls=[]
        }
        object["calls"]=calls.map{["tool":$0.tool,"arguments":$0.arguments]}
        guard let data=try? JSONSerialization.data(withJSONObject:object),let action=try? JSONDecoder().decode(Self.self,from:data) else{throw AgentActionError.invalidAction}
        if action.done==true {
            guard action.calls.isEmpty,object["tool"]==nil,object["arguments"]==nil,!(action.message?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ?? true) else{throw AgentActionError.invalidAction}
        }else{
            guard !action.calls.isEmpty else{throw AgentActionError.invalidAction}
            for call in action.calls {
                do{try AgentToolDefinition.validate(name:call.tool,arguments:call.arguments)}catch{throw AgentActionError.invalidArguments}
            }
        }
        return action
    }
    private static func normalize(_ raw:Any?)throws->[String:String] {
        guard let raw,!(raw is NSNull) else{return [:]}
        guard let values=raw as? [String:Any] else{throw AgentActionError.invalidArguments}
        var result:[String:String]=[:]
        for (key,value) in values {
            if let string=value as? String {result[key]=string}
            else if let number=value as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID(){result[key]=number.stringValue}
            else{throw AgentActionError.invalidArguments}
        }
        return result
    }
}
