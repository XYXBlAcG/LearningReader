import SwiftUI
import LearningCore
import PracticeCore

struct HomeCockpitLayout: View {
    let dashboard: HomeDashboard
    let actions: HomeActions
    let issue: String?
    let onAssistantTask: (AssistantTaskDestination) -> Void
    let weekly: WeeklyPracticeRows?
    let date: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 3) {
                Text("今天")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(date, format: .dateTime.month().day().weekday(.wide))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(AppTheme.homeInk)
            continueCard
            if hasSchedule && !dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        schedule.frame(minWidth: 320)
                        actionsPanel.frame(minWidth: 295)
                    }
                    stacked
                }
            } else {
                stacked
            }
            if let issue {
                Text(issue).font(.caption).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasSchedule: Bool {
        dashboard.reviewAction != nil || dashboard.review.englishDue > 0 || !dashboard.chapters.isEmpty || weekly != nil
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 24) {
            if hasSchedule { schedule }
            actionsPanel
        }
    }

    private var actionsPanel: some View {
        HomeActionPanel(onOpen: actions.onDestination, onTask: onAssistantTask)
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("今日安排").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) {
                if let id = dashboard.reviewAction {
                    CatalogRow(title: dashboard.sessionCurrent == nil ? "今日复习" : "继续复习",
                               subtitle: "\(dashboard.due.count) 项待复习", symbol: "star",
                               tint: AppTheme.review, action: { actions.onReview(id) })
                }
                if dashboard.review.englishDue > 0 {
                    CatalogRow(title: "英语复习", subtitle: "\(dashboard.review.englishDue) 个词条到期",
                               symbol: HomeDestination.englishReview.symbol, tint: AppTheme.review,
                               action: { actions.onDestination(.englishReview) })
                }
                if !dashboard.chapters.isEmpty { chaptersGroup }
                weekly
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    private var continueCard: some View {
        Button(action: dashboard.hasCourse ? actions.onContinue : actions.onCourses) {
            VStack(alignment: .leading, spacing: 16) {
                Label(dashboard.hasCourse ? "继续学习" : "添加课程", systemImage: "book")
                    .font(.subheadline.weight(.semibold))
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(dashboard.hasCourse ? (dashboard.currentDocumentTitle ?? "打开课程") : "开始学习")
                            .font(.title2.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let course = dashboard.currentDocumentCourse {
                            Text(course).font(.subheadline).foregroundStyle(AppTheme.homeInk.opacity(0.77))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: dashboard.hasCourse ? "arrow.right" : "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(AppTheme.accent.opacity(0.18), in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(AppTheme.homeInk)
            .background {
                let shape = RoundedRectangle(cornerRadius: 28)
                shape.fill(.regularMaterial)
                shape.fill(LinearGradient(colors: [AppTheme.accent.opacity(0.24), AppTheme.accent.opacity(0.06)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .contentShape(RoundedRectangle(cornerRadius: 28))
        }
        .buttonStyle(CatalogPressStyle())
        .accessibilityElement(children: .combine)
    }

    private var chaptersGroup: some View {
        DisclosureGroup("待回顾章节 · \(dashboard.chapters.count) 项") {
            ForEach(dashboard.chapters) { item in
                CatalogRow(title: item.source.title, subtitle: item.due.formatted(date: .abbreviated, time: .omitted),
                           symbol: "clock.arrow.circlepath", tint: AppTheme.assistant, action: { actions.onChapter(item) })
            }
        }
        .font(.subheadline)
    }
}

enum HomeDestination: String, Identifiable, CaseIterable {
    case assistant, courses, records, tools, english, englishReview, classroom, materials, glossary, toolbox

    var id: Self { self }

    static func shortcuts(_ raw: String?) -> [Self] {
        guard let raw else { return [.assistant, .englishReview, .records, .tools] }
        var seen = Set<Self>()
        return raw.split(separator: ",").compactMap { Self(rawValue: String($0)) }.filter { seen.insert($0).inserted }
    }

    static func courseTools(hasGlossary: Bool, hasToolbox: Bool) -> [Self] {
        [.glossary, .toolbox].filter { $0 == .glossary ? hasGlossary : hasToolbox }
    }

    var title: String {
        switch self {
        case .assistant: "助手"
        case .courses: "课程仓库"
        case .records: "学习记录"
        case .tools: "更多工具"
        case .english: "英语试卷"
        case .englishReview: "英语复习"
        case .classroom: "课堂"
        case .materials: "本地资料"
        case .glossary: "课程术语库"
        case .toolbox: "解题工具箱"
        }
    }

    var tint: Color {
        switch self {
        case .assistant: AppTheme.assistant
        case .courses: AppTheme.accent
        case .records: AppTheme.classroom
        default: AppTheme.neutral
        }
    }

    var symbol: String {
        switch self {
        case .assistant: "sparkles"
        case .courses: "books.vertical"
        case .records: "clock.arrow.circlepath"
        case .tools: "square.grid.2x2"
        case .english: "doc.text"
        case .englishReview: "rectangle.stack"
        case .classroom: "pencil.and.list.clipboard"
        case .materials: "folder"
        case .glossary: "text.book.closed"
        case .toolbox: "rectangle.stack"
        }
    }
}

struct HomeToolsView: View {
    let hasGlossary: Bool
    let hasToolbox: Bool
    let onOpen: (HomeDestination) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("学习") { buttons([.english, .classroom, .materials]) }
                let tools = HomeDestination.courseTools(hasGlossary: hasGlossary, hasToolbox: hasToolbox)
                if !tools.isEmpty {
                    Section("当前课程") { buttons(tools) }
                }
            }
            .navigationTitle("更多工具")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func buttons(_ destinations: [HomeDestination]) -> some View {
        ForEach(destinations) { destination in
            Button(destination.title, systemImage: destination.symbol) { onOpen(destination) }
        }
    }
}
