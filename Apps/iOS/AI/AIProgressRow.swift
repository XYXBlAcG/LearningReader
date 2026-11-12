import SwiftUI

struct AIProgressRow: View {
    let startedAt: Date?
    let thinking: Bool
    let answerEmpty: Bool
    let thoughtCompleted: Bool
    let onStop: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let elapsed = startedAt.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(phase).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("\(Int(elapsed))s")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Button("停止", action: onStop)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                ProgressView().progressViewStyle(.linear).tint(AppTheme.accent)
                if elapsed >= 15 {
                    Text(elapsed >= 60 ? "请求时间较长，可以停止后重试。" : "网络响应较慢，仍在等待…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var phase: String {
        if thinking { return "正在思考…" }
        if answerEmpty {
            return thoughtCompleted ? "思考完成，正在组织回答…" : "正在连接模型，等待回答…"
        }
        return thoughtCompleted ? "思考已完成 · 正在讲解…" : "正在讲解…"
    }
}
