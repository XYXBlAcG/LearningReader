import SwiftUI
import UIKit
import PracticeCore

enum ReviewPalette {
    static func color(for confidence: ReviewConfidence) -> Color {
        switch confidence {
        case .forgotten: .red
        case .uncertain: AppTheme.review
        case .remembered: AppTheme.accent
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
        ZStack {
            AppTheme.pageBackground
            LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.04), Color.clear],
                           startPoint: .top, endPoint: .center)
            Circle()
                .fill(tint.opacity(0.12))
                .frame(width: 420, height: 420)
                .blur(radius: 90)
                .offset(x: 150, y: -320)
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
    var detail: String?
    var step: Int?
    var totalSteps: Int?
    var isReviewingPrevious = false
    var onBack: (() -> Void)?

    private var fraction: Double {
        let maximum = max(1, totalSteps ?? total)
        let value = step ?? max(0, current - 1)
        return min(1, max(0, Double(value) / Double(maximum)))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if let onBack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(tint.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(tint)
                    .accessibilityLabel("回看上一项")
                }
                Label(label, systemImage: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(tint.opacity(0.14), in: Capsule())
                if isReviewingPrevious {
                    Label("回看", systemImage: "arrow.uturn.backward")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if revealed {
                    Label("已显示答案", systemImage: "eye")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("\(min(current, max(total, 1))) / \(total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint.gradient)
                        .frame(width: max(6, proxy.size.width * fraction))
                }
            }
            .frame(height: 6)
            .animation(.snappy(duration: 0.3), value: fraction)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 20)
    }
}

struct ReviewFlipCard<Front: View, Back: View>: View {
    let revealed: Bool
    let tint: Color
    let hint: String
    let revealedHint: String
    let action: (() -> Void)?
    private let front: Front
    private let back: Back

    init(revealed: Bool, tint: Color, hint: String, revealedHint: String, action: (() -> Void)?,
         @ViewBuilder front: () -> Front, @ViewBuilder back: () -> Back) {
        self.revealed = revealed
        self.tint = tint
        self.hint = hint
        self.revealedHint = revealedHint
        self.action = action
        self.front = front()
        self.back = back()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: revealed ? "eye.fill" : "sparkles")
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(revealed ? revealedHint : hint)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let _ = action, !revealed {
                    Text("轻点翻面")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Group {
                if revealed {
                    back
                } else {
                    front
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                    removal: .opacity))
            .id(revealed)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color(uiColor: .systemBackground))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(tint.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.16), radius: 26, y: 14)
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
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
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .foregroundStyle(.white)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                    shape.fill(tint.gradient)
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.clear],
                                              startPoint: .top, endPoint: .bottom))
                }
                .shadow(color: tint.opacity(0.35), radius: 16, y: 8)
        }
        .buttonStyle(CatalogPressStyle())
    }
}

struct ReviewGradeBar: View {
    let subject: PracticeSubject
    var disabled = false
    let onGrade: (ReviewConfidence) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(ReviewConfidence.allCases) { choice in
                let color = ReviewPalette.color(for: choice)
                Button {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    onGrade(choice)
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: ReviewPalette.symbol(for: choice))
                            .font(.headline)
                        Text(choice.title(for: subject))
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .foregroundStyle(color)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(color.opacity(0.22), lineWidth: 1)
                    }
                }
                .buttonStyle(CatalogPressStyle())
                .disabled(disabled)
            }
        }
    }
}

struct ReviewCompletionView<Actions: View>: View {
    let tint: Color
    let title: String
    var message: String?
    var subject = PracticeSubject.general
    let tally: [ReviewConfidence: Int]
    private let actions: Actions

    init(tint: Color, title: String, message: String? = nil, subject: PracticeSubject = .general,
         tally: [ReviewConfidence: Int], @ViewBuilder actions: () -> Actions) {
        self.tint = tint
        self.title = title
        self.message = message
        self.subject = subject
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
                            Text(confidence.title(for: subject))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(CatalogPressStyle())
    }
}
