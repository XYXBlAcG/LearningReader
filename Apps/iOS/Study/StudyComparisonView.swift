import SwiftUI
import UIKit
import AICore

struct ZoomableImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
    var title = "图片"
}

struct ZoomableImageViewer: View {
    let image: UIImage
    var title = "图片"
    @Environment(\.dismiss) private var dismiss
    @State private var baseScale: CGFloat = 1
    @State private var baseOffset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero
    private let maximumScale: CGFloat = 5
    private let doubleTapScale: CGFloat = 2.5

    var body: some View {
        GeometryReader { geometry in
            let container = geometry.size
            let fitted = fittedSize(in: container)
            let scale = min(max(baseScale * pinch, 1), maximumScale)
            let offset = clamped(CGSize(width: baseOffset.width + pan.width,
                                        height: baseOffset.height + pan.height),
                                 scale: scale, fitted: fitted, container: container)
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fitted.width, height: fitted.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .frame(width: container.width, height: container.height)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(scale: scale, fitted: fitted, container: container))
                    .simultaneousGesture(magnifyGesture(fitted: fitted, container: container))
                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                        doubleTap(at: location, fitted: fitted, container: container)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(title)
                    .accessibilityValue(Text("\(Int(scale * 100))%"))
                    .accessibilityAction(named: Text("放大")) { setScale(min(maximumScale, baseScale * 1.5)) }
                    .accessibilityAction(named: Text("缩小")) { setScale(max(1, baseScale / 1.5)) }
                    .accessibilityAction(named: Text("还原")) { setScale(1) }
                VStack {
                    HStack {
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.black.opacity(0.45), in: Circle())
                                .overlay { Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭图片预览")
                    }
                    Spacer()
                    Text("双指缩放 · 双击放大 · 拖动查看")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.35), in: Capsule())
                }
                .padding(12)
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func dragGesture(scale: CGFloat, fitted: CGSize, container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($pan) { value, state, _ in
                guard scale > 1.001 else { return }
                state = value.translation
            }
            .onEnded { value in
                guard scale > 1.001 else { baseOffset = .zero; return }
                baseOffset = clamped(CGSize(width: baseOffset.width + value.translation.width,
                                            height: baseOffset.height + value.translation.height),
                                     scale: scale, fitted: fitted, container: container)
            }
    }

    private func magnifyGesture(fitted: CGSize, container: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in
                let updated = min(max(baseScale * value.magnification, 1), maximumScale)
                baseScale = updated
                if updated <= 1.001 {
                    baseScale = 1
                    baseOffset = .zero
                } else {
                    baseOffset = clamped(baseOffset, scale: updated, fitted: fitted, container: container)
                }
            }
    }

    private func doubleTap(at location: CGPoint, fitted: CGSize, container: CGSize) {
        if baseScale > 1.01 {
            resetZoom()
        } else {
            let point = CGPoint(x: location.x - container.width / 2, y: location.y - container.height / 2)
            let target = doubleTapScale
            let proposed = CGSize(width: point.x - target * point.x,
                                  height: point.y - target * point.y)
            let offset = clamped(proposed, scale: target, fitted: fitted, container: container)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                baseScale = target
                baseOffset = offset
            }
        }
    }

    private func resetZoom() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            baseScale = 1
            baseOffset = .zero
        }
    }

    private func setScale(_ value: CGFloat) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            baseScale = max(1, min(maximumScale, value))
            baseOffset = .zero
        }
    }

    private func fittedSize(in container: CGSize) -> CGSize {
        guard image.size.width > 0, image.size.height > 0,
              container.width > 0, container.height > 0 else { return container }
        let scale = min(container.width / image.size.width, container.height / image.size.height)
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    private func clamped(_ offset: CGSize, scale: CGFloat, fitted: CGSize, container: CGSize) -> CGSize {
        let maxX = max(0, (fitted.width * scale - container.width) / 2)
        let maxY = max(0, (fitted.height * scale - container.height) / 2)
        return CGSize(width: min(max(offset.width, -maxX), maxX),
                      height: min(max(offset.height, -maxY), maxY))
    }
}

