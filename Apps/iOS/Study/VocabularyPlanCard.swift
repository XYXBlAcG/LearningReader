import SwiftUI
import LearningCore
import PracticeCore

struct VocabularyPlanCard: View {
    enum Plan { case review, fresh, all }

    let recalls: [RecallExercise]
    var onEmpty: (() -> Void)?
    var onStart: (([RecallExercise]) -> Void)?

    @EnvironmentObject private var practice: PracticeWorkspace
    @State private var plan: Plan = .review
    @State private var studying = false
    @State private var pending: [RecallExercise] = []
    @State private var confirmsReplacement = false

    private var deck: EnglishVocabularyDeck {
        EnglishVocabularyDeck(recalls: recalls, items: practice.items, settings: practice.englishSettings)
    }

    var body: some View {
        let deck = deck
        let suspended = practice.englishSession.flatMap { $0.current == nil ? nil : $0 }
        VStack(alignment: .leading, spacing: 12) {
            header(deck)
            if recalls.isEmpty {
                empty
            } else if let suspended {
                suspendedRow(suspended)
            } else if selections(deck).allSatisfy({ $0.value.isEmpty }) {
                Label("今天已完成，明天见", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
            } else {
                Picker("本轮范围", selection: $plan) {
                    ForEach([Plan.review, .fresh, .all], id: \.self) { option in
                        Text(label(option, deck: deck)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .onAppear { normalize(deck) }
                Button {
                    begin(selection(plan, deck: deck))
                } label: {
                    Text("开始 · \(selection(plan, deck: deck).count) 词")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
            }
            if let issue = practice.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
        }
        .fullScreenCover(isPresented: $studying) { EnglishVocabularySession() }
        .confirmationDialog("开始另一轮背词？", isPresented: $confirmsReplacement, titleVisibility: .visible) {
            Button("开始新一轮") {
                let selection = pending
                pending = []
                start(selection)
            }
            Button("取消", role: .cancel) { pending = [] }
        } message: {
            Text("将结束当前轮次，已完成词条的复习记录会保留。")
        }
    }

    private func header(_ deck: EnglishVocabularyDeck) -> some View {
        HStack(spacing: 12) {
            CatalogIcon(symbol: "rectangle.stack.fill", tint: AppTheme.accent, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("英语词卡").font(.subheadline.weight(.semibold))
                Text(statsLine(deck))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            Spacer(minLength: 0)
        }
    }

    private var empty: some View {
        HStack(spacing: 8) {
            Text("还没有可背的词").font(.subheadline).foregroundStyle(.secondary)
            if let onEmpty {
                Button("导入词库") { onEmpty() }.font(.subheadline)
            }
        }
    }

    private func suspendedRow(_ session: ReviewSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("还剩 \(session.remainingCount) 词").font(.subheadline)
                Spacer(minLength: 0)
                Button("继续本轮") { studying = true }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.accent)
            }
            Button("重新选择范围") {
                let deck = deck
                pending = selection(plan, deck: deck)
                if !pending.isEmpty { confirmsReplacement = true }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func statsLine(_ deck: EnglishVocabularyDeck) -> String {
        var parts = ["到期 \(deck.due.count)", "新词 \(deck.fresh.count)"]
        let now = Date()
        let studied = deck.cards.count { EnglishReviewPolicy.studiedOnDay($0, now: now) }
        if studied > 0 { parts.append("今日已学 \(studied)") }
        let streak = EnglishReviewPolicy.dailyStreak(items: deck.cards, now: now)
        if streak > 1 { parts.append("连续 \(streak) 天") }
        return parts.joined(separator: " · ")
    }

    private func selections(_ deck: EnglishVocabularyDeck) -> [Plan: [RecallExercise]] {
        [.review: deck.suggestedDue, .fresh: deck.fresh, .all: deck.suggestedDue + deck.fresh]
    }

    private func selection(_ option: Plan, deck: EnglishVocabularyDeck) -> [RecallExercise] {
        selections(deck)[option] ?? []
    }

    private func label(_ option: Plan, deck: EnglishVocabularyDeck) -> String {
        switch option {
        case .review: "复习 \(selection(.review, deck: deck).count)"
        case .fresh: "新词 \(selection(.fresh, deck: deck).count)"
        case .all: "全部 \(selection(.all, deck: deck).count)"
        }
    }

    private func normalize(_ deck: EnglishVocabularyDeck) {
        if selection(plan, deck: deck).isEmpty {
            if !selection(.review, deck: deck).isEmpty { plan = .review }
            else if !selection(.fresh, deck: deck).isEmpty { plan = .fresh }
            else { plan = .all }
        }
    }

    private func begin(_ selection: [RecallExercise]) {
        guard !selection.isEmpty else { return }
        if practice.englishSession?.current != nil {
            pending = selection
            confirmsReplacement = true
        } else {
            start(selection)
        }
    }

    private func start(_ selection: [RecallExercise]) {
        guard !selection.isEmpty else { return }
        if let onStart {
            onStart(selection)
        } else {
            practice.beginVocabulary(selection)
            if practice.issue == nil, practice.englishSession?.current != nil { studying = true }
        }
    }
}
