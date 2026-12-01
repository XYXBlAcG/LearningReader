import Foundation

public enum ReviewConfidence:Int,CaseIterable,Identifiable,Sendable {
    case forgotten=1,uncertain=2,remembered=3
    public var id:Int {rawValue}
    public func title(for subject:PracticeSubject)->String {
        switch self {
        case .forgotten:subject == .english ? "不认识" : "不会"
        case .uncertain:"模糊"
        case .remembered:subject == .english ? "认识" : "掌握"
        }
    }
    public var title:String {title(for: .general)}
}