struct StudyComparisonView<Answer:View>:View {
    let question:String
    var image:AIImage?
    var verification: IntegralQuestionContext?
    @ViewBuilder let answer:()->Answer
    @State private var share=1.0/3.0
    @State private var dragStart:Double?
    @State private var collapsed=false
    @State private var expanded=false
    @State private var zoomingImage=false
    @Namespace private var splitSpace
    private var questionMarkdown:String {
        guard let image else { return question }
        return "![题图](data:"+image.mimeType+";base64,"+image.data.base64EncodedString()+")\n\n"+question
    }
    var body:some View {
        GeometryReader { geometry in
            VStack(spacing:0) {
                HStack(spacing:6) {
                    Text("题目／所选内容").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:8)
                    QuestionOperationMenu(question: question, verification: verification)
                    if image != nil {
                        Button { zoomingImage=true } label:{
                            Image(systemName:"plus.magnifyingglass").font(.system(size:16,weight:.semibold)).frame(width:44,height:44).contentShape(Rectangle())
                        }.accessibilityLabel("放大题图")
                    }
                    Button { expanded=true } label:{
                        Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:16,weight:.semibold)).frame(width:44,height:44).contentShape(Rectangle())
                    }.accessibilityLabel("展开题目")
                    Button { collapsed.toggle() } label:{
                        Image(systemName:collapsed ? "chevron.down":"chevron.up").font(.system(size:16,weight:.semibold)).frame(width:44,height:44).contentShape(Rectangle())
                    }.accessibilityLabel(collapsed ? "显示题目":"收起题目")
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                .frame(height:48)
                GlossaryMarkdownContent(markdown:questionMarkdown)
                    .frame(height:collapsed ? 0:max(0,(geometry.size.height-62)*share)).clipped()
                    .accessibilityHidden(collapsed)
                if !collapsed {
                    Capsule().fill(.secondary.opacity(0.3)).frame(width:44,height:4).frame(maxWidth:.infinity).frame(height:14).contentShape(Rectangle())
                        .gesture(DragGesture(coordinateSpace:.named(splitSpace)).onChanged{value in
                            if dragStart==nil {dragStart=share}
                            share=min(0.65,max(0.15,(dragStart ?? share)+value.translation.height/max(1,geometry.size.height-62)))
                        }.onEnded{_ in dragStart=nil})
                        .accessibilityLabel("调整题目区域高度")
                        .accessibilityAdjustableAction{direction in share=min(0.65,max(0.15,share+(direction == .increment ? 0.05 : -0.05)))}
                }
                answer().frame(maxWidth:.infinity,maxHeight:.infinity)
                    .clipped()
            }.coordinateSpace(name:splitSpace)
                .transaction { $0.animation=nil }
        }
        .sheet(isPresented:$expanded) {
            NavigationStack {
                GlossaryMarkdownContent(markdown:questionMarkdown).navigationTitle("题目")
                    .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){expanded=false}}}
            }
        }
        .fullScreenCover(isPresented:$zoomingImage) {
            if let image, let ui=UIImage(data:image.data) {
                ZoomableImageViewer(image:ui,title:"题图")
            }
        }
    }
}

struct ReferenceStudy:Identifiable {
    let id=UUID()
    let questions:[StudyQuestion]
    let document:String
    let selectedID:String
}

struct ReferenceStudyView:View {
    let study:ReferenceStudy
    @EnvironmentObject private var practice:PracticeWorkspace
    @EnvironmentObject private var ai:AIWorkspace
    @EnvironmentObject private var library:StudyWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected=0
    @StateObject private var interaction=AIInteraction()
    @State private var saved=false
    init(study:ReferenceStudy){
        self.study=study
        _selected=State(initialValue:study.questions.firstIndex{$0.id==study.selectedID} ?? 0)
    }
    var body:some View {
        NavigationStack {
            if !study.questions.isEmpty {
                let item=study.questions[selected]
                VStack(spacing:0) {
                    Picker("选择题目",selection:$selected) {
                        ForEach(study.questions.indices,id:\.self){index in Text(study.questions[index].label).tag(index)}
                    }.pickerStyle(.menu)
                    StudyComparisonView(question:item.question, verification: IntegralQuestionContext(item)) {
                        if item.answer.isEmpty {
                            ContentUnavailableView("未找到明确对应的答案",systemImage:"questionmark",description:Text("请回到原文核对答案，或使用讲一讲。"))
                        } else {GlossaryMarkdownContent(markdown:item.answer)}
                    }.id(item.id)
                    QuestionActions(question:item).id(item.id)
                    HStack {
                        Button("上一题"){selected-=1}.disabled(selected==0)
                        Spacer()
                        Button("讲一讲"){
                            let source=item.source
                            interaction.explain(.init(title:item.label,text:item.request,document:study.document,question:item.question,source:source),workspace:ai)
                        }
                        Menu("提示", systemImage: "lightbulb") {
                            ForEach(AIHintTier.allCases) { tier in
                                Button(tier.title, systemImage: "lightbulb") {
                                    let material = AIMaterial(title: item.label, text: item.request,
                                                              document: study.document, question: item.question,
                                                              source: item.source)
                                    interaction.begin(AISelectionCommand(action: tier.action,
                                                                         requestsComment: tier.requestsComment,
                                                                         load: { material }), workspace: ai)
                                }
                            }
                        }
                        if library.records.contains(where:{$0.questionDigest==StudySource.hash(item.question) && $0.source?.courseID==item.source?.courseID && $0.source?.path==item.source?.path && $0.source?.anchor==item.source?.anchor}) { Button("已有讲解"){saved=true} }
                        Spacer()
                        Button("下一题"){selected+=1}.disabled(selected==study.questions.count-1)
                    }.padding()
                }
                .navigationTitle("参考答案").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { AssistantQuickLauncher() }
                }
                .sheet(isPresented:$saved){StudyLibraryView(courseID:item.source?.courseID,question:item.question,source:item.source)}
            }
        }.modifier(AIHost(interaction:interaction))
    }
}
