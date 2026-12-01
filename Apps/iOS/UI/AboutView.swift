import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        Image("AboutIcon")
                            .resizable()
                            .frame(width: 88, height: 88)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: AppTheme.accent.opacity(0.18), radius: 16, y: 8)
                        Text("知序")
                            .font(.largeTitle.bold())
                        Text("把课程、练习与复习放在一个安静的地方")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 6) {
                            Text("版本 \(version)")
                            Text("Build \(build)")
                                .foregroundStyle(.tertiary)
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(AppTheme.accent.opacity(0.1), in: Capsule())
                        .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section("更新日志") {
                    if let release = ReleaseNotes.current {
                        NavigationLink {
                            ReleaseNotesView()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text("版本 \(release.version)")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(release.date)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(release.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(release.notes.first ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    NavigationLink {
                        ReleaseNotesView()
                    } label: {
                        Label("全部版本", systemImage: "clock.arrow.circlepath")
                    }
                }

                Section("链接") {
                    Link(destination: URL(string: "https://github.com/XYXBlAcG/LearningReader")!) {
                        Label("项目主页", systemImage: "book.closed")
                    }
                    Link(destination: URL(string: "https://github.com/XYXBlAcG/LearningReader/issues")!) {
                        Label("问题反馈", systemImage: "exclamationmark.bubble")
                    }
                    Link(destination: URL(string: "https://github.com/XYXBlAcG")!) {
                        Label("开发者 GitHub", systemImage: "person.crop.circle")
                    }
                }

                Section("关于知序") {
                    Text("知序是一个本地优先的学习阅读器：课程内容保存在本机，阅读、练习、复习和 AI 对话都围绕当前课程展开。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("阅读器使用 WKWebView 与 MathJax 排版公式；AI 功能需要自行配置模型服务。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("© 2026 知序 · Build \(build)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .navigationTitle("关于")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
