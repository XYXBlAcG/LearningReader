import SwiftUI
import LearningCore
import PracticeCore

struct HomeCockpitLayout: View {
    let dashboard: HomeDashboard
    let actions: HomeActions
    let now: Date
    let issue: String?
    var onAssistantTask: (AssistantTaskDestination) -> Void = { _ in }

    @State private var showChapters = false
    @State private var showReading = false

    private struct Tile: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let action: () -> Void
    }

    private var tiles: [Tile] {
        var values: [Tile] = [
            Tile(id: "search", title: "搜索", subtitle: "全局搜索", symbol: "magnifyingglass", tint: AppTheme.accent, action: actions.onSearch),
            Tile(id: "mistakes", title: "错题本", subtitle: "待复习", symbol: "exclamationmark.circle", tint: AppTheme.review, action: { actions.onPractice(2) }),
            Tile(id: "favorites", title: "收藏", subtitle: "已标记", symbol: "star", tint: AppTheme.favorite, action: { actions.onPractice(1) })
        ]
        if actions.hasGlossary {
            values.append(Tile(id: "glossary", title: "术语库", subtitle: "术语释义", symbol: "text.book.closed", tint: AppTheme.accent, action: actions.onGlossary))
        }
        values.append(contentsOf: [
            Tile(id: "pdf", title: "PDF", subtitle: "本地文件", symbol: "doc.richtext", tint: AppTheme.localFile, action: actions.onPDF),
            Tile(id: "classroom", title: "课堂", subtitle: "AI 整理", symbol: "pencil.and.list.clipboard", tint: AppTheme.classroom, action: actions.onClassroom),
            Tile(id: "courses", title: "课程仓库", subtitle: "切换课程", symbol: "books.vertical", tint: AppTheme.neutral, action: actions.onCourses)
        ])
        return values
    }

    var body: some View {
        LazyVStack(spacing: 14) {
            header
            continueCard
            reviewBlock
            HomeAssistantCard(onAsk: { actions.onAskAI?() }, onAgent: actions.onAgent, onTask: onAssistantTask)
            quickGrid
            chaptersGroup
            readingGroup
            if let issue {
                Text(issue).font(.caption).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("今天")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text(now, format: .dateTime.month().day().weekday(.wide))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                HomeStatusPill(title: "\(dashboard.due.count) 待复习", symbol: "star", tint: AppTheme.review)
                HomeStatusPill(title: "\(dashboard.reviewed) 已完成", symbol: "checkmark.circle", tint: AppTheme.accent)
            }
        }
        .padding(.top, 2)
    }

    private var continueCard: some View {
        Button(action: dashboard.hasCourse ? actions.onContinue : actions.onCourses) {
            HStack(spacing: 14) {
                Image(systemName: dashboard.currentDocumentTitle == nil || !dashboard.hasCourse ? "books.vertical" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(dashboard.hasCourse ? "继续学习" : "开始学习")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(dashboard.hasCourse ? (dashboard.currentDocumentTitle ?? "打开最近课程") : "添加或选择课程")
                        .font(.headline)
                        .lineLimit(1)
                    if let subtitle = dashboard.currentDocumentCourse {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(18)
            .background(
                LinearGradient(colors: [AppTheme.accent.opacity(0.32), AppTheme.accent.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: AppTheme.accent.opacity(0.12), radius: 14, y: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(CatalogPressStyle())
    }

    @ViewBuilder private var reviewBlock: some View {
        if dashboard.reviewAction != nil || !dashboard.due.isEmpty {
            reviewCard
        }
    }

    private var reviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CatalogIcon(symbol: "star.fill", tint: AppTheme.review, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("今日复习").font(.headline)
                    Text(reviewSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("\(dashboard.due.count)")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.review)
            }
            if let id = dashboard.reviewAction {
                Button {
                    actions.onReview(id)
                } label: {
                    Text(dashboard.sessionCurrent == nil ? "开始本轮" : "继续本轮")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.review)
                .controlSize(.large)
            }
            if !dashboard.due.isEmpty {
                HStack(spacing: 8) {
                    HomeStatusPill(title: "\(dashboard.dueQuestions) 道题", symbol: "questionmark.circle", tint: AppTheme.review)
                    HomeStatusPill(title: "\(dashboard.dueKnowledge) 个知识点", symbol: "lightbulb", tint: AppTheme.assistant)
                    Spacer(minLength: 0)
                }
            }
            priorityRows
        }
        .padding(18)
        .catalogCard()
    }

    @ViewBuilder private var priorityRows: some View {
        let topic = dashboard.insight.next
        let concept = dashboard.insight.nextConcept
        if topic != nil || concept != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("优先复习").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if let topic, let item = dashboard.candidate(topic) {
                    CatalogRow(title: item.title, subtitle: "到期 \(topic.due) · 薄弱 \(topic.weak) · \(topic.evidenceCount) 次证据", symbol: "arrow.up.right", tint: AppTheme.review, action: { actions.onReview(item.id) })
                }
                if let concept, let item = dashboard.conceptCandidate(concept) {
                    CatalogRow(title: concept.title, subtitle: "概念 · \(concept.reviewCount) 次复习 · \(concept.evidenceCount) 次证据", symbol: "lightbulb", tint: AppTheme.assistant, action: { actions.onReview(item.id) })
                }
            }
            .padding(.top, 4)
        }
    }

    private var reviewSummary: String {
        dashboard.sessionCurrent == nil ? "\(dashboard.due.count) 项到期，先回忆再看答案" : "继续本轮，共 \(dashboard.due.count) 项到期"
    }

    private var quickGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
            ForEach(tiles) { tile in
                CatalogActionTile(title: tile.title, subtitle: tile.subtitle, symbol: tile.symbol, tint: tile.tint, action: tile.action)
            }
        }
    }

    private var chaptersGroup: some View {
        HomeCollapsibleGroup(
            title: "待回顾章节",
            symbol: "clock.arrow.circlepath",
            tint: AppTheme.assistant,
            summary: dashboard.chapters.isEmpty ? "暂无安排" : "\(dashboard.chapters.count) 项",
            expanded: $showChapters
        ) {
            VStack(spacing: 8) {
                if dashboard.chapters.isEmpty {
                    HomeEmptyLine(text: "在阅读页菜单加入章节回顾", symbol: "calendar.badge.plus")
                } else {
                    ForEach(dashboard.chapters) { item in
                        CatalogRow(title: item.source.title, subtitle: item.due.formatted(date: .abbreviated, time: .omitted), symbol: "clock.arrow.circlepath", tint: AppTheme.assistant, action: { actions.onChapter(item) })
                    }
                }
            }
        }
    }

    private var readingGroup: some View {
        HomeCollapsibleGroup(
            title: "当日阅读",
            symbol: "clock",
            tint: AppTheme.neutral,
            summary: dashboard.openedToday.isEmpty ? "今天还没有阅读" : "\(dashboard.openedToday.count) 篇",
            expanded: $showReading
        ) {
            VStack(spacing: 8) {
                if dashboard.openedToday.isEmpty {
                    HomeEmptyLine(text: "打开课程后自动记录", symbol: "book.closed")
                } else {
                    ForEach(dashboard.openedToday) { event in
                        CatalogRow(title: event.source.title, subtitle: event.date.formatted(date: .omitted, time: .shortened), symbol: "book.closed", tint: AppTheme.neutral, action: { actions.onOpen(event.source) })
                    }
                }
            }
        }
    }
}
