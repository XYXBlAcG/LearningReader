import SwiftUI
import AICore

/// 用“下一步建议”服务（未指定时跟随文字服务）以低推理强度预测用户接下来想问什么。
/// 失败时静默返回空数组，界面回退到原有静态建议。
@MainActor
enum AIQuestionSuggester {
    static func suggestions(from settings: AISettings, key: (AIProfile) throws -> String,
                            input: AIQuestionSuggestionInput) async -> [String] {
        guard let profile = settings.suggestionProfile() else { return [] }
        do {
            let credential = try key(profile)
            return try await AIQuickTasks.suggestNextQuestions(profile: profile, key: credential, input: input,
                                                               reasoning: AIQuickTasks.lowReasoning(for: profile))
        } catch {
            return []
        }
    }
}

struct AISuggestionList: View {
    var title: String? = nil
    let suggestions: [String]
    let onSelect: (String) -> Void

    var body: some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let title {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)
                }
                VStack(spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.offset) { index, text in
                        Button { onSelect(text) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(text)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < suggestions.count - 1 {
                            Divider().padding(.leading, 38)
                        }
                    }
                }
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
            }
        }
    }
}
