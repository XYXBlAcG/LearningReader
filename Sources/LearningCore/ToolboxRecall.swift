import Foundation

public enum ToolboxRecallKind:String,CaseIterable,Identifiable,Sendable {
    case signals,conditions,mistakes
    public var id:String{rawValue}
    public var title:String{switch self{case .signals:return "识别信号";case .conditions:return "前置条件";case .mistakes:return "常见错误"}}
    public func question(name:String)->String {
        switch self {
        case .signals:return "什么题面信号提示可以使用“\(name)”？什么信号提示应该换工具？"
        case .conditions:return "使用“\(name)”前，需要逐条核对哪些前置条件？哪些情况不能使用？"
        case .mistakes:return "使用“\(name)”时有哪些常见错误？请说明错误原因和正确做法。"
        }
    }
}
public enum ToolboxRecall {
    public static func fields(_ body:String)->[ToolboxRecallKind:String] {
        var sections:[(String,[String])]=[],fence:String?
        let bold=try! NSRegularExpression(pattern:#"^\*\*(.+?)\*\*\s*[：:]\s*(.*)$"#)
        for line in body.components(separatedBy:"\n") {
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {let marker=String(trimmed.prefix(3));if fence==marker{fence=nil}else if fence==nil{fence=marker};if !sections.isEmpty{sections[sections.count-1].1.append(line)};continue}
            if fence==nil {
                if line.hasPrefix("### "){sections.append((String(line.dropFirst(4)),[]));continue}
                let ns=line as NSString
                if let match=bold.firstMatch(in:line,range:NSRange(location:0,length:ns.length)){sections.append((ns.substring(with:match.range(at:1)),[ns.substring(with:match.range(at:2))]));continue}
            }
            if !sections.isEmpty{sections[sections.count-1].1.append(line)}
        }
        var result:[ToolboxRecallKind:String]=[:]
        for (title,lines) in sections {
            let kind:ToolboxRecallKind?
            if title.contains("识别信号") || title.contains("反信号"){kind = .signals}
            else if title.contains("前置") || title.contains("否决"){kind = .conditions}
            else if title.contains("报错") || title.contains("常见错误"){kind = .mistakes}
            else{kind=nil}
            if let kind {
                let text=lines.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
                let labelled=(kind == .conditions || title.contains("反信号")) ? "### "+title+"\n\n"+text:text
                if !text.isEmpty{result[kind,default:""] += (result[kind]==nil ? "":"\n\n")+labelled}
            }else if title.contains("调用签名") {
                var selected:[String]=[],taking=false
                for line in lines {
                    if line.hasPrefix("- "){taking=line.hasPrefix("- 前置条件") || line.hasPrefix("- 否决条件")}
                    if taking{selected.append(line)}
                }
                let conditions=selected.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
                if !conditions.isEmpty{result[.conditions]=conditions}
            }
        }
        return result
    }
}
