import SwiftUI

struct FormulaSummary:View {
    let source:String
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric private var size=15.0
    private static let cache=NSCache<NSString,UIImage>()
    var body:some View {
        let regex=try! NSRegularExpression(pattern:#"\$([^$\n]+)\$"#)
        let text=source as NSString
        let matches=regex.matches(in:source,range:NSRange(location:0,length:text.length))
        let content:Text={
            var result=Text(""),offset=0
            for match in matches {
                result=result+Text(text.substring(with:NSRange(location:offset,length:match.range.location-offset)))
                let formula=text.substring(with:match.range(at:1))
                let key="\(scheme):\(size):\(formula)" as NSString
                let rendered=Self.cache.object(forKey:key) ?? TeXFormulaRenderer.image(latex:formula,fontSize:size,block:false,textColor:scheme == .dark ? .white:.black)
                if let rendered{Self.cache.setObject(rendered,forKey:key);result=result+Text(Image(uiImage:rendered)).baselineOffset(-3)}else{result=result+Text(formula)}
                offset=match.range.location+match.range.length
            }
            return result+Text(text.substring(from:offset))
        }()
        content
    }
}

struct FormulaNavigationTitle:ViewModifier {
    let source:String
    func body(content:Content)->some View {
        content.navigationTitle(source).navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.principal){FormulaSummary(source:source).font(.headline).lineLimit(1)}}
    }
}
