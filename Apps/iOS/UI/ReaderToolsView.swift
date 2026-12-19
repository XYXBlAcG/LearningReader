import SwiftUI
import LearningCore

struct ReaderToolsView:View {
    let snapshot:CourseSnapshot?
    @ObservedObject var reader:ReaderController
    let onOpen:(ReaderDocumentTarget)->Void
    let onOpenHeading:(ReaderDocumentTarget,@escaping (Bool)->Void)->Void
    @State private var graph=false
    @State private var issue:String?

    var body:some View {
        VStack(spacing:0) {
            Picker("阅读辅助",selection:$graph) {
                Text("本页目录").tag(false)
                Text("知识关联").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            if graph, let snapshot {
                ReaderGraphView(snapshot:snapshot,kind:reader.state?.documentKind ?? "note",path:reader.state?.path ?? "",onOpen:{ target in
                    onOpenHeading(target) { _ in }
                }).id(snapshot.id)
            } else {
                if let issue {
                    HStack(alignment:.top,spacing:8) {
                        Image(systemName:"exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(AppTheme.warningText)
                            .padding(.top,2)
                        Text(issue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength:0)
                        Button("知道了") { self.issue=nil }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.accentText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .padding(.horizontal,16)
                    .padding(.bottom,8)
                    Divider()
                }
                List(reader.state?.outlineItems ?? []) { heading in
                    let active = reader.state?.activeOutlineID == heading.id
                    Button {
                        open(heading)
                    } label: {
                        HStack(alignment:.firstTextBaseline,spacing:8) {
                            Text(heading.title)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength:0)
                            if active {
                                Image(systemName:"location.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accentText)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.leading,CGFloat(max(0,heading.level-1))*10)
                        .foregroundStyle(active ? AppTheme.accentText : Color.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(active ? AppTheme.accent.opacity(0.10) : Color.clear)
                    .accessibilityLabel(heading.title)
                    .accessibilityValue(active ? "当前阅读位置" : "")
                }
                .overlay {
                    if (reader.state?.outlineItems ?? []).isEmpty {
                        ContentUnavailableView("本篇没有目录", systemImage:"list.bullet.indent", description:Text("使用标题（#）标记的段落会显示在这里。"))
                    }
                }
            }
        }
        .onChange(of: reader.state?.path) { _, _ in issue = nil }
    }

    private func open(_ heading:ReaderWebState.Heading) {
        issue=nil
        guard let state=reader.state,let kind=DocumentKind(rawValue:state.documentKind ?? "") else {
            issue="当前没有可定位的文档。"
            return
        }
        onOpenHeading(.init(kind:kind,path:state.path,anchor:heading.id)) { success in
            if !success { issue="未找到这个目录位置，已保留目录并停留在当前页。" }
        }
    }
}
