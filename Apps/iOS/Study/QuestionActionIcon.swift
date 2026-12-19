import UIKit

enum QuestionActionIcon:String,CaseIterable {
    case tools,more,compare,copy,assessment,assessed,verify,success,error
    var symbol:String {
        switch self {
        case .tools:"wrench.and.screwdriver"
        case .more:"ellipsis"
        case .compare:"rectangle.split.1x2"
        case .copy:"doc.on.doc"
        case .assessment:"checkmark.circle"
        case .assessed:"checkmark.circle.fill"
        case .verify:"function"
        case .success:"checkmark"
        case .error:"exclamationmark.triangle"
        }
    }
    @MainActor static let browserJSON:String = {
        let configuration=UIImage.SymbolConfiguration(pointSize:14,weight:.semibold)
        let images=Dictionary(uniqueKeysWithValues:allCases.compactMap{icon -> (String,String)? in
            guard let data=UIImage(systemName:icon.symbol,withConfiguration:configuration)?.withTintColor(.black,renderingMode:.alwaysOriginal).pngData() else{return nil}
            return (icon.rawValue,"data:image/png;base64,"+data.base64EncodedString())
        })
        return String(decoding:try! JSONEncoder().encode(images),as:UTF8.self)
    }()
}
