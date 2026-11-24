import SwiftUI
import LearningCore
import PracticeCore

struct HomeStatusPill: View {
    let title: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.11), in: Capsule())
    }
}

struct HomeAssistantCard: View {
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    let onAsk: () -> Void
    let onAgent: () -> Void
    var onTask: (AssistantTaskDestination) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                CatalogIcon(symbol: "sparkles", tint: AppTheme.assistant, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("助手").font(.headline)
                    Text("问 AI 解释概念，或让 Agent 处理任务").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                assistanceButton("问 AI", symbol: "bubble.left.and.text.bubble.right", tint: AppTheme.assistant, filled: true, action: onAsk)
                assistanceButton("Agent", symbol: "wand.and.stars", tint: .secondary, filled: false, action: onAgent)
            }
            ForEach(tasks.activities.filter { $0.destination.kind != .weeklyPaper }) { activity in
                Button { onTask(activity.destination) } label: {
                    HStack(spacing: 8) {
                        Label(activity.label, systemImage: icon(activity.state))
                            .lineLimit(2)
                            .foregroundStyle(color(activity.state))
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(color(activity.state).opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .catalogCard()
    }

    private func icon(_ state: AssistantBackgroundTasks.Activity.State) -> String {
        switch state {
        case .running: "clock"
        case .approval: "hand.raised"
        case .complete: "checkmark.circle"
        case .interrupted: "exclamationmark.circle"
        }
    }

    private func color(_ state: AssistantBackgroundTasks.Activity.State) -> Color {
        switch state {
        case .running: AppTheme.assistant
        case .approval, .interrupted: .orange
        case .complete: AppTheme.accent
        }
    }

    private func assistanceButton(_ title: String, symbol: String, tint: Color, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(filled ? tint : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(filled ? tint.opacity(0.14) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(CatalogPressStyle())
    }
}

struct HomeCollapsibleGroup<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let summary: String
    @Binding var expanded: Bool
    let content: Content

    init(title: String, symbol: String, tint: Color, summary: String, expanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.summary = summary
        _expanded = expanded
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    CatalogIcon(symbol: symbol, tint: tint, size: 30)
                    Text(title).font(.subheadline.weight(.semibold))
                    if !summary.isEmpty {
                        Text(summary).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded { content }
        }
        .padding(16)
        .catalogCard(radius: 22)
    }
}

struct HomeEmptyLine: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
    }
}
