import Foundation

public enum EnglishPaperOrganization: String, Codable, CaseIterable, Sendable {
    case byKind, independent, sharedReading

    public var title: String {
        switch self {
        case .byKind: "按题型分块"
        case .independent: "每题独立"
        case .sharedReading: "共用一套阅读"
        }
    }

    public var detail: String {
        switch self {
        case .byKind: "同一题型放在一组，阅读题按材料分组。"
        case .independent: "题目彼此独立，不共享阅读材料。"
        case .sharedReading: "所有题目围绕同一篇阅读材料展开。"
        }
    }

    public var instruction: String {
        switch self {
        case .byKind:
            "按题型组织 section：同一题型的题目放在同一 section；阅读开放题按材料分组；不同 section 不共享材料。"
        case .independent:
            "题目彼此独立：每个 section 不引用共享阅读材料，materialID 省略；阅读开放题只在自己的 section 内提供短材料。"
        case .sharedReading:
            "所有题目必须归属于同一套阅读：创建一个 material，所有含题目的 section 都引用同一个 materialID，题干和答案围绕这篇材料；不要生成与这篇阅读无关的独立题。"
        }
    }
}
