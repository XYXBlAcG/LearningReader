import Foundation

public struct AICitationSource:Codable,Equatable,Identifiable,Sendable {
    public let id:String
    public let title:String
    public let path:String
    public let anchor:String
    public init(id:String,title:String,path:String,anchor:String=""){self.id=id;self.title=title;self.path=path;self.anchor=anchor}
}

public enum AICitationBuilder {
    public static func sources(for material:AIMaterial)->[AICitationSource] {
        let path=material.source?.path ?? "",anchor=material.source?.anchor ?? ""
        guard !material.document.isEmpty else{return []}
        var titles:[String]=[]
        for line in material.document.split(separator:"\n",omittingEmptySubsequences:false) {
            let text=String(line).trimmingCharacters(in:.whitespaces)
            var marks=0
            for character in text {
                if character=="#" {marks+=1}else{break}
            }
            guard (1...6).contains(marks) else{continue}
            let title=String(text.dropFirst(marks)).trimmingCharacters(in:.whitespaces)
            guard !title.isEmpty else{continue}
            titles.append(title)
            if titles.count==24 {break}
        }
        if titles.isEmpty {titles=[material.title]}
        return titles.enumerated().map{.init(id:"S\($0.offset+1)",title:$0.element,path:path,anchor:anchor)}
    }

    public static func instruction(_ sources:[AICitationSource])->String {
        guard !sources.isEmpty else{return ""}
        let list=sources.map{"[\($0.id)] \($0.title)"}.joined(separator:"\n")
        return "来源引用：结论确实来自下列材料时，在句末标注对应编号，例如 [S1]；只能使用这些编号，不得编造来源或编号。没有材料依据的结论不要标注。\n"+list
    }

    public static func cited(in answer:String,_ sources:[AICitationSource])->[AICitationSource] {
        guard let expression=try? NSRegularExpression(pattern:#"\[S(\d+)\]"#) else{return []}
        let range=NSRange(answer.startIndex...,in:answer)
        let ids=Set(expression.matches(in:answer,range:range).compactMap{ match->String? in
            guard let value=Range(match.range(at:1),in:answer) else{return nil}
            return "S"+answer[value]
        })
        return sources.filter{ids.contains($0.id)}
    }
}
