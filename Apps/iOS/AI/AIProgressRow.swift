import SwiftUI

struct AssistantProgressRow: View {
    let title: String
    var since: Date?
    var moving = true
    var slowHint: String?
    let onStop: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: reduceMotion || !moving ? 3 : 0.45)) { timeline in
            let slow = since.map { timeline.date.timeIntervalSince($0) > 18 } == true
            let dots = reduceMotion || !moving ? 3 : Int(timeline.date.timeIntervalSinceReferenceDate / 0.45) % 3 + 1
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 2) {
                        Text(title).font(.subheadline.weight(.medium))
                        if moving {
                            Text("•••").hidden()
                                .overlay(alignment: .leading) { Text(String(repeating: "•", count: dots)) }
                                .font(.system(size: 7, weight: .semibold))
                                .foregroundStyle(AppTheme.accentText)
                                .accessibilityHidden(true)
                        }
                    }
                    if slow, let slowHint {
                        Text(slowHint).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button("停止", action: onStop)
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .studyHitArea()
            }
            .padding(.vertical, 7)
        }
    }
}

struct AIProgressRow: View {
    let startedAt: Date?
    let thinking: Bool
    let answerEmpty: Bool
    let thoughtCompleted: Bool
    let onStop: () -> Void
    @State private var justFinishedThinking = false

    var body: some View {
        AssistantProgressRow(title: title, since: startedAt,
            slowHint: answerEmpty ? "还在等待模型，可以先继续学习。" : nil, onStop: onStop)
            .task(id: thoughtCompleted) {
                justFinishedThinking = thoughtCompleted
                if thoughtCompleted {
                    do { try await Task.sleep(for: .seconds(2)) }
                    catch { return }
                    justFinishedThinking = false
                }
            }
    }

    private var title: String {
        if thinking { return "正在思考" }
        if justFinishedThinking { return "思考已完成，正在回答" }
        return answerEmpty ? "等待模型响应" : "正在回答"
    }
}

struct AssistantAutoFollow<Revision: Equatable>: ViewModifier {
    private struct ScrollState: Equatable {
        let height: CGFloat
        let viewportHeight: CGFloat
        let offset: CGFloat
        let nearBottom: Bool
    }
    let revision: Revision
    let bottomID: String
    let proxy: ScrollViewProxy
    @State private var follows = true
    @State private var nearBottom = true
    @State private var phase = ScrollPhase.idle

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ScrollState.self) { geometry in
                .init(height: geometry.contentSize.height, viewportHeight: geometry.visibleRect.height,
                      offset: geometry.visibleRect.minY, nearBottom: geometry.contentSize.height - geometry.visibleRect.maxY < 48)
            } action: { old, next in
                nearBottom = next.nearBottom
                if phase == .interacting || phase == .decelerating {
                    if next.nearBottom || next.offset < old.offset { follows = next.nearBottom }
                } else if follows && !next.nearBottom && (next.height != old.height || next.viewportHeight != old.viewportHeight) {
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
            }
            .onScrollPhaseChange { _, next in
                phase = next
                if next == .idle && nearBottom { follows = true }
            }
            .onChange(of: revision) {
                if follows { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !follows && !nearBottom {
                    Button("回到最新", systemImage: "arrow.down") {
                        follows = true
                        proxy.scrollTo(bottomID, anchor: .bottom)
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .background(.regularMaterial, in: Capsule())
                    .studyHitArea()
                    .padding(12)
                }
            }
    }
}
