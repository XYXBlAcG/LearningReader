import SwiftUI
import LearningCore

struct DesktopOverview: View {
    let course: CourseSource?
    let ready: Bool
    let status: String
    let loading: Bool
    let items: [CourseNavigationItem]
    let visits: [ReaderWebState.Visit]
    let taskCount: Int
    let onContinue: () -> Void
    let onBrowse: () -> Void
    let onCourses: () -> Void
    let onNewTask: () -> Void
    let onOpen: (ReaderDocumentTarget) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                introduction
                if course != nil {
                    if ready {
                        HStack(spacing: 12) {
                            metric("笔记", icon: "book.closed",
                                   value: items.filter { $0.target.kind == .note }.count, tint: StudyAppearance.accent)
                            metric("练习文件", icon: "text.page",
                                   value: items.filter { $0.target.kind == .exercise }.count, tint: StudyAppearance.classroom)
                            metric("课程任务", icon: "sparkles", value: taskCount, tint: StudyAppearance.assistant)
                        }
                        recentReading
                    } else {
                        HStack(spacing: 9) {
                            if loading { ProgressView().controlSize(.small) }
                            Text(status).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(DesktopAppearance.canvas)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 13) {
            DesktopIconTile(icon: "books.vertical", tint: StudyAppearance.accent)
            Text(course?.title ?? "开始学习")
                .font(.system(size: 34, weight: .semibold))
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            if course == nil {
                Text("添加本地课程或 GitHub 仓库，即可阅读笔记和练习。").foregroundStyle(.secondary)
                Button("打开课程仓库", action: onCourses).buttonStyle(.borderedProminent)
            } else if ready {
                HStack(spacing: 12) {
                    Button(visits.isEmpty ? "开始阅读" : "继续阅读", systemImage: "book", action: onContinue)
                        .buttonStyle(.borderedProminent)

                    Button("新建课程任务", systemImage: "plus", action: onNewTask)
                        .buttonStyle(.bordered)
                }
                .controlSize(.large)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background {
            RoundedRectangle(cornerRadius: 19)
                .fill(StudyAppearance.accent.opacity(0.065).gradient)
        }
    }

    private func metric(_ title: String, icon: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value.formatted()).font(.system(size: 25, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
    }

    private var recentReading: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近阅读").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("浏览课程", action: onBrowse)
                    .buttonStyle(.plain)
                    .foregroundStyle(StudyAppearance.accent)
            }
            let targets = visits.prefix(6).compactMap { visit -> (ReaderWebState.Visit, ReaderDocumentTarget)? in
                guard !visit.missing, let kind = DocumentKind(rawValue: visit.kind) else { return nil }
                return (visit, .init(kind: kind, path: visit.path))
            }
            if targets.isEmpty {
                Text("打开一个章节后，最近阅读会显示在这里。")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(targets, id: \.0.id) { visit, target in
                    DesktopSidebarLink(title: visit.label, icon: "clock", trailingIcon: "chevron.right") { onOpen(target) }
                        .help(visit.path)
                }
            }
        }
    }
}
