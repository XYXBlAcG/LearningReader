import SwiftUI

struct LearningGoal: Equatable {
    static let focusKey = "learningGoalFocusMinutes"
    static let reviewKey = "learningGoalReviews"
    static let wordKey = "learningGoalWords"

    var focusMinutes = 0
    var reviews = 0
    var words = 0

    var isSet: Bool { focusMinutes > 0 || reviews > 0 || words > 0 }
}

struct LearningGoalView: View {
    @AppStorage(LearningGoal.focusKey) private var focusMinutes = 0
    @AppStorage(LearningGoal.reviewKey) private var reviews = 0
    @AppStorage(LearningGoal.wordKey) private var words = 0

    private var goal: LearningGoal {
        .init(focusMinutes: focusMinutes, reviews: reviews, words: words)
    }

    var body: some View {
        Form {
            Section {
                Stepper(value: $focusMinutes, in: 0...240, step: 15) {
                    goalLabel("专注", symbol: "timer", value: focusMinutes, unit: "分钟")
                }
                Stepper(value: $reviews, in: 0...200, step: 5) {
                    goalLabel("复习", symbol: "star", value: reviews, unit: "题")
                }
                Stepper(value: $words, in: 0...200, step: 5) {
                    goalLabel("新词", symbol: "rectangle.stack", value: words, unit: "词")
                }
            } header: {
                Text("每日目标")
            } footer: {
                Text("设为 0 表示不追踪该项。目标只影响首页展示，不会限制学习。")
            }

            Section("快速设定") {
                preset("轻量", detail: "15 分钟 · 10 题 · 5 词", focus: 15, reviews: 10, words: 5)
                preset("日常", detail: "30 分钟 · 20 题 · 10 词", focus: 30, reviews: 20, words: 10)
                preset("深度", detail: "60 分钟 · 40 题 · 20 词", focus: 60, reviews: 40, words: 20)
            }

            Section("如何计算") {
                LabeledContent("专注", value: "当天完成的专注分钟")
                LabeledContent("复习", value: "当天提交的题目与词卡评分")
                LabeledContent("新词", value: "当天首次学习的英语词条")
            }

            if goal.isSet {
                Section {
                    Button("清除目标", role: .destructive) {
                        focusMinutes = 0
                        reviews = 0
                        words = 0
                    }
                }
            }
        }
        .navigationTitle("学习目标")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func goalLabel(_ title: String, symbol: String, value: Int, unit: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(value == 0 ? "不设目标" : "\(value) \(unit)")
                .monospacedDigit()
                .foregroundStyle(value == 0 ? .secondary : .primary)
        }
    }

    private func preset(_ title: String, detail: String, focus: Int, reviews: Int, words: Int) -> some View {
        Button {
            focusMinutes = focus
            self.reviews = reviews
            self.words = words
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if focusMinutes == focus, self.reviews == reviews, self.words == words {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                }
            }
        }
        .foregroundStyle(.primary)
    }
}
