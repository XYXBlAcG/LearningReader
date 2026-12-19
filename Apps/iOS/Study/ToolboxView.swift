import SwiftUI
import LearningCore

@MainActor struct ToolboxView:View {
    let snapshot:CourseSnapshot
    let courseID:String
    let onOpen:(ReaderDocumentTarget)->Void
    var filterIDs:Set<String>?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var catalog:CourseToolbox?
    @State private var issue:String?
    @State private var query=""
    @State private var subject=""
    @State private var tier=""
    @State private var family=""
    @State private var presets=false
    @State private var favoritesOnly=false
    @State private var favorites:Set<String>=[]
    @State private var recent=""
    @State private var selection:[String]=[]
    init(snapshot:CourseSnapshot,courseID:String,onOpen:@escaping(ReaderDocumentTarget)->Void,filterIDs:Set<String>?=nil){
        self.snapshot=snapshot;self.courseID=courseID;self.onOpen=onOpen;self.filterIDs=filterIDs
        _catalog=State(initialValue:ToolboxCatalogCache.shared.value(for:snapshot))
        _favorites=State(initialValue:Set(UserDefaults.standard.stringArray(forKey:"toolbox:"+courseID+":favorites") ?? []))
        _recent=State(initialValue:UserDefaults.standard.string(forKey:"toolbox:"+courseID+":recent") ?? "")
    }
    private var storageKey:String{"toolbox:"+courseID}
    private var visible:[ToolboxCard] {
        (catalog?.cards ?? []).filter{card in
            (filterIDs==nil || filterIDs!.contains(card.id)) && (presets || card.status=="ready") && (subject.isEmpty || card.subject==subject) && (tier.isEmpty || card.tier==tier) && (family.isEmpty || card.family==family) && (!favoritesOnly || favorites.contains(card.id)) && (query.isEmpty || [card.name,card.id,card.summary,card.body].contains{$0.localizedCaseInsensitiveContains(query)})
        }
    }
    var body:some View {
        NavigationStack(path:$selection) {
            ScrollView {
                if let catalog {
                    VStack(alignment:.leading,spacing:16){
                        if let card=catalog.cards.first(where:{$0.id==recent}){Button{selection.append(card.id)}label:{Label("继续阅读："+card.name,systemImage:"book")}.buttonStyle(.bordered)}
                        HStack {
                            Menu("筛选",systemImage:"line.3.horizontal.decrease") {
                                Picker("学科",selection:$subject){Text("全部学科").tag("");ForEach(Array(Set(catalog.cards.map(\.subject))).sorted(),id:\.self){Text($0).tag($0)}}
                                Picker("档位",selection:$tier){Text("全部档位").tag("");Text("A 必背核心").tag("A");Text("B 扩展").tag("B")}
                                Picker("工具家族",selection:$family){Text("全部家族").tag("");ForEach(Array(Set(catalog.cards.map(\.family))).sorted(),id:\.self){family in Text(family+"："+(catalog.cards.first{$0.family==family}?.name ?? "")).tag(family)}}
                                Toggle("显示未学预置卡",systemImage:presets ? "rectangle.stack.fill":"rectangle.stack",isOn:$presets)
                                Toggle("只看收藏",systemImage:favoritesOnly ? "star.fill":"star",isOn:$favoritesOnly)
                            }
                            Spacer();Text("\(visible.count) 张卡片").font(.caption).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:290),spacing:16)],spacing:16){
                            ForEach(visible){card in
                                Button{selection.append(card.id)}label:{
                                    VStack(alignment:.leading,spacing:12){
                                        HStack{Text(card.subject).foregroundStyle(card.subject=="微积分" ? AppTheme.accentText : AppTheme.classroom);Spacer();if favorites.contains(card.id){Image(systemName:"star.fill").foregroundStyle(AppTheme.favorite)}}.font(.caption)
                                        FormulaSummary(source:card.name).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                                        Text(card.id+" "+(card.status=="preset" ? "未学预置":card.tier=="A" ? "必背核心":"扩展")).font(.caption).foregroundStyle(.secondary)
                                        FormulaSummary(source:card.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                                    }.frame(maxWidth:.infinity,minHeight:145,alignment:.topLeading).padding(18).background(AppTheme.surface,in:RoundedRectangle(cornerRadius:StudyAppearance.radiusSecondaryCard,style:.continuous))
                                }.buttonStyle(.plain)
                            }
                        }
                        if visible.isEmpty{ContentUnavailableView("没有匹配的工具卡",systemImage:"rectangle.stack",description:Text("检查搜索或筛选条件；没有工具库的课程可继续正常阅读。"))}
                    }.padding()
                }else if let issue{ContentUnavailableView("工具库无法读取",systemImage:"exclamationmark.triangle",description:Text(issue))}else{VStack(spacing:16){HStack{Label("筛选",systemImage:"line.3.horizontal.decrease");Spacer();Text("正在读取")}.foregroundStyle(.secondary).frame(height:36);LazyVGrid(columns:[GridItem(.adaptive(minimum:290),spacing:16)],spacing:16){ForEach(0..<6,id:\.self){_ in RoundedRectangle(cornerRadius:StudyAppearance.radiusSecondaryCard).fill(.quaternary).frame(height:181)}}}.padding()}
            }.background(AppTheme.pageBackground)
            .overlay{if catalog==nil && issue==nil{ProgressView("正在读取工具卡…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:StudyAppearance.radiusNested))}}
            .presentationBackground(AppTheme.pageBackground)
            .navigationTitle("解题工具箱")
            .searchable(text:$query,prompt:"搜索名称、工具 ID 或内容")
            .navigationDestination(for:String.self){id in
                if let catalog,let card=catalog.cards.first(where:{$0.id==id}) {
                    ToolboxDetail(card:card,catalog:catalog,courseID:courseID,favorite:favorites.contains(id),onFavorite:{
                        if favorites.contains(id){favorites.remove(id)}else{favorites.insert(id)}
                        UserDefaults.standard.set(Array(favorites),forKey:storageKey+":favorites")
                    },onCard:{selection.append($0)},onOpen:{dismiss();onOpen($0)})
                }
            }
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            .task(id:snapshot.id){
                favorites=Set(UserDefaults.standard.stringArray(forKey:storageKey+":favorites") ?? [])
                recent=UserDefaults.standard.string(forKey:storageKey+":recent") ?? ""
                do{let loaded=try await ToolboxCatalogCache.shared.catalog(snapshot);try Task.checkCancellation();catalog=loaded}catch is CancellationError{}catch{issue=error.localizedDescription}
            }
            .onChange(of:selection){_,value in if let id=value.last{recent=id;UserDefaults.standard.set(id,forKey:storageKey+":recent")}}
        }
    }
}

struct ToolboxDetail:View {
    let card:ToolboxCard
    let catalog:CourseToolbox
    let courseID:String
    let favorite:Bool
    let onFavorite:()->Void
    let onCard:(String)->Void
    let onOpen:(ReaderDocumentTarget)->Void
    @State private var issue:String?
    @State private var heading:MarkdownScrollTarget?
    @State private var exercises=false
    @State private var training=false
    private var key:String{"toolbox:"+courseID+":"+card.id+":position"}
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack{Text(card.id+" "+card.subject).font(.caption).foregroundStyle(.secondary);Spacer();Button(favorite ? "取消收藏":"收藏",systemImage:favorite ? "star.fill":"star",action:onFavorite).labelStyle(.iconOnly).accessibilityValue(favorite ? "已收藏":"未收藏")}.padding()
            MarkdownContentView(markdown:card.body,initialPosition:UserDefaults.standard.double(forKey:key),onPosition:{UserDefaults.standard.set($0,forKey:key)},onIssue:{issue=$0},onLink:{url in
                let raw=url.absoluteString.replacingOccurrences(of:"zhixu-tool-link:",with:"")
                guard let resolved=CourseToolbox.resolve(raw,from:card.card) else{return}
                let pieces=resolved.split(separator:"#",maxSplits:1).map(String.init)
                let anchor=pieces.count>1 ? pieces[1]:""
                if let linked=catalog.cards.first(where:{$0.card==pieces[0] && $0.anchor==anchor}){onCard(linked.id)}
                else if let kind=catalog.documentKinds[pieces[0]]{onOpen(.init(kind:kind,path:pieces[0],anchor:anchor))}else{issue="链接目标未纳入当前课程"}
            },linkBase:card.card,scrollHeading:heading)
            HStack {
                if card.status=="ready"{Button("回忆训练",systemImage:"rectangle.on.rectangle"){training=true}.buttonStyle(CompactPrimaryButtonStyle())}
                Spacer(minLength:16)
                Button("关联练习（\(catalog.bindings.filter{$0.tools.contains(card.id)}.count)）",systemImage:"list.bullet.rectangle"){exercises=true}.buttonStyle(.bordered)
            }.controlSize(.regular).padding(.horizontal).padding(.vertical,10)
            if let issue{Text(issue).foregroundStyle(AppTheme.dangerText).font(.caption).padding()}
        }
        .modifier(FormulaNavigationTitle(source:card.name))
        .toolbar{ToolbarItem(placement:.primaryAction){Menu("关联与导航",systemImage:"ellipsis.circle"){
            Menu("本卡目录",systemImage:"list.bullet"){
                ForEach(card.body.components(separatedBy:"\n").filter{$0.hasPrefix("### ") || $0.hasPrefix("**")}.compactMap{line->String? in
                    if line.hasPrefix("### "){return String(line.dropFirst(4))}
                    return line.components(separatedBy:"**").dropFirst().first
                },id:\.self){title in Button(title,systemImage:"text.alignleft"){heading=MarkdownScrollTarget(title:title)}}
            }
            Button("查看原文",systemImage:"doc.text.magnifyingglass"){onOpen(.init(kind:.note,path:card.card,anchor:card.anchor))}
            if let index=catalog.cards.firstIndex(where:{$0.id==card.id}) {
                if index>0{Button("上一张",systemImage:"chevron.left"){onCard(catalog.cards[index-1].id)}}
                if index+1<catalog.cards.count{Button("下一张",systemImage:"chevron.right"){onCard(catalog.cards[index+1].id)}}
            }
            ForEach(catalog.cards.filter{$0.id != card.id && card.body.range(of:"(?<![A-Z0-9-])"+NSRegularExpression.escapedPattern(for:$0.id)+"(?![A-Z0-9-])",options:.regularExpression) != nil}){related in Button{onCard(related.id)}label:{Label{FormulaSummary(source:related.id+" "+related.name)}icon:{Image(systemName:"link")}}}
            ForEach(Array(catalog.bindings.filter{$0.tools.contains(card.id)}.enumerated()),id:\.offset){_,row in Button((row.primary==card.id ? "主工具：":"次工具：")+row.title,systemImage:"list.bullet.rectangle"){onOpen(.init(kind:.exercise,path:row.file,anchor:row.link))}}
        }}}
        .sheet(isPresented:$training){ToolboxTrainingView(card:card,courseID:courseID)}
        .sheet(isPresented:$exercises){NavigationStack{List{ForEach(Array(catalog.bindings.filter{$0.tools.contains(card.id)}.enumerated()),id:\.offset){_,row in Button((row.primary==card.id ? "主工具：":"次工具：")+row.title){exercises=false;onOpen(.init(kind:.exercise,path:row.file,anchor:row.link))}}}.navigationTitle("关联练习").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){exercises=false}}}}}
        .id(card.id)
    }
}
