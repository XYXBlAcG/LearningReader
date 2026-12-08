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
    let goal: LearningGoal
    let onGoal: () -> Void
    let onHide: (String, String) -> Void
    let canResumeVocabulary: Bool
    let recommendations: [StudyRecommendation]
    let recommendationMinutes: Int?
    let onFocus: () -> Void
    let onRecommendation: (StudyRecommendation) -> Void
    let onRecommendationMinutes: (Int?) -> Void
    let onRefreshRecommendations: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            if visibility.shows("focus") {
                focusTile.homeHideAction { onHide("focus", "专注") }
            }
            if visibility.shows("goal") {
                goalCard.homeHideAction { onHide("goal", "学习目标") }
            }
            if visibility.shows("recommendations"), !recommendations.isEmpty {
                recommendationCard
            }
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
        scheduleShowsReview || scheduleShowsEnglish || !visibleChapters.isEmpty || weekly != nil
    }

    private var showsReview: Bool { dashboard.reviewAction != nil && visibility.shows("review") }
    private var showsEnglish: Bool {
        (dashboard.review.englishDue > 0 || canResumeVocabulary) && visibility.shows("english")
    }
    private var scheduleShowsReview: Bool { showsReview && !(visibility.shows("continue") && visibility.resume == .review) }
    private var scheduleShowsEnglish: Bool { showsEnglish && !(visibility.shows("continue") && visibility.resume == .vocabulary) }
    private var visibleChapters: [ChapterReview] {
        dashboard.chapters.filter { visibility.shows("chapter:" + $0.id.uuidString) }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 24) {
            if hasSchedule { schedule }
            actionsPanel
        }
    }

    private var actionsPanel: some View {
        HomeActionPanel(onOpen: actions.onDestination, onTask: onAssistantTask,
                        preference: Binding(get: { visibility.preference }, set: { visibility.preference = $0 }),
                        hidden: visibility.hidden, hide: onHide, restore: visibility.restore)
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("今日安排").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) {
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
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
            }
        }
    }

    private var continueCard: some View {
        let resume = visibility.resume
        let review = resume == .review && showsReview
        let english = resume == .vocabulary && showsEnglish
        let ready = dashboard.hasCourse || review || english
        let title = english ? "继续背词" : review ? "继续复习" : (dashboard.hasCourse ? "继续学习" : "添加课程")
        let detail = english ? "英语词卡" : review ? "题目复习" : (dashboard.currentDocumentTitle ?? "开始学习")
        return Button {
            if english { actions.onDestination(.englishContinue) }
            else if review, let id = dashboard.reviewAction { actions.onReview(id) }
            else if dashboard.hasCourse { actions.onContinue() }
            else { actions.onCourses() }
        } label: {
            VStack(alignment: .leading, spacing: 16) {
                Label(title, systemImage: english ? "rectangle.stack" : review ? "star" : "book")
                    .font(.subheadline.weight(.semibold))
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(detail)
                            .font(.title2.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        if !english, !review, let course = dashboard.currentDocumentCourse {
                            Text(course).font(.subheadline).foregroundStyle(AppTheme.homeInk.opacity(0.77))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: ready ? "arrow.right" : "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(AppTheme.accent.opacity(0.18), in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(AppTheme.homeInk)
            .background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.16), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 26))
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
            .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
            }
        }
        .buttonStyle(CatalogPressStyle())
    }

    @ViewBuilder private var goalCard: some View {
        if goal.isSet {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    CatalogIcon(symbol: "target", tint: AppTheme.accent, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("今日目标").font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.homeInk)
                            if goalComplete {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.accent)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        Text(goalComplete ? "全部达成，保持节奏" : "已完成 \(completedGoalCount) / \(activeGoalCount) 项")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("调整", action: onGoal)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.accent)
                }
                if goal.focusMinutes > 0 {
                    goalRow("专注", symbol: "timer", value: focusSummary?.todayMinutes ?? 0,
                            target: goal.focusMinutes, unit: "分钟", tint: AppTheme.assistant)
                }
                if goal.reviews > 0 {
                    goalRow("复习", symbol: "star", value: dashboard.review.reviewedToday,
                            target: goal.reviews, unit: "题", tint: AppTheme.review)
                }
                if goal.words > 0 {
                    goalRow("新词", symbol: "rectangle.stack", value: dashboard.review.wordsToday,
                            target: goal.words, unit: "词", tint: AppTheme.classroom)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(goalComplete ? AppTheme.accent.opacity(0.08) : AppTheme.homeSurface,
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(goalComplete ? AppTheme.accent.opacity(0.25) : AppTheme.homeBorder, lineWidth: 1)
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.16), value: goalComplete)
        } else {
            Button(action: onGoal) {
                HStack(spacing: 12) {
                    CatalogIcon(symbol: "target", tint: AppTheme.accent, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("设定每日学习目标").font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.homeInk)
                        Text("专注、复习与新词，任选其一").font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text("设置").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.quaternary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 22))
            }
            .buttonStyle(CatalogPressStyle())
            .accessibilityElement(children: .combine)
        }
    }

    private var activeGoalCount: Int {
        (goal.focusMinutes > 0 ? 1 : 0) + (goal.reviews > 0 ? 1 : 0) + (goal.words > 0 ? 1 : 0)
    }

    private var completedGoalCount: Int {
        (goal.focusMinutes > 0 && (focusSummary?.todayMinutes ?? 0) >= goal.focusMinutes ? 1 : 0)
        + (goal.reviews > 0 && dashboard.review.reviewedToday >= goal.reviews ? 1 : 0)
        + (goal.words > 0 && dashboard.review.wordsToday >= goal.words ? 1 : 0)
    }

    private var goalComplete: Bool { goal.isSet && completedGoalCount == activeGoalCount }

    private func goalRow(_ title: String, symbol: String, value: Int, target: Int,
                         unit: String, tint: Color) -> some View {
        let fraction = min(1, Double(value) / Double(max(1, target)))
        let done = value >= target
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 18)
                Text(title).font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.homeInk)
                Spacer(minLength: 8)
                Text("\(value) / \(target) \(unit)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(done ? tint : .secondary)
                    .contentTransition(.numericText())
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule().fill(tint.gradient)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 6)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.12), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value) \(unit)，目标 \(target) \(unit)")
        .accessibilityValue(done ? "已达成" : "未达成")
    }

    private var recommendationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("现在可以做什么").font(.headline).accessibilityAddTraits(.isHeader)
                    .homeHideAction { onHide("recommendations", "现在可以做什么") }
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
                .homeHideAction { onHide(main.id, main.title) }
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
                .homeHideAction { onHide(recommendation.id, recommendation.title) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppTheme.homeBorder, lineWidth: 1)
        }
    }

    private var chaptersGroup: some View {
        DisclosureGroup("待回顾章节 · \(visibleChapters.count) 项") {
            ForEach(visibleChapters) { item in
                CatalogRow(title: item.source.title, subtitle: item.due.formatted(date: .abbreviated, time: .omitted),
                           symbol: "clock.arrow.circlepath", tint: AppTheme.assistant, action: { actions.onChapter(item) })
                    .homeHideAction { onHide("chapter:" + item.id.uuidString, item.source.title) }
            }
        }
        .font(.subheadline)
    }
}

enum HomeDestination: String, Identifiable, CaseIterable {
    case assistant, courses, records, tools, english, englishReview, englishContinue, classroom, materials, glossary, toolbox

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
            Button(destination.title, systemImage: destination.symbol) { onOpen(destination) }
        }
    }
}
