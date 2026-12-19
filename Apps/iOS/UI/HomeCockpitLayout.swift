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
    let visibility: HomeVisibility
    let todoActive: [LearningTodoTask]
    let todoDone: Int
    let todoReadOnly: Bool
    let onTodoToggle: (UUID) -> Void
    let onTodoOpen: (LearningTodoTask) -> Void
    let onTodoAdd: () -> Void
    let onTodoEditor: () -> Void
    let onHide: (String, String) -> Void
    let canResumeVocabulary: Bool
    let recommendations: [StudyRecommendation]
    let recommendationMinutes: Int?
    let onFocus: () -> Void
    let onStartFocus: (Int) -> Void
    let onRecommendation: (StudyRecommendation) -> Void
    let onRecommendationMinutes: (Int?) -> Void
    let onRefreshRecommendations: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("focusDailyGoalMinutes") private var focusDailyGoalMinutes = 45
    @State private var chaptersExpanded = false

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
            if visibility.shows("continue") {
                continueCard.homeHideAction { onHide("continue", "继续学习") }
            }
            if visibility.shows("focus"), focusSummary?.hasActive == true {
                focusTile.homeHideAction { onHide("focus", "专注") }
            }
            if visibility.shows("goal") || hasSchedule {
                todayCard
            }
            if visibility.shows("recommendations") {
                recommendationCard
            }
            actionsPanel
            if let issue {
                Text(issue).font(.caption).foregroundStyle(AppTheme.dangerText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasSchedule: Bool {
        scheduleShowsReview || scheduleShowsEnglish || !visibleChapters.isEmpty || weekly != nil
    }

    private var showsReview: Bool { dashboard.reviewAction != nil && visibility.shows("review") }
    private var showsEnglish: Bool {
        (dashboard.review.englishDue > 0 || canResumeVocabulary) && visibility.shows("english")
    }
    private var scheduleShowsReview: Bool { showsReview && !(visibility.shows("continue") && visibility.resume == .review) }
    private var scheduleShowsEnglish: Bool { showsEnglish && !(visibility.shows("continue") && visibility.resume == .vocabulary) }
    private var visibleChapters: [ChapterReview] {
        dashboard.chapters.filter { visibility.shows($0.homeHideKey) && visibility.shows($0.legacyHomeHideKey) }
    }

    private var actionsPanel: some View {
        HomeActionPanel(onOpen: actions.onDestination, onTask: onAssistantTask,
                        preference: Binding(get: { visibility.preference }, set: { visibility.preference = $0 }),
                        hidden: visibility.hidden, hide: onHide, restore: visibility.restore)
    }

    @ViewBuilder private var scheduleRows: some View {
        if scheduleShowsReview, let id = dashboard.reviewAction {
            CatalogRow(title: dashboard.sessionCurrent == nil ? "今日复习" : "继续复习",
                       subtitle: "\(dashboard.due.count) 项待复习", symbol: "star",
                       tint: AppTheme.review, action: { actions.onReview(id) })
                .homeHideAction { onHide("review", "题目复习") }
        }
        if scheduleShowsEnglish {
            CatalogRow(title: canResumeVocabulary ? "继续背词" : "英语复习",
                       subtitle: canResumeVocabulary ? nil : "\(dashboard.review.englishDue) 个词条到期",
                       symbol: HomeDestination.englishReview.symbol, tint: AppTheme.review,
                       action: { actions.onDestination(.englishContinue) })
                .homeHideAction { onHide("english", "英语复习") }
        }
        if !visibleChapters.isEmpty { chaptersGroup }
        weekly
    }

    private var continueTitle: String {
        let resume = visibility.resume
        if resume == .vocabulary, showsEnglish { return "继续背词" }
        if resume == .review, showsReview { return "继续做题" }
        return dashboard.hasCourse ? "继续学习" : "添加课程"
    }

    private var continueSymbol: String {
        let resume = visibility.resume
        if resume == .vocabulary, showsEnglish { return "rectangle.stack" }
        if resume == .review, showsReview { return "star" }
        return "book"
    }

    private var continueDetail: String {
        let resume = visibility.resume
        if resume == .vocabulary, showsEnglish { return "英语词卡" }
        if resume == .review, showsReview { return "题目复习" }
        return dashboard.currentDocumentTitle ?? "开始学习"
    }

    private var continueReady: Bool {
        dashboard.hasCourse || showsReview || showsEnglish
    }

    private func continueAction() {
        let resume = visibility.resume
        if resume == .vocabulary, showsEnglish { actions.onDestination(.englishContinue) }
        else if resume == .review, showsReview, let id = dashboard.reviewAction { actions.onReview(id) }
        else if dashboard.hasCourse { actions.onContinue() }
        else { actions.onCourses() }
    }

    private var dailyGoalMinutes: Int { max(1, focusDailyGoalMinutes) }

    private var todayProgress: Double {
        let minutes = focusSummary?.todayMinutes ?? 0
        return min(1, max(0, Double(minutes) / Double(dailyGoalMinutes)))
    }

    private func dailyProgressRow(_ summary: FocusSummary) -> some View {
        let goal = dailyGoalMinutes
        let progress = todayProgress
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("今日已学 \(summary.todayMinutes) 分钟")
                Spacer(minLength: 8)
                Text("目标 \(goal) 分钟")
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(AppTheme.homeInk.opacity(0.68))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppTheme.accent.opacity(0.14))
                    Capsule()
                        .fill(AppTheme.primaryFill)
                        .frame(width: geometry.size.width * progress)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日已学 \(summary.todayMinutes) 分钟，目标 \(goal) 分钟")
    }

    private var continueCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: continueAction) {
                VStack(alignment: .leading, spacing: 16) {
                    Label(continueTitle, systemImage: continueSymbol)
                        .font(.subheadline.weight(.semibold))
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(continueDetail)
                                .font(.title2.weight(.bold))
                                .fixedSize(horizontal: false, vertical: true)
                            if !(visibility.resume == .vocabulary && showsEnglish),
                               !(visibility.resume == .review && showsReview),
                               let course = dashboard.currentDocumentCourse {
                                Text(course).font(.subheadline).foregroundStyle(AppTheme.homeInk.opacity(0.77))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: continueReady ? "arrow.right" : "plus")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(AppTheme.accent.opacity(0.18), in: Circle())
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(CatalogPressStyle())
            .foregroundStyle(AppTheme.homeInk)
            .accessibilityElement(children: .combine)
            if let focusSummary {
                dailyProgressRow(focusSummary)
            }
            if visibility.shows("focus"), continueReady, focusSummary?.hasActive != true {
                Divider()
                Menu {
                    ForEach([15, 25, 45], id: \.self) { minutes in
                        Button("\(minutes) 分钟") {
                            continueAction()
                            onStartFocus(minutes)
                        }
                    }
                } label: {
                    Label("顺便开始专注", systemImage: "timer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentText)
                }
                .accessibilityHint("打开当前学习内容并开始在应用内计时")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous)
                    .fill(AppTheme.accentSurface)
                if todayProgress > 0 {
                    GeometryReader { geometry in
                        LinearGradient(colors: [AppTheme.accent.opacity(0.24),
                                                AppTheme.accent.opacity(0.09),
                                                .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: geometry.size.width * todayProgress,
                                   height: geometry.size.height)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: todayProgress)
        }
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous)
                .strokeBorder(AppTheme.accentText.opacity(0.12), lineWidth: 1)
        }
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
            .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous)
                    .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
            }
        }
        .buttonStyle(CatalogPressStyle())
    }

    @ViewBuilder private var todayCard: some View {
        let total = todoActive.count + todoDone
        let showsGoal = visibility.shows("goal")
        let scheduleCount = [scheduleShowsReview, scheduleShowsEnglish, !visibleChapters.isEmpty, weekly != nil].filter { $0 }.count
        let summary = todaySubtitle(total: total, showsGoal: showsGoal, scheduleCount: scheduleCount)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checklist")
                    .font(.body)
                    .foregroundStyle(AppTheme.accentText)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("今天要做").font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.homeInk)
                        if showsGoal, total > 0, todoActive.isEmpty {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentText)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }
                Spacer(minLength: 8)
                if showsGoal {
                    HStack(spacing: 0) {
                        Button(action: onTodoAdd) {
                            Image(systemName: "plus")
                                .font(.body.weight(.medium))
                                .foregroundStyle(todoReadOnly ? Color.secondary : AppTheme.accentText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(todoReadOnly)
                        .accessibilityLabel("添加任务")
                        Button(action: onTodoEditor) {
                            Image(systemName: "pencil")
                                .font(.body)
                                .foregroundStyle(AppTheme.accentText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("管理今日清单")
                    }
                }
            }
            if showsGoal {
                if total == 0 {
                    Text("写下今天想做的事，做完再勾掉")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.homeInk)
                } else if todoActive.isEmpty {
                    Text("清单完成了，保持节奏")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.homeInk)
                } else {
                    ForEach(Array(todoActive.prefix(3))) { task in
                        HStack(spacing: 10) {
                            Button { onTodoToggle(task.id) } label: {
                                Image(systemName: "circle")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentText)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(todoReadOnly)
                            .accessibilityLabel("完成 \(task.title)")
                            .accessibilityValue(task.repeatsDaily ? "每天重复" : "")
                            Button {
                                if task.link != nil { onTodoOpen(task) } else { onTodoToggle(task.id) }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(task.title).font(.subheadline)
                                        .foregroundStyle(AppTheme.homeInk)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    if task.link != nil {
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .accessibilityLabel("打开关联内容")
                                    }
                                    if task.repeatsDaily {
                                        Text("每天")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(todoReadOnly && task.link == nil)
                        }
                    }
                    if todoReadOnly {
                        Text("今日清单为只读，已停止写入以保护原文件。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 42)
                    }
                }
            }
            if hasSchedule {
                if showsGoal && hasSchedule { Divider() }
                VStack(alignment: .leading, spacing: 2) { scheduleRows }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous)
                .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.16), value: todoActive.isEmpty)
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.12), value: todoDone)
        .sensoryFeedback(.selection, trigger: todoDone)
    }

    private func todaySubtitle(total: Int, showsGoal: Bool, scheduleCount: Int) -> String {
        if showsGoal {
            if total > 0 {
                return todoActive.isEmpty ? "清单全部完成" : "清单还有 \(todoActive.count) 项"
            }
            if scheduleCount > 0 { return "\(scheduleCount) 项学习安排" }
            return "今天还没有安排"
        }
        return scheduleCount > 0 ? "\(scheduleCount) 项学习安排" : ""
    }

    private var recommendationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text(recommendationMinutes.map { "还有 \($0) 分钟？" } ?? "现在可以做什么")
                    .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .homeHideAction { onHide("recommendations", "现在可以做什么") }
                Spacer(minLength: 8)
                Button { onRefreshRecommendations() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.accentText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("换一批")
            }
            HStack(spacing: 6) {
                ForEach([(5, "5 分钟"), (15, "15 分钟"), (30, "30 分钟")] as [(Int, String)], id: \.0) { minutes, title in
                    Button(title) { onRecommendationMinutes(minutes) }
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(recommendationMinutes == minutes ? AppTheme.accentSurface : Color.primary.opacity(0.05),
                                    in: Capsule())
                        .foregroundStyle(recommendationMinutes == minutes ? AppTheme.accentText : Color.secondary)
                        .buttonStyle(.plain)
                }
                Button("不限") { onRecommendationMinutes(nil) }
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(recommendationMinutes == nil ? AppTheme.accentSurface : Color.primary.opacity(0.05), in: Capsule())
                    .foregroundStyle(recommendationMinutes == nil ? AppTheme.accentText : Color.secondary)
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            if recommendations.isEmpty {
                Text("这个时长内暂时没有合适的任务，换个时长再试试。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let main = recommendations.first {
                Button { onRecommendation(main) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(main.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text("\(main.reason)，\(main.minutes) 分钟")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentText)
                            .padding(.top, 2)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                            .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
                    }
                }
                .buttonStyle(CatalogPressStyle())
                .homeHideAction { onHide(main.id, main.title) }
            }
            ForEach(Array(recommendations.dropFirst().prefix(2))) { recommendation in
                Button { onRecommendation(recommendation) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(recommendation.title)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(recommendation.minutes) 分钟")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Text(recommendation.reason)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .homeHideAction { onHide(recommendation.id, recommendation.title) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous)
                .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
        }
    }

    private var chaptersGroup: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { chaptersExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    CatalogIcon(symbol: "clock.arrow.circlepath", tint: AppTheme.assistant, size: 32)
                    Text("待回顾章节")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text("\(visibleChapters.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.quaternary)
                        .rotationEffect(.degrees(chaptersExpanded ? 90 : 0))
                }
                .padding(.vertical, 4)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(CatalogPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("待回顾章节 \(visibleChapters.count) 项")
            .accessibilityValue(chaptersExpanded ? "已展开" : "已折叠")
            .accessibilityAddTraits(.isButton)
            if chaptersExpanded {
                ForEach(visibleChapters) { item in
                    CatalogRow(title: item.source.title, subtitle: item.due.formatted(date: .abbreviated, time: .omitted),
                               symbol: "clock.arrow.circlepath", tint: AppTheme.assistant, action: { actions.onChapter(item) })
                        .homeHideAction { onHide(item.homeHideKey, item.source.title) }
                }
            }
        }
    }
}

