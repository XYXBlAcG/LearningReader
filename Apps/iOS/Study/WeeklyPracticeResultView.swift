import SwiftUI
import AICore
import PracticeCore

struct WeeklyPracticeResultView: View {
    let run: WeeklyPracticeRun
    let title: String
    let assessments: QuestionAssessmentArchive
    let onOpenQuestion: (UUID) -> Void
    let onDone: () -> Void

    @EnvironmentObject private var practice: PracticeWorkspace
    @State private var added = 0
    @State private var issue: String?

    private var report: WeeklyPracticeReport { WeeklyPracticeReport(run: run, assessments: assessments) }
    private var weakEntries: [WeeklyPracticeReport.Entry] { report.weakEntries }
    private var progressEntries: [WeeklyPracticeReport.Entry] {
        report.entries.filter { $0.progress != nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                stats
                masteryCard
                if !progressEntries.isEmpty { progressCard }
                if !report.obstacleCounts.isEmpty { obstacleCard }
                if !weakEntries.isEmpty { weakCard }
                if !report.unassessedEntries.isEmpty { unassessedCard }
                if report.questionCount > 0, weakEntries.isEmpty, report.unassessedEntries.isEmpty { cleanCard }
                if report.linkedCount > 0 { linkedNote }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("试卷结果")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { onDone() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !weakEntries.isEmpty, added == 0 { bottomBar }
        }
        .alert("加入复习失败", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.title2.bold())
                    HStack(spacing: 6) {
                        Text(run.day)
                        if let finishedAt = run.finishedAt {
                            Text(finishedAt.formatted(date: .omitted, time: .shortened) + " 完成")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Label("已完成", systemImage: "checkmark.seal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppTheme.accentSurface, in: Capsule())
            }
            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var summary: String {
        guard report.questionCount > 0 else { return "这份试卷没有可回看的题目。" }
        guard report.assessedCount > 0 else {
            return "还没有记录自评。回到试卷逐题标记掌握情况，这里会给出更具体的回看建议。"
        }
        let weakText = weakEntries.isEmpty ? "没有待巩固的题" : "\(weakEntries.count) 道题待巩固"
        if report.unassessedEntries.isEmpty {
            return "已自评 \(report.assessedCount)/\(report.questionCount) 题，\(weakText)。"
        }
        return "已自评 \(report.assessedCount)/\(report.questionCount) 题，\(weakText)，还有 \(report.unassessedEntries.count) 题未自评。"
    }

    private var stats: some View {
        HStack(spacing: 8) {
            Text("作答记录")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text("\(report.attemptCount) 次")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                .strokeBorder(StudyAppearance.separator)
        }
    }

    private var masteryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("掌握分布", detail: "按最近一次自评")
            ForEach(QuestionAssessment.Mastery.allCases, id: \.self) { mastery in
                distributionRow(mastery.title,
                                count: report.masteryCount(mastery),
                                color: masteryColor(mastery))
            }
            if !report.unassessedEntries.isEmpty {
                distributionRow("尚未自评", count: report.unassessedEntries.count, color: AppTheme.neutral)
            }
        }
        .weeklyResultCard()
    }

    private func distributionRow(_ label: String, count: Int, color: Color) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.subheadline)
                Spacer()
                Text("\(count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: Double(count), total: Double(max(report.questionCount, 1)))
                .tint(color)
        }
    }

