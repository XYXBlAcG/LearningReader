import SwiftUI
import AICore
import PracticeCore
import WebContent

struct HTMLReaderScreen: View {
    let source: WebPageSource
    @StateObject private var state = WebPageState()
    @StateObject private var interaction = AIInteraction()
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var editorItem: CourseAnnotation?
    @State private var annotationVersion = 0
    @State private var annotationLibrary = false
    private var annotationPath:String { WebAnnotationPath.stable(for: source, url: state.webView?.url ?? source.url) }

    var body: some View {
        NavigationStack {
            WebPageView(
                source:source,
                state:state,
                actions:ai.settings.actions,
                onAction:{interaction.begin($0,workspace:ai)},
                annotationData:{annotations.marks(kind:"html")},
                onMark:addAnnotation,
                onAnnotation:openAnnotation,
                annotationVersion:annotationVersion
            )
                .ignoresSafeArea(edges: [.top, .bottom])
                .navigationTitle(state.title.isEmpty ? source.title : state.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { AssistantQuickLauncher() }
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("笔记与高亮",systemImage:"highlighter"){annotationLibrary=true} }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button { state.webView?.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!state.canBack).accessibilityLabel("后退")
                        Button { state.webView?.goForward() } label: { Image(systemName: "chevron.right") }.disabled(!state.canForward).accessibilityLabel("前进")
                        Spacer()
                        if state.loading { ProgressView() }
                        Button { state.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("重新加载")
                    }
                }
                .alert("无法打开网页", isPresented: Binding(get: { state.issue != nil }, set: { if !$0 { state.issue = nil } })) {
                    Button("复制诊断") { UIPasteboard.general.string = state.issue }
                    Button("知道了") { state.issue = nil }
                } message: { Text(state.issue ?? "") }
        }
        .modifier(AIHost(interaction: interaction))
        .sheet(item:$editorItem){AnnotationEditor(item:$0)}
        .sheet(isPresented:$annotationLibrary){AnnotationLibraryView(kind:"html",path:annotationPath)}
        .onReceive(annotations.$items){_ in annotationVersion += 1}
        .task { annotations.migrateLocalHTMLPaths() }
    }

    private func addAnnotation(_ load:@escaping @MainActor () async throws -> AIMaterial, _ note:Bool) {
        Task { @MainActor in
            do {
                let material=try await load()
                guard var materialSource=material.source,["html","web"].contains(materialSource.kind),!materialSource.path.isEmpty else {throw AISelectionError.invalidPayload}
                materialSource.kind="html";materialSource.courseID="local-html";materialSource.path=annotationPath
                var item=CourseAnnotation(source:materialSource,quote:material.text,prefix:material.selectionPrefix,suffix:material.selectionSuffix)
                item.highlighted = !note
                if note {DispatchQueue.main.async { editorItem=item }}
                else if annotations.save(item) {toast.show("已高亮",icon:"highlighter")}
            } catch {state.issue=error.localizedDescription}
        }
    }

    private func openAnnotation(_ ids:[String]) {
        guard let id=ids.first,let item=annotations.items.first(where:{$0.id.uuidString==id}) else{return}
        DispatchQueue.main.async { editorItem=item }
    }
}
