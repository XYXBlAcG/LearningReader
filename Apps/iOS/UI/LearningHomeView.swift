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
    private var currentContext:HomeAIContext? {
        guard let state=reader.state,state.hasDocument,let kind=state.documentKind,let snapshot=model.snapshot,let document=snapshot.course.documents.first(where:{$0.kind.rawValue==kind && $0.path==state.path}) else{return nil}
        return HomeAIContext(title:state.title,document:document.source)
    }
    var body:some View {
        ScrollView {
            LazyVStack(spacing:16) {
                ForEach(layout.visibleModules){module in moduleCard(module)}
                if let issue=journal.issue {Text(issue).foregroundStyle(.red).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,4)}
            }
            .padding(.horizontal,16)
            .padding(.top,6)
            .padding(.bottom,24)
            .frame(maxWidth:720)
            .frame(maxWidth:.infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.clear)
        .navigationTitle("今天")
        .toolbar{ToolbarItem(placement:.primaryAction){Button("设置",systemImage:"gearshape",action:onSettings)}}
        .onChange(of:scenePhase){_,phase in if phase == .active {now=Date()}}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)){_ in now=Date()}
        .sheet(item:$chapter){item in ChapterReviewEditor(source:item.source,existing:item,journal:journal,onRead:{onOpen(item.source)})}
        .fullScreenCover(isPresented:$askAI){HomeAIView(context:currentContext)}
    }
    @ViewBuilder private func moduleCard(_ module:HomeModule)->some View {
        switch module {
        case .askAI:
            Button { askAI=true } label: { cardBody(module) }
                .buttonStyle(.plain)
        case .classroom:
            Button(action:onClassroom) { cardBody(module) }
                .buttonStyle(.plain)
        default:
            cardBody(module)
        }
    }
    private func cardBody(_ module:HomeModule)->some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                Image(systemName:module.symbol)
                    .font(.system(size:15,weight:.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width:32,height:32)
                    .background(AppTheme.accent.opacity(0.12),in:Circle())
                Text(module.title).font(.headline)
                Spacer(minLength:0)
            }
            moduleContent(module)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(18)
        .zhixuCard()
    }
    @ViewBuilder private func moduleContent(_ module:HomeModule)->some View {
        switch module {
        case .classroom:
            promptRow("新建课堂记录",symbol:"plus.circle.fill")
        case .askAI:
            promptRow("输入问题",symbol:"arrow.up.right.circle.fill")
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
            actionRow(state.title,subtitle:model.selected?.title,symbol:"play.circle.fill",action:onContinue)
        } else if let course=model.selected {
            actionRow("继续“\(course.title)”",symbol:"play.circle.fill",action:onContinue)
        } else {
            actionRow("选择课程内容",symbol:"chevron.right",action:onCourses)
        }
    }
    @ViewBuilder private var reviewContent:some View {
        let items=due
        let questions=items.filter{$0.kind=="question"}.count
        if !items.isEmpty {
            HStack(spacing:10) {
                metric("\(questions)","题目")
                metric("\(items.count-questions)","知识点")
            }
        }
        if let current=practice.session?.current {
            actionRow("继续本轮",subtitle:items.isEmpty ? nil : "到期 \(items.count) 项",symbol:"play.circle.fill"){onReview(current)}
        } else if let first=items.first {
            actionRow("开始今日复习",subtitle:"到期 \(items.count) 项",symbol:"play.circle.fill"){onReview(first.id)}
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
                actionRow(item.source.title,subtitle:item.due.formatted(date:.abbreviated,time:.omitted),symbol:"chevron.right"){chapter=item}
            }
        }
    }
    @ViewBuilder private var dailyReadingContent:some View {
        let events=journal.archive.uniqueOpened(on:day)
        if events.isEmpty {
            Label("今天还没有阅读记录",systemImage:"book.closed").foregroundStyle(.secondary)
        } else {
            ForEach(events){event in
                actionRow(event.source.title,subtitle:event.date.formatted(date:.omitted,time:.shortened),symbol:"chevron.right"){onOpen(event.source)}
            }
        }
    }
    private func metric(_ value:String,_ title:String)->some View {
        VStack(spacing:3) {
            Text(value).font(.title3.bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth:.infinity)
        .padding(.vertical,10)
        .background(Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:16,style:.continuous))
    }
    private func promptRow(_ title:String,symbol:String)->some View {
        HStack(spacing:12) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength:0)
            Image(systemName:symbol).font(.title2).foregroundStyle(AppTheme.accent)
        }
        .padding(14)
        .background(Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:20,style:.continuous))
        .contentShape(RoundedRectangle(cornerRadius:20,style:.continuous))
    }
    private func actionRow(_ title:String,subtitle:String?=nil,symbol:String,action:@escaping()->Void)->some View {
        Button(action:action) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                    if let subtitle,!subtitle.isEmpty {Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                }
                Spacer(minLength:0)
                Image(systemName:symbol).font(.title3).foregroundStyle(AppTheme.accent)
            }
            .padding(14)
            .background(Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:20,style:.continuous))
            .contentShape(RoundedRectangle(cornerRadius:20,style:.continuous))
        }
        .buttonStyle(.plain)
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
