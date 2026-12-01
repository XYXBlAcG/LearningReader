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
    let focusSummary: FocusSummary?
    let recommendations: [StudyRecommendation]
    let recommendationMinutes: Int?
    let recommendationBored: Bool
    let onFocus: () -> Void
    let onRecommendation: (StudyRecommendation) -> Void
    let onRecommendationMinutes: (Int?) -> Void
    let onRefreshRecommendations: () -> Void
    let onBoredRecommendations: () -> Void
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
            focusTile
            recommendationCard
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

    private var focusTile: some View {
        Button(action: onFocus) {
            HStack(spacing: 12) {
                CatalogIcon(symbol: "timer", tint: AppTheme.assistant, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(focusSummary?.hasActive == true ? "继续专注" : "开始专注")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.homeInk)
                    Text(focusSummary?.subtitle ?? "25 分钟沉浸学习，减少切换")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.quaternary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .catalogCard(radius: 22)
        }
        .buttonStyle(CatalogPressStyle())
    }

    private var recommendationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("现在可以做什么").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("换一批", systemImage: "arrow.triangle.2.circlepath") { onRefreshRecommendations() }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
            }
            HStack(spacing: 6) {
                ForEach([(5, "5 分钟"), (15, "15 分钟"), (30, "30 分钟")] as [(Int, String)], id: \.0) { minutes, title in
                    Button(title) { onRecommendationMinutes(minutes) }
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(recommendationMinutes == minutes ? AppTheme.accent : Color.primary.opacity(0.05),
                                    in: Capsule())
                        .foregroundStyle(recommendationMinutes == minutes ? .white : Color.secondary)
                        .buttonStyle(.plain)
                }
                Button("不限") { onRecommendationMinutes(nil) }
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(recommendationMinutes == nil ? AppTheme.accent : Color.primary.opacity(0.05), in: Capsule())
                    .foregroundStyle(recommendationMinutes == nil ? .white : Color.secondary)
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
                Button("随便看看", systemImage: "shuffle") { onBoredRecommendations() }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(recommendationBored ? AppTheme.assistant : .secondary)
            }
            if let main = recommendations.first {
                Button { onRecommendation(main) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(main.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                Text("\(main.minutes) 分钟")
                                    .font(.caption2)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(AppTheme.accent.opacity(0.12), in: Capsule())
                                    .foregroundStyle(AppTheme.accent)
                            }
                            Text(main.reason).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.top, 2)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(CatalogPressStyle())
            } else {
                Text("暂时没有可推荐的内容。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(recommendations.dropFirst().prefix(2))) { recommendation in
                Button { onRecommendation(recommendation) } label: {
                    HStack(spacing: 10) {
                        Text(recommendation.title).font(.caption).lineLimit(1)
                        Text(recommendation.reason).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(recommendation.minutes) 分钟").font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .catalogCard(radius: 24)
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