    private var obstacleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("主要卡点", detail: "按最近一次自评")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(report.obstacleCounts) { item in
                    HStack(spacing: 6) {
                        Text(item.obstacle.title)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(item.count)")
                            .fontWeight(.semibold)
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(AppTheme.warningSurface, in: Capsule())
                }
            }
        }
        .weeklyResultCard()
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("这次的变化", detail: "与来源题的上次自评对照")
                .padding(.bottom, 8)
            ForEach(Array(progressEntries.enumerated()), id: \.element.id) { offset, entry in
                if let progress = entry.progress {
                    Button {
                        onOpenQuestion(entry.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.item.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                Text(progress.headline)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(progressTint(progress.outcome))
                            }
                            Text("上次：\(progress.beforeLine)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("这次：\(progress.afterLine)")
                                .font(.caption)
                                .foregroundStyle(progressTint(progress.outcome))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if offset < progressEntries.count - 1 { Divider() }
                }
            }
        }
        .weeklyResultCard()
    }

    private func progressTint(_ outcome: PracticeProgress.Outcome) -> Color {
        switch outcome {
        case .improved: AppTheme.accentText
        case .maintained: AppTheme.classroom
        case .needsWork: AppTheme.review
        }
    }

    private var weakCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("优先回看", detail: "\(weakEntries.count) 题")
                .padding(.bottom, 8)
            ForEach(Array(weakEntries.enumerated()), id: \.element.id) { offset, entry in
                questionRow(entry, tint: masteryColor(entry.mastery), showsMastery: true)
                if offset < weakEntries.count - 1 {
                    Divider().padding(.leading, 34)
                }
            }
        }
        .weeklyResultCard()
    }

    private var unassessedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("尚未自评", detail: "\(report.unassessedEntries.count) 题")
                .padding(.bottom, 8)
            ForEach(Array(report.unassessedEntries.enumerated()), id: \.element.id) { offset, entry in
                questionRow(entry, tint: AppTheme.neutral, showsMastery: false)
                if offset < report.unassessedEntries.count - 1 {
                    Divider().padding(.leading, 34)
                }
            }
        }
        .weeklyResultCard()
    }

    private func questionRow(_ entry: WeeklyPracticeReport.Entry, tint: Color, showsMastery: Bool) -> some View {
        Button {
            onOpenQuestion(entry.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text("\(entry.index)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.item.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let kind = entry.item.mathKind {
                            Text(kind.title + "题")
                        }
                        if showsMastery, let mastery = entry.mastery {
                            Text(mastery.title)
                                .foregroundStyle(tint)
                            if let obstacle = entry.latest?.obstacle {
                                Text(obstacle.title)
                            }
                            if entry.attempts.count > 1 {
                                Text("\(entry.attempts.count) 次自评")
                            }
                        } else {
                            Text("尚未自评，回到试卷记录掌握情况")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(entry.index) 题，\(entry.item.title)")
        .accessibilityHint("返回试卷查看这道题")
    }

    private var cleanCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.accentText)
            VStack(alignment: .leading, spacing: 4) {
                Text("每道题都已有自评")
                    .font(.subheadline.weight(.semibold))
                Text("当前没有待巩固的题。可以回到试卷继续看命题理由，或直接完成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .weeklyResultCard()
    }

    private var linkedNote: some View {
        Label("另有 \(report.linkedCount) 条原题自评参与命题，可在「导出试卷与自评 Markdown」中查看。",
              systemImage: "link")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var bottomBar: some View {
        Button {
            addToReview()
        } label: {
            Label("把 \(weakEntries.count) 道待巩固题加入复习", systemImage: "plus.circle.fill")
        }
        .buttonStyle(PrimaryFillButtonStyle())
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(AppTheme.pageBackground)
    }

    private func addToReview() {
        let drafts = weakEntries.map { entry in
            let source = entry.reference?.source ?? StudySource(
                courseID: run.courseID,
                kind: "weeklyPaper",
                path: title + " " + run.day,
                anchor: entry.item.id.uuidString,
                courseKey: entry.item.source?.source.courseKey ?? run.courseID
            )
            return PracticeReviewDraft(
                title: title + " 第 \(entry.index) 题（" + entry.item.title + "）",
                question: entry.item.questionWithOptions,
                answer: entry.item.answerWithCorrect.isEmpty ? "原课程未提供参考答案。" : entry.item.answerWithCorrect,
                source: source
            )
        }
        let count = practice.scheduleForReview(drafts)
        if count > 0 {
            added = count
        } else {
            issue = practice.issue ?? "未能写入复习计划。"
        }
    }

    private func sectionTitle(_ title: String, detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func masteryColor(_ mastery: QuestionAssessment.Mastery?) -> Color {
        switch mastery {
        case .independent: AppTheme.accentText
        case .developing: AppTheme.review
        case .unable: AppTheme.dangerText
        case nil: AppTheme.neutral
        }
    }
}

private extension View {
    func weeklyResultCard() -> some View {
        padding(16)
            .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                    .strokeBorder(AppTheme.homeBorder)
                    .allowsHitTesting(false)
            }
    }
}
