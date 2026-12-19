import SwiftUI
import AICore
import PracticeCore
import WebContent

struct WebBrowserScreen: View {
    @State private var address: URL
    @StateObject private var state = WebPageState()
    @StateObject private var interaction = AIInteraction()
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @State private var editingAddress = false
    @Environment(\.dismiss) private var dismiss
    @State private var editorItem: CourseAnnotation?
    @State private var annotationVersion = 0
    @State private var annotationLibrary = false
    @AppStorage(AssistantFloatingEntry.preference) private var showAssistant = true
    @State private var assistantPage: AssistantTab?
    private var annotationPath:String { WebAnnotationPath.stable(for: .website(address), url: state.webView?.url ?? address) }

    init(initialURL: URL) { _address = State(initialValue: initialURL) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            WebPageView(
                source:.website(address),
                state:state,
                actions:ai.settings.actions,
                onAction:{interaction.begin($0,workspace:ai)},
                annotationData:{annotations.marks(kind:"html")},
                onMark:addAnnotation,
                onAnnotation:openAnnotation,
                annotationVersion:annotationVersion
            ).ignoresSafeArea()
            if let issue = state.issue {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(issue).font(.callout).textSelection(.enabled)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.surface)
            }
            Menu {
                if showAssistant {
                    Menu("知序助手", systemImage: "sparkles") {
                        ForEach([AssistantTab.ask, .agent, .tasks]) { page in
                            Button(page.title, systemImage: page.symbol) { assistantPage = page }
                        }
                    }
                }
                Button("笔记与高亮", systemImage: "highlighter") { annotationLibrary = true }
                Button("输入网址", systemImage: "link") { editingAddress = true }
                Button("退出", systemImage: "xmark") { dismiss() }
            } label: {
                ZStack {
                    if state.loading { ProgressView().controlSize(.small) }
                    else { Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)) }
                }
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
            }
            .accessibilityLabel("网页菜单")
            .padding(12)
        }
        .modifier(AIHost(interaction: interaction))
        .modifier(AssistantResultHost())
        .sheet(item: $assistantPage) { AssistantAuxiliaryPage(page: $0) }
        .sheet(item:$editorItem){AnnotationEditor(item:$0)}
        .sheet(isPresented:$annotationLibrary){AnnotationLibraryView(kind:"html",path:annotationPath)}
        .onReceive(annotations.$items){_ in annotationVersion += 1}
        .sheet(isPresented: $editingAddress) {
            WebAddressScreen(initial: state.webView?.url?.absoluteString ?? address.absoluteString, onOpen: {
                if $0 == address { state.webView?.load(URLRequest(url: $0)) }
                else { address = $0 }
                editingAddress = false
            }, onCancel: { editingAddress = false })
            .presentationDetents([.medium])
        }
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
