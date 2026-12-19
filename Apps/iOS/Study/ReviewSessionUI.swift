import SwiftUI
import UIKit
import PracticeCore

enum ReviewPalette {
    static func color(for confidence: ReviewConfidence) -> Color {
        switch confidence {
        case .forgotten: AppTheme.dangerText
        case .uncertain: AppTheme.warningText
        case .remembered: AppTheme.accentText
        }
    }

    static func symbol(for confidence: ReviewConfidence) -> String {
        switch confidence {
        case .forgotten: "xmark.circle.fill"
        case .uncertain: "questionmark.circle.fill"
        case .remembered: "checkmark.circle.fill"
        }
    }
}

struct ReviewSessionBackground: View {
    let tint: Color

    var body: some View {
        ZStack(alignment: .top) {
            AppTheme.pageBackground
            LinearGradient(colors: [tint.opacity(0.13), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 280)
                .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea()
    }
}

struct ReviewProgressHeader: View {
    let label: String
    let symbol: String
    let tint: Color
    let current: Int
    let total: Int
    var revealed = false
    var step: Int?
    var totalSteps: Int?
    var isReviewingPrevious = false

    private var fraction: Double {
        let maximum = max(1, totalSteps ?? total)
        let value = step ?? max(0, current - 1)
        return min(1, max(0, Double(value) / Double(maximum)))
    }

    private var statusText: String {
        var parts = [label]
        if revealed && !isReviewingPrevious { parts.append("已显示答案") }
        return parts.joined(separator: "，")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    Text(label)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(statusText)
                Spacer(minLength: 8)
                Text("\(min(current, max(total, 1))) / \(total)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(6, proxy.size.width * fraction))
                }
            }
            .frame(height: 4)
            .animation(.snappy(duration: 0.3), value: fraction)
        }
        .padding(.horizontal, 20)
    }
}

struct ReviewFlipCard<Front: View, Back: View>: View {
    let revealed: Bool
    let tint: Color
    let revealedHint: String
    let action: (() -> Void)?
    private let front: Front
    private let back: Back

    init(revealed: Bool, tint: Color, revealedHint: String, action: (() -> Void)?,
         @ViewBuilder front: () -> Front, @ViewBuilder back: () -> Back) {
        self.revealed = revealed
        self.tint = tint
        self.revealedHint = revealedHint
        self.action = action
        self.front = front()
        self.back = back()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            front
            if revealed {
                Rectangle()
                    .fill(StudyAppearance.separator)
                    .frame(height: 1)
                    .padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 10) {
                    Text(revealedHint)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.14), in: Capsule())
                    back
                }
                .transition(.opacity)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous)
                .fill(AppTheme.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous)
                .strokeBorder(tint.opacity(revealed ? 0.22 : 0.12), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous))
        .onTapGesture {
            guard !revealed else { return }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            action?()
        }
        .animation(.snappy(duration: 0.28), value: revealed)
    }
}

struct ReviewRevealButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            action()
        } label: {
            Text(title)
        }
        .buttonStyle(PrimaryFillButtonStyle())
    }
}

struct ReviewAssessmentPanel: View {
    let reference: QuestionAssessmentReference
    @ObservedObject var workspace: QuestionAssessmentWorkspace
    var revealed = false
    @Binding var issue: String?
    let onGrade: (QuestionAssessment.Mastery) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var startedAt = Date()
    @State private var detail = false