extension ChapterReview {
    var homeHideKey: String {
        "chapter:" + [source.courseID, source.kind, source.path].joined(separator: ":")
    }

    var legacyHomeHideKey: String { "chapter:" + id.uuidString }
}

enum HomeDestination: String, Identifiable, CaseIterable {    case assistant, courses, records, tools, english, englishReview, englishContinue, classroom, materials, glossary, toolbox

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
        case .englishReview: "英语词卡"
        case .englishContinue: "继续背词"
        case .classroom: "课堂"
        case .materials: "本地资料"
        case .glossary: "课程术语库"
        case .toolbox: "解题工具箱"
        }
    }

    var tint: Color {
        switch self {
        case .assistant: AppTheme.assistant
        case .courses: AppTheme.accentText
        case .records: AppTheme.classroom
        case .english, .englishReview, .englishContinue: AppTheme.favorite
        case .classroom, .glossary: AppTheme.classroom
        case .materials: AppTheme.localFile
        case .toolbox: AppTheme.assistant
        case .tools: AppTheme.neutral
        }
    }

    var symbol: String {
        switch self {
        case .assistant: "sparkles"
        case .courses: "books.vertical"
        case .records: "clock.arrow.circlepath"
        case .tools: "square.grid.2x2"
        case .english: "doc.text"
        case .englishReview, .englishContinue: "rectangle.stack"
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
                Section("学习") { buttons([.englishReview, .english, .classroom, .materials]) }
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
            Button { onOpen(destination) } label: {
                HStack(spacing: 10) {
                    Image(systemName: destination.symbol)
                        .font(.body)
                        .foregroundStyle(destination.tint)
                        .frame(width: 24)
                    Text(destination.title).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
