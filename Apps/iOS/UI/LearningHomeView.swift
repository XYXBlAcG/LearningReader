import SwiftUI
import UIKit
import LearningCore
import PracticeCore

struct LearningHomeView:View {
    @ObservedObject var model:ReaderModel
    @ObservedObject var reader:ReaderController
    @ObservedObject var journal:LearningJournal
    @ObservedObject var layout:HomeLayoutStore
    @EnvironmentObject private var practice:PracticeWorkspace
    let onContinue:()->Void
    let onReview:(UUID)->Void
    let onOpen:(LearningLocation)->Void
    let onSettings:()->Void
    let onCourses:()->Void
    let onClassroom:()->Void
    let onSearch:()->Void
    let onPractice:(Int)->Void
    let onPDF:()->Void
    var onAskAI:((HomeAIContext?)->Void)?=nil
    @State private var now=Date()
    @State private var chapter:ChapterReview?
    @State private var askAI=false
    @Environment(\.scenePhase) private var scenePhase
    private var day:DateInterval {Calendar.current.dateInterval(of:.day,for:now) ?? DateInterval(start:now,duration:86_400)}
    private var due:[PracticeItem] {
        guard day.end>now else{return []}
        return practice.items.filter{$0.scheduled && $0.card.due<day.end}.sorted{$0.card.due<$1.card.due}
    }
    private var reviewed:Int {practice.items.flatMap(\.reviews).filter{($0.date>=day.start && $0.date<day.end)}.count}
    private var insight:LearningInsight {.make(items:practice.items,now:now)}
    private func insightCandidate(_ topic:LearningInsight.Topic)->PracticeItem? {
        let due=practice.items.filter{$0.scheduled && $0.card.due<day.end}
        return due.first{$0.source?.path==topic.path && $0.source?.courseID==topic.courseID} ?? due.first ?? practice.items.first{$0.source?.path==topic.path && $0.source?.courseID==topic.courseID}
    }
    private func conceptCandidate(_ concept:LearningInsight.Concept)->PracticeItem? {
        practice.items.first{$0.kind=="knowledge" && (($0.title.isEmpty ? String($0.question.prefix(40)):$0.title).trimmingCharacters(in:.whitespacesAndNewlines).lowercased()==concept.id)}
    }
    private func openAI() {
        if let onAskAI { onAskAI(currentContext) } else { askAI=true }
    }
    private var currentContext:HomeAIContext? {
        guard let state=reader.state,state.hasDocument,let kind=state.documentKind,let snapshot=model.snapshot,let document=snapshot.course.documents.first(where:{$0.kind.rawValue==kind && $0.path==state.path}) else{return nil}
        return HomeAIContext(title:state.title,document:document.source)
    }
    var body:some View {
        ScrollView {
            LazyVStack(spacing:16) {
                hero
                quickActions
                ForEach(layout.visibleModules){module in moduleCard(module)}
                if let issue=journal.issue {Text(issue).foregroundStyle(.red).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,4)}
            }
            .padding(.horizontal,16)
            .padding(.top,8)
            .padding(.bottom,110)
            .frame(maxWidth:720)
            .frame(maxWidth:.infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.pageBackground)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar{ToolbarItem(placement:.primaryAction){Button("设置",systemImage:"gearshape",action:onSettings)}}
        .onChange(of:scenePhase){_,phase in if phase == .active {now=Date()}}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)){_ in now=Date()}
        .sheet(item:$chapter){item in ChapterReviewEditor(source:item.source,existing:item,journal:journal,onRead:{onOpen(item.source)})}
        .fullScreenCover(isPresented:$askAI){HomeAIView(context:currentContext)}
    }
    private var hero: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("今天")
                .font(.system(size:34,weight:.bold,design:.rounded))
            Text(now, format:.dateTime.month().day().weekday(.wide))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing:8) {
                homeStat("\(due.count) 项待复习", symbol:"star", tint:.orange)
                homeStat("\(reviewed) 项已完成", symbol:"checkmark.circle", tint:AppTheme.accent)
            }
            if let state=reader.state,state.hasDocument {
                CatalogRow(title:state.title, subtitle:"继续阅读", symbol:"play.fill", tint:AppTheme.accent, action:onContinue)
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(20)
        .background(alignment:.topLeading) {
            Circle()
                .fill(AppTheme.accent.opacity(0.16))
                .frame(width:200,height:200)
                .blur(radius:50)
                .offset(x:-70,y:-90)
                .allowsHitTesting(false)
        }
        .catalogCard(radius:30)
        .catalogReveal()
    }
    private var quickActions:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:2),spacing:12) {
            CatalogActionTile(title:"搜索",subtitle:"全局搜索",symbol:"magnifyingglass",tint:AppTheme.accent,action:onSearch)
            CatalogActionTile(title:"错题本",subtitle:"待复习",symbol:"exclamationmark.circle",tint:.orange,action:{onPractice(2)})
            CatalogActionTile(title:"问 AI",subtitle:"新对话",symbol:"sparkles",tint:.purple,action:{openAI()})
            CatalogActionTile(title:"PDF",subtitle:"本地文件",symbol:"doc.richtext",tint:.red,action:onPDF)
        }
        .catalogReveal()
    }
    @ViewBuilder private var insightCard:some View {
        if insight.dueCount>0 || insight.weakCount>0 || !insight.concepts.isEmpty || insight.next?.reviewed==0 {
            CatalogCard(title:"学习证据",icon:"chart.bar",subtitle:"\(insight.dueCount) 到期 · \(insight.weakCount) 薄弱 · \(insight.concepts.count) 概念",tint:.orange) {
                if let next=insight.next,let candidate=insightCandidate(next),insight.dueCount>0 || insight.weakCount>0 || next.reviewed==0 {
                    CatalogRow(title:next.title,subtitle:"到期 \(next.due) · 薄弱 \(next.weak) · \(next.evidenceCount) 次证据",symbol:"arrow.up.right",tint:.orange,action:{onReview(candidate.id)})
                }
                if let concept=insight.nextConcept,let candidate=conceptCandidate(concept) {
                    CatalogRow(title:concept.title,subtitle:"概念 · \(concept.reviewCount) 次复习 · \(concept.evidenceCount) 次证据",symbol:"lightbulb",tint:.purple,action:{onReview(candidate.id)})
                }
            }
            .catalogReveal()
        }
    }

    @ViewBuilder private func moduleCard(_ module:HomeModule)->some View {
        switch module {
        case .evidence:insightCard
        case .classroom:
            CatalogCard(title:module.title,icon:module.symbol,subtitle:"资料与 AI 整理",tint:AppTheme.accent,accessory:AnyView(
                Button(action:onClassroom) {
                    Image(systemName:"plus.circle.fill").font(.title3).foregroundStyle(AppTheme.accent)
                }.buttonStyle(.plain).accessibilityLabel("打开课堂记录")
            )) {
                CatalogRow(title:"打开课堂记录",subtitle:"照片、PDF 与 AI 整理",symbol:"arrow.up.right",action:onClassroom)
            }
            .catalogReveal()
        case .askAI:
            CatalogCard(title:module.title,icon:module.symbol,subtitle:"新对话",tint:.purple) {
                CatalogRow(title:"打开问 AI",subtitle:"基于当前阅读提问",symbol:"arrow.up.right",tint:.purple,action:{openAI()})
            }
            .catalogReveal()
        default:
            CatalogCard(title:module.title,icon:module.symbol,subtitle:moduleSubtitle(module),tint:moduleTint(module)) {
                moduleContent(module)
            }
            .catalogReveal()
        }
    }
    @ViewBuilder private func moduleContent(_ module:HomeModule)->some View {
        switch module {
        case .evidence, .classroom, .askAI:
            EmptyView()
        case .continueLearning:
            continueContent
        case .review:
            reviewContent
        case .chapters:
            chaptersContent
        case .dailyReading:
            dailyReadingContent
        }
    }
    @ViewBuilder private var continueContent:some View {
        if let state=reader.state,state.hasDocument {
            CatalogRow(title:state.title,subtitle:model.selected?.title,symbol:"play.fill",action:onContinue)
        } else if let course=model.selected {
            CatalogRow(title:"继续“\(course.title)”",subtitle:"打开最近课程",symbol:"play.fill",action:onContinue)
        } else {
            CatalogRow(title:"选择课程内容",subtitle:"添加或切换课程",symbol:"books.vertical",action:onCourses)
        }
    }
    @ViewBuilder private var reviewContent:some View {
        let items=due
        let questions=items.filter{$0.kind=="question"}.count
        if !items.isEmpty {
            HStack(spacing:8) {
                homeStat("\(questions) 题目",symbol:"questionmark.circle",tint:.orange)
                homeStat("\(items.count-questions) 知识点",symbol:"lightbulb",tint:.purple)
            }
        }
        if let current=practice.session?.current {
            CatalogRow(title:"继续本轮",subtitle:items.isEmpty ? nil : "到期 \(items.count) 项",symbol:"play.fill",action:{onReview(current)})
        } else if let first=items.first {
            CatalogRow(title:"开始今日复习",subtitle:"到期 \(items.count) 项",symbol:"play.fill",action:{onReview(first.id)})
        } else {
            Label("今日没有到期复习",systemImage:"checkmark.circle.fill").foregroundStyle(.secondary)
        }
        if reviewed>0 {Text("今日已完成 \(reviewed) 项").font(.caption).foregroundStyle(.secondary)}
    }
    @ViewBuilder private var chaptersContent:some View {
        let items=journal.archive.chapters.filter{$0.due<day.end}.sorted{$0.due<$1.due}
        if items.isEmpty {
            Label("暂无待回顾章节",systemImage:"checkmark.circle").foregroundStyle(.secondary)
        } else {
            ForEach(items){item in
                CatalogRow(title:item.source.title,subtitle:item.due.formatted(date:.abbreviated,time:.omitted),symbol:"clock.arrow.circlepath",tint:.purple,action:{chapter=item})
            }
        }
    }
    @ViewBuilder private var dailyReadingContent:some View {
        let events=journal.archive.uniqueOpened(on:day)
        if events.isEmpty {
            Label("今天还没有阅读记录",systemImage:"book.closed").foregroundStyle(.secondary)
        } else {
            ForEach(events){event in
                CatalogRow(title:event.source.title,subtitle:event.date.formatted(date:.omitted,time:.shortened),symbol:"book.closed",tint:.teal,action:{onOpen(event.source)})
            }
        }
    }
    private func homeStat(_ title:String,symbol:String,tint:Color)->some View {
        Label(title,systemImage:symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal,10)
            .padding(.vertical,6)
            .background(tint.opacity(0.11),in:Capsule())
    }
    private func moduleSubtitle(_ module:HomeModule)->String {
        switch module {
        case .evidence:return "到期与薄弱知识"
        case .continueLearning:return "最近阅读"
        case .review:return "到期与复习"
        case .chapters:return "章节回顾"
        case .dailyReading:return "今天读过"
        case .classroom:return "资料与 AI 整理"
        case .askAI:return "新对话"
        }
    }
    private func moduleTint(_ module:HomeModule)->Color {
        switch module {
        case .evidence:return .orange
        case .classroom:return AppTheme.accent
        case .askAI:return .purple
        case .continueLearning:return .blue
        case .review:return .orange
        case .chapters:return .purple
        case .dailyReading:return .teal
        }
    }
}

struct ChapterReviewEditor:View {
    let source:LearningLocation
    var existing:ChapterReview?
    @ObservedObject var journal:LearningJournal
    let onRead:()->Void
    @State private var date:Date
    @Environment(\.dismiss) private var dismiss
    init(source:LearningLocation,existing:ChapterReview?=nil,journal:LearningJournal,onRead:@escaping()->Void){self.source=source;self.existing=existing;self.journal=journal;self.onRead=onRead;_date=State(initialValue:existing?.due ?? Date())}
    var body: some View {
        NavigationStack{Form{
            Section{Text(source.title);DatePicker("回顾日期",selection:$date,displayedComponents:.date)}
            Section("回顾建议"){Text("回忆核心定义与适用条件");Text("梳理关键证明");Text("独立完成一道代表题");Button("打开原文"){dismiss();onRead()}}
            if let existing {Section{Button("已完成章节回顾"){journal.complete(existing.id);if journal.issue==nil {dismiss()}}}}
            if let issue=journal.issue {Text(issue).foregroundStyle(.red)}
        }.navigationTitle("章节回顾").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}};ToolbarItem(placement:.confirmationAction){Button("保存安排"){journal.schedule(source,date:date);if journal.issue==nil {dismiss()}}}}}
    }
}