    private var current: QuestionAssessment? {
        guard let latest = workspace.latest(for: reference), latest.date >= startedAt else { return nil }
        return latest
    }
    private let choices: [(title: String, mastery: QuestionAssessment.Mastery, firstStep: QuestionAssessment.FirstStep)] = [
        ("独立完成", .independent, .independent),
        ("提示后完成", .developing, .prompted),
        ("仍然不会", .unable, .stuck)
    ]
    private let obstacles: [(title: String, obstacle: QuestionAssessment.Obstacle)] = [
        ("没想到方法", .method),
        ("定理不熟", .concept),
        ("计算出错", .calculation),
        ("证明不严谨", .reasoning)
    ]

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(current.map { "已标记：\(title(for: $0.mastery))" } ?? "选择掌握情况")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("详细自评") { detail = true }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accentText)
                    .buttonStyle(.plain)
                    .frame(minHeight: 32)
            }
            .padding(.horizontal, 2)
            LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                      ? [GridItem(.flexible(), spacing: 8)]
                      : Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                      spacing: 8) {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    choiceButton(choice)
                }
            }
            if let current, current.mastery != .independent {
                VStack(alignment: .leading, spacing: 6) {
                    Text("卡在哪里（选填）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)],
                              alignment: .leading, spacing: 8) {
                        ForEach(Array(obstacles.enumerated()), id: \.offset) { _, obstacle in
                            obstacleButton(obstacle)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            }
            if let current {
                Button {
                    onGrade(current.mastery)
                } label: {
                    Text("下一题")
                }
                .buttonStyle(PrimaryFillButtonStyle())
            }
        }
        .sheet(isPresented: $detail) { QuestionAssessmentView(reference: reference, workspace: workspace) }
        .animation(.snappy(duration: 0.22), value: current?.mastery)
    }

    private func choiceButton(_ choice: (title: String, mastery: QuestionAssessment.Mastery, firstStep: QuestionAssessment.FirstStep)) -> some View {
        let selected = current?.mastery == choice.mastery
        let color = color(for: choice.mastery)
        return Button {
            if choice.mastery == .independent {
                guard save(mastery: .independent, firstStep: choice.firstStep, obstacle: nil) else { return }
                onGrade(.independent)
            } else {
                let keptObstacle = current?.mastery == choice.mastery ? current?.obstacle : nil
                _ = save(mastery: choice.mastery, firstStep: choice.firstStep, obstacle: keptObstacle)
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol(for: choice.mastery))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? color : Color.secondary)
                Text(choice.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(selected ? color : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
            .background(selected ? color.opacity(0.14) : Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                    .strokeBorder(selected ? color.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(CatalogPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func obstacleButton(_ entry: (title: String, obstacle: QuestionAssessment.Obstacle)) -> some View {
        let selected = current?.obstacle == entry.obstacle
        return Button {
            guard let current else { return }
            _ = save(mastery: current.mastery, firstStep: current.firstStep,
                     obstacle: selected ? nil : entry.obstacle)
        } label: {
            Text(entry.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .background(selected ? AppTheme.accentSurface : Color.primary.opacity(0.04), in: Capsule())
                .foregroundStyle(selected ? AppTheme.accentText : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save(mastery: QuestionAssessment.Mastery, firstStep: QuestionAssessment.FirstStep?,
                      obstacle: QuestionAssessment.Obstacle?) -> Bool {
        do {
            _ = try workspace.quickSave(reference, mastery: mastery, firstStep: firstStep,
                                        obstacle: obstacle, revealed: revealed)
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    private func title(for mastery: QuestionAssessment.Mastery) -> String {
        choices.first { $0.mastery == mastery }?.title ?? mastery.title
    }

    private func color(for mastery: QuestionAssessment.Mastery) -> Color {
        switch mastery {
        case .independent: AppTheme.accentText
        case .developing: AppTheme.warningText
        case .unable: AppTheme.dangerText
        }
    }

    private func symbol(for mastery: QuestionAssessment.Mastery) -> String {
        switch mastery {
        case .independent: "checkmark.circle.fill"
        case .developing: "questionmark.circle.fill"
        case .unable: "xmark.circle.fill"
        }
    }
}

struct ReviewCompletionView<Actions: View>: View {
    let tint: Color
    let title: String
    var message: String?
    var subject = PracticeSubject.general
    var labels: [ReviewConfidence: String] = [:]
    let tally: [ReviewConfidence: Int]
    private let actions: Actions

    init(tint: Color, title: String, message: String? = nil, subject: PracticeSubject = .general,
         labels: [ReviewConfidence: String] = [:], tally: [ReviewConfidence: Int],
         @ViewBuilder actions: () -> Actions) {
        self.tint = tint
        self.title = title
        self.message = message
        self.subject = subject
        self.labels = labels
        self.tally = tally
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            ZStack {
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 108, height: 108)
                Image(systemName: "checkmark")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.title2.bold())
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if !tally.isEmpty {
                HStack(spacing: 10) {
                    ForEach(ReviewConfidence.allCases) { confidence in
                        let color = ReviewPalette.color(for: confidence)
                        VStack(spacing: 3) {
                            Text(String(tally[confidence] ?? 0))
                                .font(.title3.bold().monospacedDigit())
                                .foregroundStyle(color)
                            Text(labels[confidence] ?? confidence.title(for: subject))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
                    }
                }
                .padding(.horizontal, 4)
            }
            actions
                .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

struct ReviewSecondaryButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.accentText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
