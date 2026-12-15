import Foundation

public struct AICitationSource:Codable,Equatable,Identifiable,Sendable {
    public let id:String
    public let title:String
    public let path:String
    /// DOM anchor in the reader document. New answers use a stable heading id;
    /// older records may contain a selection anchor or an empty string.
    public let anchor:String
    public let courseID:String?
    public let kind:String?
    public let courseKey:String?
    /// Plain text immediately under the cited heading, for source previews.
    public let snippet:String?

    public init(id:String,title:String,path:String,anchor:String="",courseID:String?=nil,
                kind:String?=nil,courseKey:String?=nil,snippet:String?=nil){
        self.id=id
        self.title=title
        self.path=path
        self.anchor=anchor
        self.courseID=courseID
        self.kind=kind
        self.courseKey=courseKey
        self.snippet=snippet
    }

    public var canOpen:Bool { courseID?.isEmpty == false && kind?.isEmpty == false && !path.isEmpty }
}

public enum AICitationBuilder {
    public static func sources(for material:AIMaterial)->[AICitationSource] {
        let source=material.source ?? material.chapter?.source
        let path=source?.path ?? ""
        guard !material.document.isEmpty else{return []}

        var sections:[(title:String,anchor:String,snippet:String)]=[]
        var used=Set<String>()
        var current:(title:String,body:[String])?
        var fence:String?
        func flush(){
            guard let current else{return}
            let snippet=plainText(current.body.joined(separator:"\n"))
            sections.append((current.title,headingID(current.title,used:&used),String(snippet.prefix(600))))
        }
        for line in material.document.split(separator:"\n",omittingEmptySubsequences:false) {
            var text=String(line).trimmingCharacters(in:.whitespaces)
            if let marker=fence {
                if text.hasPrefix(marker) { fence=nil }
                continue
            }
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                fence=String(text.prefix(3))
                continue
            }
            while text.hasPrefix(">") { text=String(text.dropFirst()).trimmingCharacters(in:.whitespaces) }
            var marks=0
            for character in text {
                if character=="#" {marks+=1}else{break}
            }
            if (1...4).contains(marks) {
                flush()
                let title=plainHeading(String(text.dropFirst(marks)))
                current=title.isEmpty ? nil : (title,[])
            } else if current != nil {
                if var item = current {
                    item.body.append(text)
                    current = item
                }
            }
            if sections.count >= 24 { break }
        }
        flush()
        if sections.isEmpty {
            sections=[(material.title,headingID(material.title,used:&used),String(plainText(material.document).prefix(600)))]
        }
        return sections.enumerated().map { index, section in
            .init(id:"S\(index+1)",
                  title:section.title.isEmpty ? material.title : section.title,
                  path:path,anchor:section.anchor,
                  courseID:source?.courseID,kind:source?.kind,courseKey:source?.courseKey,
                  snippet:section.snippet)
        }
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

    private static func plainHeading(_ value:String)->String {
        var text=value
        for token in ["**","__","*","_","`"] { text=text.replacingOccurrences(of:token,with:"") }
        text=text.replacingOccurrences(of:#"\[([^\]]+)\]\([^)]+\)"#,with:"$1",options:.regularExpression)
        return text.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    private static func plainText(_ value:String)->String {
        var text=value
        text=text.replacingOccurrences(of:#"!\[([^\]]*)\]\([^)]+\)"#,with:"$1",options:.regularExpression)
        text=text.replacingOccurrences(of:#"\[([^\]]+)\]\([^)]+\)"#,with:"$1",options:.regularExpression)
        text=text.replacingOccurrences(of:#"[`*_>#]"#,with:"",options:.regularExpression)
        return text.split(whereSeparator:{ $0.isWhitespace }).joined(separator:" ")
    }

    /// Mirrors Reader's heading id normalization so a citation can use
    /// `document.getElementById(anchor)` in app.js.
    private static func headingID(_ value:String,used:inout Set<String>)->String {
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyz0123456789-")
            .union(CharacterSet(charactersIn:"\u{4E00}"..."\u{9FFF}"))
        let base=value.lowercased().split(whereSeparator:{ $0.isWhitespace }).joined(separator:"-")
            .unicodeScalars.filter{allowed.contains($0)}.map(String.init).joined()
        let normalized=base.isEmpty ? "section" : base
        var id=normalized,n=2
        while used.contains(id){id=normalized+"-\(n)";n+=1}
        used.insert(id)
        return id
    }
}
