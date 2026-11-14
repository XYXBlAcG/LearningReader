import Foundation

public struct ToolboxCard:Decodable,Identifiable,Hashable,Sendable {
    public let id:String
    public let name:String
    public let tier:String
    public let subject:String
    public let family:String
    public let card:String
    public let cardHeading:String
    public let anchor:String
    public let status:String
    public var body=""
    public var summary=""
    enum CodingKeys:String,CodingKey{case id,name,tier,subject,family,card,cardHeading,anchor,status}
}
public struct ToolboxBinding:Decodable,Sendable {
    public let file:String
    public let number:Int
    public let title:String
    public let tools:[String]
    public let primary:String
    public let link:String
}
public struct CourseToolbox:Sendable {
    public let cards:[ToolboxCard]
    public let bindings:[ToolboxBinding]
    public let documentKinds:[String:DocumentKind]
    public func toolIDs(path:String,number:Int?)->Set<String>{
        guard let number,number>0 else{return []}
        return Set(bindings.filter{$0.file==path && $0.number==number}.flatMap(\.tools))
    }
    public static func load(_ course:IndexedCourse)throws->Self {
        guard try course.root.resourceValues(forKeys:[.isDirectoryKey]).isDirectory==true else{throw ReaderError.missingContent}
        let available=try CourseIndexer.files(root:course.root,excluding:course.manifest.exclude ?? [])
        let registries=course.manifest.toolboxRegistry.map{[$0]} ?? available.filter{URL(fileURLWithPath:$0).lastPathComponent=="工具注册表.json"}
        guard registries.count<=1 else{throw ReaderError.course("课程中存在多个工具注册表")}
        guard let registry=registries.first else{return .init(cards:[],bindings:[],documentKinds:[:])}
        struct Registry:Decodable{let schemaVersion:Int;let tools:[ToolboxCard]}
        let data=try JSONDecoder().decode(Registry.self,from:Data(contentsOf:CoursePath.file(registry,in:course.root)))
        guard data.schemaVersion==1,Set(data.tools.map(\.id)).count==data.tools.count else{throw ReaderError.invalidIndex}
        var cards:[ToolboxCard]=[]
        for var item in data.tools {
            guard let document=course.documents.first(where:{$0.path==item.card}) else{throw ReaderError.course("工具卡原文未纳入课程："+item.card)}
            item.body=try block(source:document.source,heading:item.cardHeading)
            item.summary=item.body.components(separatedBy:"\n").first(where:{$0.hasPrefix("> 一句话：") || $0.hasPrefix("**一句话**：")}).map{$0.replacingOccurrences(of:"> 一句话：",with:"").replacingOccurrences(of:"**一句话**：",with:"")} ?? ""
            cards.append(item)
        }
        struct Bindings:Decodable{let items:[ToolboxBinding]}
        var bindings:[ToolboxBinding]=[]
        for path in available where (course.manifest.toolboxBindings.map{path.hasPrefix($0+"/")} ?? path.contains("/工具绑定/")) && path.hasSuffix(".json") {
            bindings += try JSONDecoder().decode(Bindings.self,from:Data(contentsOf:CoursePath.file(path,in:course.root))).items
        }
        guard bindings.allSatisfy({row in row.tools.allSatisfy{key in cards.contains{$0.id==key}} && course.documents.contains{$0.path==row.file && $0.kind == .exercise}}) else{throw ReaderError.course("工具绑定引用了不存在的工具或练习")}
        return .init(cards:cards,bindings:bindings,documentKinds:Dictionary(uniqueKeysWithValues:course.documents.map{($0.path,$0.kind)}))
    }
    public static func block(source:String,heading:String)throws->String {
        var active=false,fence:String?,result:[String]=[]
        for line in source.components(separatedBy:"\n") {
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker=String(trimmed.prefix(3))
                if fence==marker{fence=nil}else if fence==nil{fence=marker}
            }
            if fence==nil && line.hasPrefix("## ") {
                if active{break}
                active=String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces)==heading
                continue
            }
            if active{result.append(line)}
        }
        guard active else{throw ReaderError.course("工具卡标题不存在："+heading)}
        return result.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public static func resolve(_ href:String,from path:String)->String? {
        guard let decoded=href.removingPercentEncoding,!decoded.contains(":") else{return nil}
        let parts=decoded.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
        if parts[0].isEmpty{return path+(parts.count>1 ? "#"+parts[1]:"")}
        var segments=decoded.hasPrefix("/") ? []:path.split(separator:"/").dropLast().map(String.init)
        for part in parts[0].split(separator:"/") {
            if part==".."{guard !segments.isEmpty else{return nil};segments.removeLast()}
            else if part != "."{segments.append(String(part))}
        }
        let resolved=segments.joined(separator:"/")
        guard CoursePath.valid(resolved) else{return nil}
        return resolved+(parts.count>1 ? "#"+parts[1]:"")
    }
}
